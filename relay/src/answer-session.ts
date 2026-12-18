import { toModelMessage } from "./stored-message";
import { DurableObject } from "cloudflare:workers";
import type { RateLimiter } from "./rate-limiter";
import { SYSTEM_PROMPT } from "./system-prompt.generated";
import {
  assembleSystemPrompt,
  validateGame,
  type GameInfo,
} from "./game-prompt";
import { validateLocale } from "./locale";

export interface Env {
  ANSWER_SESSION: DurableObjectNamespace<AnswerSession>;
  RATE_LIMITER: DurableObjectNamespace<RateLimiter>;
  RELAY_SECRET: string;
  LLM_API_KEY: string;
  LLM_BASE_URL?: string;
  LLM_MODELS?: string;
  PLAYER_PER_MIN?: string;
  SERVER_PER_MIN?: string;
}

export const MAX_MESSAGE_COUNT = 20;
export const MAX_PROMPT_CHARS = 4000;
export const CREATION_CLEANUP_MS = 15 * 60 * 1000;
export const FINISH_CLEANUP_MS = 10 * 60 * 1000;

export interface ChatMessage {
  role: string;
  content: string;
}

export const DEFAULT_LLM_BASE_URL = "https://opencode.ai/zen/go/v1";
// subq and hy4-flash with reasoning off stream their first token in ~1-2s with
// the full system prompt. subq leads because it is free; hy4-flash is on a
// weekly quota. iceman always reasons (minimum effort "low") and takes ~50s
// before any content, so it is last.
export const DEFAULT_LLM_MODELS = [
  "subq-savant-1.4-free",
  "hy4-flash",
  "iceman-contributor-free",
].join(",");

// Extra request fields per model. Players wait for the first statement, so
// reasoning is turned off wherever the model allows it.
export const MODEL_OPTIONS: Record<string, Record<string, unknown>> = {
  "hy4-flash": { reasoning_effort: "none" },
  // Reasoning on, its first token took 3-6s (and up to ~15s) behind the full prompt.
  "subq-savant-1.4-free": { reasoning_effort: "none" },
};

const FIRST_BYTE_TIMEOUT_MS = 20_000;
const STREAM_HEARTBEAT_MS = 15_000;

type Status = "running" | "done" | "error";

interface ChunkRow {
  seq: number;
  text: string;
}

interface MetaRows {
  value: string;
}

interface SeqRow {
  next: number;
}

class CommittedStreamError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "CommittedStreamError";
  }
}

function parseModels(value: string | undefined): string[] {
  const raw = (value ?? "").trim() || DEFAULT_LLM_MODELS;
  const models = raw
    .split(",")
    .map((model) => model.trim())
    .filter(Boolean);
  return models.length > 0 ? models : DEFAULT_LLM_MODELS.split(",");
}

function extractContent(content: unknown): string {
  if (typeof content === "string") return content;
  if (Array.isArray(content)) {
    return content
      .map((part) => {
        if (typeof part === "string") return part;
        if (part && typeof part === "object" && typeof (part as { text?: unknown }).text === "string") {
          return (part as { text: string }).text;
        }
        return "";
      })
      .join("");
  }
  return "";
}

async function safeResponseText(response: Response, limit = 400): Promise<string> {
  try {
    const text = await response.text();
    return text.length > limit ? `${text.slice(0, limit)}…` : text;
  } catch {
    return "";
  }
}

