import { SELF, fetchMock } from "cloudflare:test";
import { afterAll, afterEach, beforeAll, describe, expect, it } from "vitest";

const BASE = "https://relay.test";
const AUTH = { Authorization: "Bearer test-relay-secret" };
const LLM_ORIGIN = "https://llm.test";
const LLM_PATH = "/v1/chat/completions";

interface ChatChunk {
  seq: number;
  text: string;
}

interface PollBody {
  chunks: ChatChunk[];
  done: boolean;
  error?: string;
  model?: string;
}

interface SseEvent {
  event: string;
  data: unknown;
}

function sseBody(deltas: string[]): string {
  const lines = deltas.map(
    (delta) =>
      `data: ${JSON.stringify({ choices: [{ delta: { content: delta } }] })}\n\n`,
  );
  lines.push("data: [DONE]\n\n");
  return lines.join("");
}

function bodyText(body: unknown): string {
  if (typeof body === "string") return body;
  if (body instanceof Uint8Array) return new TextDecoder().decode(body);
  if (body instanceof ArrayBuffer) return new TextDecoder().decode(body);
  return String(body);
}

function headerValue(headers: unknown, name: string): string | undefined {
  if (!headers) return undefined;
  if (headers instanceof Headers) return headers.get(name) ?? undefined;
  const record = headers as Record<string, string>;
  const key = Object.keys(record).find(
    (candidate) => candidate.toLowerCase() === name.toLowerCase(),
  );
  return key ? record[key] : undefined;
}

function parseSse(text: string): SseEvent[] {
  const events: SseEvent[] = [];
  for (const block of text.split("\n\n")) {
    if (!block.trim()) continue;
    let event = "message";
    const dataLines: string[] = [];
    for (const line of block.split("\n")) {
      if (line.startsWith("event:")) event = line.slice(6).trim();
      else if (line.startsWith("data:")) dataLines.push(line.slice(5).trim());
    }
    if (dataLines.length === 0) continue;
    events.push({ event, data: JSON.parse(dataLines.join("\n")) });
  }
  return events;
}

async function createAnswer(content = "Show me a card") {
  const response = await SELF.fetch(`${BASE}/v1/answers`, {
    method: "POST",
    headers: { ...AUTH, "Content-Type": "application/json" },
    body: JSON.stringify({
      messages: [{ role: "user", content }],
    }),
  });
  expect(response.status).toBe(200);
  return (await response.json()) as { id: string };
}

async function poll(id: string, after = 0): Promise<PollBody> {
  const response = await SELF.fetch(`${BASE}/v1/answers/${id}/poll?after=${after}`, {
    headers: AUTH,
  });
  expect(response.status).toBe(200);
  return (await response.json()) as PollBody;
}

async function waitForDone(id: string): Promise<PollBody> {
  for (let attempt = 0; attempt < 100; attempt++) {
    const body = await poll(id);
    if (body.done) return body;
    await new Promise((resolve) => setTimeout(resolve, 10));
  }
  throw new Error("answer did not finish");
}

beforeAll(() => {
  fetchMock.activate();
  fetchMock.disableNetConnect();
});

afterEach(() => {
  fetchMock.assertNoPendingInterceptors();
});

afterAll(() => {
  fetchMock.deactivate();
});

