import { Hono } from "hono";
import {
  AnswerSession,
  MAX_MESSAGE_COUNT,
  MAX_PROMPT_CHARS,
  type Env,
} from "./answer-session";
import { RateLimiter } from "./rate-limiter";
import { validateGame, type GameInfo } from "./game-prompt";
import { validateLocale } from "./locale";

export { AnswerSession, RateLimiter };

const DEFAULT_PLAYER_PER_MIN = 6;
const DEFAULT_SERVER_PER_MIN = 60;

const app = new Hono<{ Bindings: Env }>();

function parsePerMinute(value: string | undefined, fallback: number): number {
  if (typeof value !== "string" || value.trim() === "") return fallback;
  const parsed = Number(value);
  if (!Number.isFinite(parsed) || parsed < 1) return fallback;
  return Math.floor(parsed);
}

async function checkRateLimit(
  env: Env,
  key: string,
  limit: number,
): Promise<Response | null> {
  const stub = env.RATE_LIMITER.get(env.RATE_LIMITER.idFromName(key));
  const response = await stub.fetch("https://rate-limiter/consume", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ limit }),
  });
  if (response.status === 429) {
    return response;
  }
  if (!response.ok) {
    throw new Error(`rate limiter failed with status ${response.status}`);
  }
  await response.body?.cancel();
  return null;
}

function constantTimeEqual(a: string, b: string): boolean {
  const encoder = new TextEncoder();
  const left = encoder.encode(a);
  const right = encoder.encode(b);
  let diff = left.byteLength ^ right.byteLength;
  const length = Math.max(left.byteLength, right.byteLength);
  for (let i = 0; i < length; i++) {
    diff |= (left[i] ?? 0) ^ (right[i] ?? 0);
  }
  return diff === 0;
}

app.get("/healthz", (c) => c.json({ ok: true }));

app.use("/v1/*", async (c, next) => {
  const header = c.req.header("Authorization") ?? "";
  const secret = c.env.RELAY_SECRET;
  const expected = secret ? `Bearer ${secret}` : "";
  if (!secret || !constantTimeEqual(header, expected)) {
    return c.json({ error: "unauthorized" }, 401);
  }
  await next();
});

app.post("/v1/answers", async (c) => {
  let payload: {
    messages?: unknown;
    playerId?: unknown;
    serverId?: unknown;
    game?: unknown;
    locale?: unknown;
  };
  try {
    const raw = (await c.req.json()) as unknown;
    if (raw === null || typeof raw !== "object" || Array.isArray(raw)) {
      return c.json({ error: "invalid json" }, 400);
    }
    payload = raw as {
      messages?: unknown;
      playerId?: unknown;
      serverId?: unknown;
      game?: unknown;
      locale?: unknown;
    };
  } catch {
    return c.json({ error: "invalid json" }, 400);
  }

  const messages = payload.messages;
  if (
    !Array.isArray(messages) ||
    messages.length === 0 ||
    !messages.every(
      (message) =>
        message !== null &&
        typeof message === "object" &&
        typeof (message as { role?: unknown }).role === "string" &&
        typeof (message as { content?: unknown }).content === "string",
    )
  ) {
    return c.json(
      { error: "messages must be a non-empty array of {role, content} strings" },
      400,
    );
  }

  if (messages.length > MAX_MESSAGE_COUNT) {
    return c.json({ error: "too many messages" }, 413);
  }
  if (
    messages.some(
      (message) =>
        (message as { content: string }).content.length > MAX_PROMPT_CHARS,
    )
  ) {
    return c.json({ error: "prompt too long" }, 413);
  }

  const gameValidation = validateGame(payload.game);
  if (!gameValidation.ok) {
    return c.json({ error: gameValidation.error }, gameValidation.status);
  }
  const game: GameInfo | undefined = gameValidation.game;

  const localeValidation = validateLocale(payload.locale);
  if (!localeValidation.ok) {
    return c.json({ error: localeValidation.error }, localeValidation.status);
  }
  const locale: string | undefined = localeValidation.locale;

  const { playerId, serverId } = payload;
  if (
    playerId !== undefined &&
    (typeof playerId !== "string" || playerId.length === 0)
  ) {
    return c.json({ error: "playerId must be a non-empty string" }, 400);
  }
  if (
    serverId !== undefined &&
    (typeof serverId !== "string" || serverId.length === 0)
  ) {
    return c.json({ error: "serverId must be a non-empty string" }, 400);
  }

  if (typeof playerId === "string") {
    const limited = await checkRateLimit(
      c.env,
      `player:${playerId}`,
      parsePerMinute(c.env.PLAYER_PER_MIN, DEFAULT_PLAYER_PER_MIN),
    );
    if (limited) return limited;
  }
  if (typeof serverId === "string") {
    const limited = await checkRateLimit(
      c.env,
      `server:${serverId}`,
      parsePerMinute(c.env.SERVER_PER_MIN, DEFAULT_SERVER_PER_MIN),
    );
    if (limited) return limited;
  }

  const id = crypto.randomUUID();
  const stub = c.env.ANSWER_SESSION.get(
    c.env.ANSWER_SESSION.idFromName(id),
  );
  const startResponse = await stub.fetch("https://answer-session/start", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ messages, game, locale }),
  });
  if (!startResponse.ok) {
    return c.json({ error: "failed to start answer" }, 502);
  }

  return c.json({ id });
});

app.get("/v1/answers/:id/stream", async (c) => {
  const id = c.req.param("id");
  const stub = c.env.ANSWER_SESSION.get(
    c.env.ANSWER_SESSION.idFromName(id),
  );
  return stub.fetch("https://answer-session/stream");
});

app.get("/v1/answers/:id/poll", async (c) => {
  const afterRaw = c.req.query("after") ?? "0";
  if (!/^\d+$/.test(afterRaw)) {
    return c.json({ error: "after must be a non-negative integer" }, 400);
  }
  const id = c.req.param("id");
  const stub = c.env.ANSWER_SESSION.get(
    c.env.ANSWER_SESSION.idFromName(id),
  );
  return stub.fetch(`https://answer-session/poll?after=${afterRaw}`);
});

app.notFound((c) => c.json({ error: "not found" }, 404));

app.onError((error, c) => {
  console.error("[relay] request failed", error);
  return c.json({ error: "internal error" }, 500);
});

export default app;