export class AnswerSession extends DurableObject<Env> {
  private readonly waiters = new Set<() => void>();
  private readonly encoder = new TextEncoder();
  private schemaReady = false;

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    this.ensureSchema();
  }

  private get sql() {
    return this.ctx.storage.sql;
  }

  private ensureSchema(): void {
    if (this.schemaReady) return;
    this.sql.exec(`
      CREATE TABLE IF NOT EXISTS meta (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      );
      CREATE TABLE IF NOT EXISTS chunks (
        seq INTEGER PRIMARY KEY,
        text TEXT NOT NULL
      );
    `);
    this.schemaReady = true;
  }

  private isExpired(): boolean {
    return this.ctx.storage.kv.get<boolean>("expired") === true;
  }

  override async alarm(): Promise<void> {
    await this.ctx.storage.deleteAll();
    this.schemaReady = false;
    // Tombstone so later poll/stream requests can distinguish an expired
    // answer from an id that never existed.
    this.ctx.storage.kv.put("expired", true);
  }

  private getMeta(key: string): string | undefined {
    const rows = this.sql
      .exec("SELECT value FROM meta WHERE key = ?", key)
      .toArray() as unknown as MetaRows[];
    return rows[0]?.value;
  }

  private setMeta(key: string, value: string): void {
    this.sql.exec(
      "INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)",
      key,
      value,
    );
  }

  private appendChunk(text: string): number {
    const row = this.sql
      .exec("SELECT COALESCE(MAX(seq), 0) + 1 AS next FROM chunks")
      .one() as unknown as SeqRow;
    const seq = Number(row.next);
    this.sql.exec("INSERT INTO chunks (seq, text) VALUES (?, ?)", seq, text);
    this.notify();
    return seq;
  }

  private readChunks(afterSeq: number): ChunkRow[] {
    const rows = this.sql
      .exec("SELECT seq, text FROM chunks WHERE seq > ? ORDER BY seq ASC", afterSeq)
      .toArray() as unknown as { seq: number | bigint; text: string }[];
    return rows.map((row) => ({ seq: Number(row.seq), text: String(row.text) }));
  }

  private notify(): void {
    if (this.waiters.size === 0) return;
    const pending = [...this.waiters];
    this.waiters.clear();
    for (const wake of pending) wake();
  }

  private async finishDone(): Promise<void> {
    if (this.getMeta("status") !== "running") return;
    await this.ctx.storage.setAlarm(Date.now() + FINISH_CLEANUP_MS);
    if (this.getMeta("status") !== "running") return;
    this.setMeta("status", "done");
    this.notify();
  }

  private async finishError(message: string): Promise<void> {
    const status = this.getMeta("status");
    if (status === "done" || status === "error") return;
    await this.ctx.storage.setAlarm(Date.now() + FINISH_CLEANUP_MS);
    const latest = this.getMeta("status");
    if (latest === "done" || latest === "error") return;
    this.setMeta("error", message);
    this.setMeta("status", "error");
    this.notify();
  }

  override async fetch(request: Request): Promise<Response> {
    const url = new URL(request.url);

    if (url.pathname === "/start" && request.method === "POST") {
      return this.handleStart(request);
    }
    if (url.pathname === "/stream" && request.method === "GET") {
      return this.handleStream();
    }
    if (url.pathname === "/poll" && request.method === "GET") {
      return this.handlePoll(url);
    }
    return Response.json({ error: "not found" }, { status: 404 });
  }

  private async handleStart(request: Request): Promise<Response> {
    if (this.isExpired()) {
      return Response.json({ error: "expired" }, { status: 404 });
    }
    this.ensureSchema();

    let payload: { messages?: unknown; game?: unknown; locale?: unknown };
    try {
      payload = (await request.json()) as {
        messages?: unknown;
        game?: unknown;
        locale?: unknown;
      };
    } catch {
      return Response.json({ error: "invalid json" }, { status: 400 });
    }

    const messages = payload.messages;
    if (
      !Array.isArray(messages) ||
      messages.length === 0 ||
      !messages.every(
        (message) =>
          message !== null &&
          typeof message === "object" &&
          typeof (message as ChatMessage).role === "string" &&
          typeof (message as ChatMessage).content === "string",
      )
    ) {
      return Response.json(
        { error: "messages must be a non-empty array of {role, content} strings" },
        { status: 400 },
      );
    }

    if (messages.length > MAX_MESSAGE_COUNT) {
      return Response.json({ error: "too many messages" }, { status: 413 });
    }
    if (
      messages.some(
        (message) => (message as ChatMessage).content.length > MAX_PROMPT_CHARS,
      )
    ) {
      return Response.json({ error: "prompt too long" }, { status: 413 });
    }

    const gameValidation = validateGame(payload.game);
    if (!gameValidation.ok) {
      return Response.json(
        { error: gameValidation.error },
        { status: gameValidation.status },
      );
    }
    const game: GameInfo | undefined = gameValidation.game;

    const localeValidation = validateLocale(payload.locale);
    if (!localeValidation.ok) {
      return Response.json(
        { error: localeValidation.error },
        { status: localeValidation.status },
      );
    }
    const locale: string | undefined = localeValidation.locale;

    if (this.getMeta("status")) {
      return Response.json({ ok: true, alreadyStarted: true });
    }

    this.setMeta("status", "running");
    this.setMeta("messages", JSON.stringify(messages));
    if (game) this.setMeta("game", JSON.stringify(game));
    if (locale) this.setMeta("locale", locale);
    this.setMeta("session_id", crypto.randomUUID());
    await this.ctx.storage.setAlarm(Date.now() + CREATION_CLEANUP_MS);

    // Generation runs inside the DO, independently of any client connection.
    // waitUntil keeps the DO alive until the promise settles (or 15 minutes).
    this.ctx.waitUntil(
      this.run(messages as ChatMessage[], game, locale).catch(async (error: unknown) => {
        const message = error instanceof Error ? error.message : String(error);
        console.error("[answer] unexpected generation failure", message);
        await this.finishError(message);
      }),
    );

    return Response.json({ ok: true });
  }

  private async run(
    messages: ChatMessage[],
    game: GameInfo | undefined,
    locale: string | undefined,
  ): Promise<void> {
    const apiKey = this.env.LLM_API_KEY;
    if (!apiKey) {
      await this.finishError("LLM_API_KEY is not configured");
      return;
    }

    const baseUrl = (this.env.LLM_BASE_URL || DEFAULT_LLM_BASE_URL).replace(/\/+$/, "");
    const endpoint = `${baseUrl}/chat/completions`;
    const models = parseModels(this.env.LLM_MODELS);
    const sessionId = this.getMeta("session_id") || crypto.randomUUID();
    const systemPrompt = assembleSystemPrompt(SYSTEM_PROMPT, game, locale);
    const chatMessages: ChatMessage[] = [
      { role: "system", content: systemPrompt },
      ...messages.map(toModelMessage),
    ];
    const failures: string[] = [];

    for (const model of models) {
      try {
        await this.streamModel(endpoint, apiKey, model, chatMessages, sessionId);
        await this.finishDone();
        return;
      } catch (error) {
        const message = error instanceof Error ? error.message : String(error);
        if (error instanceof CommittedStreamError) {
          console.error(`[answer] model ${model} failed mid-stream: ${message}`);
          await this.finishError(`${model}: ${message}`);
          return;
        }
        console.warn(`[answer] model ${model} failed before first token: ${message}`);
        failures.push(`${model}: ${message}`);
      }
    }

    await this.finishError(`All models failed: ${failures.join("; ")}`);
  }

  private async streamModel(
    endpoint: string,
    apiKey: string,
    model: string,
    messages: ChatMessage[],
    sessionId: string,
  ): Promise<void> {
    const controller = new AbortController();
    let timeoutHandle: ReturnType<typeof setTimeout> | undefined;
    let timedOut = false;
    let wroteAny = false;
    timeoutHandle = setTimeout(() => {
      timedOut = true;
      controller.abort();
    }, FIRST_BYTE_TIMEOUT_MS);

    const clearFirstByteTimer = () => {
      if (timeoutHandle !== undefined) {
        clearTimeout(timeoutHandle);
        timeoutHandle = undefined;
      }
    };

    try {
      const response = await fetch(endpoint, {
        method: "POST",
        headers: {
          Authorization: `Bearer ${apiKey}`,
          "Content-Type": "application/json",
          Accept: "text/event-stream",
          // OpenCode Go requires a stable per-conversation session header and
          // a client-identifying user agent (see opencode.ai/docs/console/go).
          "x-opencode-session": sessionId,
          "User-Agent": "openui-roblox-relay/0.1",
        },
        body: JSON.stringify({ model, messages, stream: true, ...MODEL_OPTIONS[model] }),
        signal: controller.signal,
      });

      if (!response.ok) {
        const detail = await safeResponseText(response);
        throw new Error(`HTTP ${response.status}${detail ? ` ${detail}` : ""}`);
      }

      const reader = response.body?.getReader();
      if (!reader) throw new Error("response had no body");

      const decoder = new TextDecoder();
      let buffer = "";
      let sawFirstByte = false;

      const handleLine = (rawLine: string) => {
        const line = rawLine.replace(/\r$/, "");
        if (!line || line.startsWith(":")) return;
        if (!line.startsWith("data:")) return;
        const data = line.slice(5).trim();
        if (!data) return;
        if (data === "[DONE]") return;

        let parsed: unknown;
        try {
          parsed = JSON.parse(data);
        } catch {
          return;
        }

        const obj = parsed as {
          error?: string | { message?: string };
          choices?: Array<{
            delta?: { content?: unknown };
            message?: { content?: unknown };
          }>;
        };
        if (obj.error) {
          const message =
            typeof obj.error === "string"
              ? obj.error
              : obj.error.message || JSON.stringify(obj.error);
          throw new Error(`provider stream error: ${message}`);
        }

        const choice = obj.choices?.[0];
        const content = extractContent(choice?.delta?.content ?? choice?.message?.content);
        if (!content) return;

        if (!wroteAny) {
          wroteAny = true;
          this.setMeta("model", model);
          clearFirstByteTimer();
          console.log(`[answer] streaming from model ${model}`);
        }
        this.appendChunk(content);
      };

      while (true) {
        const { done, value } = await reader.read();
        if (done) break;
        if (!sawFirstByte && value && value.byteLength > 0) {
          sawFirstByte = true;
          clearFirstByteTimer();
        }
        buffer += decoder.decode(value, { stream: true });
        let newlineIndex = buffer.indexOf("\n");
        while (newlineIndex !== -1) {
          handleLine(buffer.slice(0, newlineIndex));
          buffer = buffer.slice(newlineIndex + 1);
          newlineIndex = buffer.indexOf("\n");
        }
      }

      buffer += decoder.decode();
      if (buffer.trim()) handleLine(buffer);

      if (!wroteAny) {
        throw new Error("stream ended before any text token");
      }
    } catch (error) {
      const message =
        timedOut && !wroteAny
          ? `timeout after ${FIRST_BYTE_TIMEOUT_MS / 1000}s waiting for first byte`
          : error instanceof Error
            ? error.message
            : String(error);
      if (wroteAny) throw new CommittedStreamError(message);
      throw new Error(message);
    } finally {
      clearFirstByteTimer();
    }
  }

  private handlePoll(url: URL): Response {
    if (this.isExpired()) {
      return Response.json({ error: "expired" }, { status: 404 });
    }
    this.ensureSchema();
    const status = this.getMeta("status");
    if (!status) {
      return Response.json({ error: "not found" }, { status: 404 });
    }

    const afterRaw = url.searchParams.get("after");
    let after = 0;
    if (afterRaw !== null && afterRaw !== "") {
      if (!/^\d+$/.test(afterRaw)) {
        return Response.json({ error: "after must be a non-negative integer" }, { status: 400 });
      }
      after = Number(afterRaw);
    }

    const body: {
      chunks: ChunkRow[];
      done: boolean;
      error?: string;
      model?: string;
    } = {
      chunks: this.readChunks(after),
      done: status === "done" || status === "error",
    };
    const error = this.getMeta("error");
    const model = this.getMeta("model");
    if (error) body.error = error;
    if (model) body.model = model;
    return Response.json(body);
  }

  private handleStream(): Response {
    if (this.isExpired()) {
      return Response.json({ error: "expired" }, { status: 404 });
    }
    this.ensureSchema();
    const status = this.getMeta("status");
    if (!status) {
      return Response.json({ error: "not found" }, { status: 404 });
    }

    let cancelled = false;
    let pendingWake: (() => void) | undefined;
    const encoder = this.encoder;

    const waitForChangeOrTimeout = (ms: number): Promise<"change" | "timeout"> =>
      new Promise((resolve) => {
        let settled = false;
        let timer: ReturnType<typeof setTimeout> | undefined;
        const finish = (reason: "change" | "timeout") => {
          if (settled) return;
          settled = true;
          if (timer !== undefined) clearTimeout(timer);
          if (wake) this.waiters.delete(wake);
          if (pendingWake === wake) pendingWake = undefined;
          resolve(reason);
        };
        const wake = () => finish("change");
        timer = setTimeout(() => finish("timeout"), ms);
        pendingWake = wake;
        this.waiters.add(wake);
      });

    const stream = new ReadableStream<Uint8Array>({
      start: (controller) => {
        let closed = false;
        const send = (event: string, data: unknown) => {
          if (closed || cancelled) return;
          controller.enqueue(
            encoder.encode(`event: ${event}\ndata: ${JSON.stringify(data)}\n\n`),
          );
        };

        const pump = async () => {
          let lastSeq = 0;
          try {
            while (!cancelled) {
              const chunks = this.readChunks(lastSeq);
              for (const chunk of chunks) {
                lastSeq = chunk.seq;
                send("delta", chunk);
              }

              const currentStatus = this.getMeta("status") as Status | undefined;
              if (currentStatus === "done") {
                const model = this.getMeta("model");
                send("done", model ? { model } : {});
                break;
              }
              if (currentStatus === "error") {
                send("error", {
                  message: this.getMeta("error") || "generation failed",
                });
                break;
              }
              if (!currentStatus) {
                send("error", { message: "not found" });
                break;
              }

              const reason = await waitForChangeOrTimeout(STREAM_HEARTBEAT_MS);
              if (cancelled) break;
              if (reason === "timeout" && !closed) {
                controller.enqueue(encoder.encode(": keepalive\n\n"));
              }
            }
          } catch (error) {
            if (!cancelled) {
              send("error", {
                message: error instanceof Error ? error.message : String(error),
              });
            }
          } finally {
            if (pendingWake) {
              this.waiters.delete(pendingWake);
              pendingWake = undefined;
            }
            if (!closed) {
              closed = true;
              try {
                controller.close();
              } catch {
                // Stream may already be canceled by the client.
              }
            }
          }
        };

        void pump();
      },
      cancel: () => {
        cancelled = true;
        pendingWake?.();
      },
    });

    return new Response(stream, {
      headers: {
        "Content-Type": "text/event-stream; charset=utf-8",
        "Cache-Control": "no-cache, no-transform",
        Connection: "keep-alive",
        "X-Accel-Buffering": "no",
      },
    });
  }
}
