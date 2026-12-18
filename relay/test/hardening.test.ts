import {
  SELF,
  env,
  fetchMock,
  runDurableObjectAlarm,
  runInDurableObject,
} from "cloudflare:test";
import { afterAll, afterEach, beforeAll, describe, expect, it, vi } from "vitest";
import {
  CREATION_CLEANUP_MS,
  FINISH_CLEANUP_MS,
  type Env,
} from "../src/answer-session";

declare module "cloudflare:test" {
  interface ProvidedEnv extends Env {}
}

const BASE = "https://relay.test";
const AUTH = { Authorization: "Bearer test-relay-secret" };
const LLM_ORIGIN = "https://llm.test";
const LLM_PATH = "/v1/chat/completions";

interface PollBody {
  chunks: Array<{ seq: number; text: string }>;
  done: boolean;
  error?: string;
  model?: string;
}

function sseBody(deltas: string[]): string {
  const lines = deltas.map(
    (delta) =>
      `data: ${JSON.stringify({ choices: [{ delta: { content: delta } }] })}\n\n`,
  );
  lines.push("data: [DONE]\n\n");
  return lines.join("");
}

function mockLlm(times: number, delayMs?: number): void {
  const scope = fetchMock
    .get(LLM_ORIGIN)
    .intercept({ path: LLM_PATH, method: "POST" })
    .reply(200, sseBody(["ok"]), {
      headers: { "content-type": "text/event-stream" },
    })
    .times(times);
  if (delayMs !== undefined) scope.delay(delayMs);
}

async function postAnswer(payload: {
  messages: Array<{ role: string; content: string }>;
  playerId?: string;
  serverId?: string;
}): Promise<Response> {
  return SELF.fetch(`${BASE}/v1/answers`, {
    method: "POST",
    headers: { ...AUTH, "Content-Type": "application/json" },
    body: JSON.stringify(payload),
  });
}

async function createAnswer(content = "Show me a card"): Promise<{ id: string }> {
  const response = await postAnswer({
    messages: [{ role: "user", content }],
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
  for (let attempt = 0; attempt < 200; attempt++) {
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

describe("relay hardening", () => {
  it("returns 429 after the per-player bucket empties and refills after time advances", async () => {
    vi.useFakeTimers({ toFake: ["Date"] });
    try {
      mockLlm(8);
      const playerId = `player-${crypto.randomUUID()}`;
      const ids: string[] = [];
      const payload = {
        messages: [{ role: "user", content: "hi" }],
        playerId,
      };

      for (let i = 0; i < 6; i++) {
        const response = await postAnswer(payload);
        expect(response.status).toBe(200);
        ids.push(((await response.json()) as { id: string }).id);
      }

      const limited = await postAnswer(payload);
      expect(limited.status).toBe(429);
      const retryAfter = limited.headers.get("retry-after");
      expect(retryAfter).toBeTruthy();
      expect(Number(retryAfter)).toBeGreaterThan(0);
      const limitedBody = (await limited.json()) as {
        error: string;
        retryAfterMs: number;
      };
      expect(limitedBody.error).toBe("rate_limited");
      expect(limitedBody.retryAfterMs).toBeGreaterThan(0);
      expect(limitedBody.retryAfterMs).toBeLessThanOrEqual(10_000);

      // Server quota is a separate bucket even for the same raw identifier.
      const serverBucket = await postAnswer({
        messages: [{ role: "user", content: "hi" }],
        serverId: playerId,
      });
      expect(serverBucket.status).toBe(200);
      ids.push(((await serverBucket.json()) as { id: string }).id);

      // 6/min => one token refills after 10 seconds.
      vi.setSystemTime(Date.now() + 10_000);
      const refilled = await postAnswer(payload);
      expect(refilled.status).toBe(200);
      ids.push(((await refilled.json()) as { id: string }).id);

      // The single refilled token was consumed, so an immediate retry is limited.
      const limitedAgain = await postAnswer(payload);
      expect(limitedAgain.status).toBe(429);

      for (const id of ids) {
        expect((await waitForDone(id)).done).toBe(true);
      }
    } finally {
      vi.useRealTimers();
    }
  });

  it("returns 413 for prompts over 4000 chars and conversations over 20 messages", async () => {
    const tooLong = await postAnswer({
      messages: [{ role: "user", content: "x".repeat(4001) }],
    });
    expect(tooLong.status).toBe(413);
    expect(((await tooLong.json()) as { error: string }).error).toBeTruthy();

    const tooMany = await postAnswer({
      messages: Array.from({ length: 21 }, (_, i) => ({
        role: i % 2 === 0 ? "user" : "assistant",
        content: "hi",
      })),
    });
    expect(tooMany.status).toBe(413);
    expect(((await tooMany.json()) as { error: string }).error).toBeTruthy();
  });

  it("schedules cleanup alarms at creation and finish, then wipes storage", async () => {
    mockLlm(1, 500);
    const { id } = await createAnswer("Cleanup me");
    const stub = env.ANSWER_SESSION.get(env.ANSWER_SESSION.idFromName(id));

    const creationAlarm = await runInDurableObject(stub, (_instance, state) =>
      state.storage.getAlarm(),
    );
    expect(creationAlarm).not.toBeNull();
    const createdAt = Date.now();
    expect(creationAlarm!).toBeGreaterThanOrEqual(
      createdAt + CREATION_CLEANUP_MS - 5_000,
    );
    expect(creationAlarm!).toBeLessThanOrEqual(
      createdAt + CREATION_CLEANUP_MS + 5_000,
    );

    const finished = await waitForDone(id);
    expect(finished.done).toBe(true);
    expect(finished.chunks.length).toBe(1);

    const finishAlarm = await runInDurableObject(stub, (_instance, state) =>
      state.storage.getAlarm(),
    );
    expect(finishAlarm).not.toBeNull();
    const finishedAt = Date.now();
    expect(finishAlarm!).toBeGreaterThanOrEqual(
      finishedAt + FINISH_CLEANUP_MS - 5_000,
    );
    expect(finishAlarm!).toBeLessThanOrEqual(
      finishedAt + FINISH_CLEANUP_MS + 5_000,
    );

    expect(await runDurableObjectAlarm(stub)).toBe(true);

    const after = await runInDurableObject(stub, async (_instance, state) => {
      const tables = state.storage.sql
        .exec("SELECT name FROM sqlite_master WHERE name IN ('meta', 'chunks')")
        .toArray();
      return {
        tables: tables.length,
        expired: state.storage.kv.get("expired"),
        alarm: await state.storage.getAlarm(),
      };
    });
    expect(after.tables).toBe(0);
    expect(after.expired).toBe(true);
    expect(after.alarm).toBeNull();
  });

  it("returns 404 expired on poll and stream after cleanup", async () => {
    mockLlm(1);
    const { id } = await createAnswer("Expire me");
    await waitForDone(id);
    const stub = env.ANSWER_SESSION.get(env.ANSWER_SESSION.idFromName(id));
    expect(await runDurableObjectAlarm(stub)).toBe(true);

    const pollResponse = await SELF.fetch(
      `${BASE}/v1/answers/${id}/poll?after=0`,
      { headers: AUTH },
    );
    expect(pollResponse.status).toBe(404);
    expect(await pollResponse.json()).toEqual({ error: "expired" });

    const streamResponse = await SELF.fetch(`${BASE}/v1/answers/${id}/stream`, {
      headers: AUTH,
    });
    expect(streamResponse.status).toBe(404);
    expect(await streamResponse.json()).toEqual({ error: "expired" });
  });
});