describe("relay", () => {
  it("serves /healthz without auth and requires bearer auth on /v1 routes", async () => {
    const health = await SELF.fetch(`${BASE}/healthz`);
    expect(health.status).toBe(200);
    expect(await health.json()).toEqual({ ok: true });

    const createBody = JSON.stringify({
      messages: [{ role: "user", content: "hi" }],
    });

    const noAuth = await SELF.fetch(`${BASE}/v1/answers`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: createBody,
    });
    expect(noAuth.status).toBe(401);

    const wrongAuth = await SELF.fetch(`${BASE}/v1/answers`, {
      method: "POST",
      headers: {
        Authorization: "Bearer wrong-secret",
        "Content-Type": "application/json",
      },
      body: createBody,
    });
    expect(wrongAuth.status).toBe(401);

    const pollNoAuth = await SELF.fetch(`${BASE}/v1/answers/abc/poll?after=0`);
    expect(pollNoAuth.status).toBe(401);

    const streamNoAuth = await SELF.fetch(`${BASE}/v1/answers/abc/stream`);
    expect(streamNoAuth.status).toBe(401);
  });

  it("create → poll → stream → done with 3 mocked deltas, continuing without a client", async () => {
    let seen: { model: string; stream: boolean; system: string; messages: unknown } | undefined;
    fetchMock
      .get(LLM_ORIGIN)
      .intercept({ path: LLM_PATH, method: "POST" })
      .reply((options) => {
        const parsed = JSON.parse(bodyText(options.body)) as {
          model: string;
          stream: boolean;
          messages: Array<{ role: string; content: string }>;
        };
        seen = {
          model: parsed.model,
          stream: parsed.stream,
          system: parsed.messages[0]?.content ?? "",
          messages: parsed.messages.slice(1),
        };
        return {
          statusCode: 200,
          data: sseBody(["root", " = ", "Stack([text])"]),
          responseOptions: { headers: { "content-type": "text/event-stream" } },
        };
      });

    // Create the DO answer and do not connect to /stream while it generates.
    const { id } = await createAnswer("Show me a card");

    // Polling observes the finished, stored result without any stream client.
    const finished = await waitForDone(id);
    expect(finished.done).toBe(true);
    expect(finished.error).toBeUndefined();
    expect(finished.model).toBe("model-a");
    expect(finished.chunks).toEqual([
      { seq: 1, text: "root" },
      { seq: 2, text: " = " },
      { seq: 3, text: "Stack([text])" },
    ]);

    expect(seen?.model).toBe("model-a");
    expect(seen?.stream).toBe(true);
    expect(seen?.system).toContain("openui-lang");
    expect(seen?.system).toContain("Panel");
    expect(seen?.messages).toEqual([
      { role: "user", content: "Show me a card" },
    ]);

    // after=seq returns only chunks after that sequence number.
    const afterOne = await poll(id, 1);
    expect(afterOne).toEqual({
      chunks: [
        { seq: 2, text: " = " },
        { seq: 3, text: "Stack([text])" },
      ],
      done: true,
      model: "model-a",
    });

    // SSE stream replays stored chunks, then emits done.
    const streamResponse = await SELF.fetch(`${BASE}/v1/answers/${id}/stream`, {
      headers: AUTH,
    });
    expect(streamResponse.status).toBe(200);
    expect(streamResponse.headers.get("content-type")).toContain("text/event-stream");
    const events = parseSse(await streamResponse.text());
    expect(events).toEqual([
      { event: "delta", data: { seq: 1, text: "root" } },
      { event: "delta", data: { seq: 2, text: " = " } },
      { event: "delta", data: { seq: 3, text: "Stack([text])" } },
      { event: "done", data: { model: "model-a" } },
    ]);
  });

  it("streams live deltas and then done while generation is still running", async () => {
    fetchMock
      .get(LLM_ORIGIN)
      .intercept({ path: LLM_PATH, method: "POST" })
      .reply(200, sseBody(["one", " two", " three"]), {
        headers: { "content-type": "text/event-stream" },
      })
      // Delay the LLM response so the SSE client connects while the DO is running.
      .delay(100);

    const { id } = await createAnswer("Give me three parts");
    const streamResponse = await SELF.fetch(`${BASE}/v1/answers/${id}/stream`, {
      headers: AUTH,
    });
    expect(streamResponse.status).toBe(200);
    const events = parseSse(await streamResponse.text());
    expect(events).toEqual([
      { event: "delta", data: { seq: 1, text: "one" } },
      { event: "delta", data: { seq: 2, text: " two" } },
      { event: "delta", data: { seq: 3, text: " three" } },
      { event: "done", data: { model: "model-a" } },
    ]);

    const finalPoll = await poll(id, 2);
    expect(finalPoll).toEqual({
      chunks: [{ seq: 3, text: " three" }],
      done: true,
      model: "model-a",
    });
  });

  it("continues generating after the SSE client disconnects", async () => {
    fetchMock
      .get(LLM_ORIGIN)
      .intercept({ path: LLM_PATH, method: "POST" })
      .reply(200, sseBody(["after", " ", "disconnect"]), {
        headers: { "content-type": "text/event-stream" },
      })
      .delay(150);

    const { id } = await createAnswer("Disconnect early");
    const streamResponse = await SELF.fetch(`${BASE}/v1/answers/${id}/stream`, {
      headers: AUTH,
    });
    expect(streamResponse.status).toBe(200);
    const reader = streamResponse.body?.getReader();
    expect(reader).toBeDefined();
    await reader!.cancel();

    const finished = await waitForDone(id);
    expect(finished).toEqual({
      chunks: [
        { seq: 1, text: "after" },
        { seq: 2, text: " " },
        { seq: 3, text: "disconnect" },
      ],
      done: true,
      model: "model-a",
    });
  });

  it("falls back to the second model when the first model returns 404", async () => {
    const seenModels: string[] = [];
    const seenSessions: string[] = [];
    const origin = fetchMock.get(LLM_ORIGIN);

    origin
      .intercept({ path: LLM_PATH, method: "POST" })
      .reply((options) => {
        const parsed = JSON.parse(bodyText(options.body)) as { model: string };
        seenModels.push(parsed.model);
        seenSessions.push(headerValue(options.headers, "x-opencode-session") ?? "");
        return {
          statusCode: 404,
          data: JSON.stringify({ error: { message: "unknown model" } }),
          responseOptions: { headers: { "content-type": "application/json" } },
        };
      });

    origin
      .intercept({ path: LLM_PATH, method: "POST" })
      .reply((options) => {
        const parsed = JSON.parse(bodyText(options.body)) as { model: string };
        seenModels.push(parsed.model);
        seenSessions.push(headerValue(options.headers, "x-opencode-session") ?? "");
        return {
          statusCode: 200,
          data: sseBody(["fallback", " ", "answer"]),
          responseOptions: { headers: { "content-type": "text/event-stream" } },
        };
      });

    const { id } = await createAnswer("Trigger fallback");
    const finished = await waitForDone(id);

    expect(seenModels).toEqual(["model-a", "model-b"]);
    expect(seenSessions[0]).toBeTruthy();
    expect(seenSessions[1]).toBe(seenSessions[0]);
    expect(finished).toEqual({
      chunks: [
        { seq: 1, text: "fallback" },
        { seq: 2, text: " " },
        { seq: 3, text: "answer" },
      ],
      done: true,
      model: "model-b",
    });

    const streamResponse = await SELF.fetch(`${BASE}/v1/answers/${id}/stream`, {
      headers: AUTH,
    });
    const events = parseSse(await streamResponse.text());
    expect(events.at(-1)).toEqual({ event: "done", data: { model: "model-b" } });
  });

  it("reports an error event and poll error when every model fails", async () => {
    const origin = fetchMock.get(LLM_ORIGIN);
    origin
      .intercept({ path: LLM_PATH, method: "POST" })
      .reply(500, JSON.stringify({ error: "boom" }), {
        headers: { "content-type": "application/json" },
      })
      .times(3);

    const { id } = await createAnswer("Trigger all failures");
    const finished = await waitForDone(id);
    expect(finished.done).toBe(true);
    expect(finished.chunks).toEqual([]);
    expect(finished.error).toContain("All models failed");
    expect(finished.error).toContain("model-a");
    expect(finished.error).toContain("model-b");
    expect(finished.error).toContain("model-c");
    expect(finished.model).toBeUndefined();

    const streamResponse = await SELF.fetch(`${BASE}/v1/answers/${id}/stream`, {
      headers: AUTH,
    });
    const events = parseSse(await streamResponse.text());
    expect(events).toHaveLength(1);
    expect(events[0]?.event).toBe("error");
    expect((events[0]?.data as { message: string }).message).toContain(
      "All models failed",
    );
  });

  it("returns 404 for an unknown answer id", async () => {
    const pollResponse = await SELF.fetch(
      `${BASE}/v1/answers/does-not-exist/poll?after=0`,
      { headers: AUTH },
    );
    expect(pollResponse.status).toBe(404);

    const streamResponse = await SELF.fetch(
      `${BASE}/v1/answers/does-not-exist/stream`,
      { headers: AUTH },
    );
    expect(streamResponse.status).toBe(404);
  });
});
