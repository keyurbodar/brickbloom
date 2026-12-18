import { SELF, fetchMock } from "cloudflare:test";
import { afterAll, afterEach, beforeAll, describe, expect, it } from "vitest";
import { MAX_PROMPT_CHARS } from "../src/answer-session";
import { SYSTEM_PROMPT } from "../src/system-prompt.generated";

const BASE = "https://relay.test";
const AUTH = { Authorization: "Bearer test-relay-secret" };
const LLM_ORIGIN = "https://llm.test";
const LLM_PATH = "/v1/chat/completions";

interface ChatMessage {
  role: string;
  content: string;
}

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

function bodyText(body: unknown): string {
  if (typeof body === "string") return body;
  if (body instanceof Uint8Array) return new TextDecoder().decode(body);
  if (body instanceof ArrayBuffer) return new TextDecoder().decode(body);
  return String(body);
}

async function postAnswer(payload: unknown): Promise<Response> {
  return SELF.fetch(`${BASE}/v1/answers`, {
    method: "POST",
    headers: { ...AUTH, "Content-Type": "application/json" },
    body: JSON.stringify(payload),
  });
}

async function poll(id: string): Promise<PollBody> {
  const response = await SELF.fetch(`${BASE}/v1/answers/${id}/poll?after=0`, {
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

/**
 * Sends the payload to the real HTTP endpoint while mocking the LLM, and
 * returns the raw request body string plus the parsed chat messages.
 */
async function captureLlmRequest(payload: unknown): Promise<{
  rawBody: string;
  messages: ChatMessage[];
}> {
  let seenRawBody = "";
  let seenMessages: ChatMessage[] = [];
  fetchMock
    .get(LLM_ORIGIN)
    .intercept({ path: LLM_PATH, method: "POST" })
    .reply((options) => {
      seenRawBody = bodyText(options.body);
      const parsed = JSON.parse(seenRawBody) as { messages: ChatMessage[] };
      seenMessages = parsed.messages;
      return {
        statusCode: 200,
        data: sseBody(["ok"]),
        responseOptions: { headers: { "content-type": "text/event-stream" } },
      };
    });

  const response = await postAnswer(payload);
  expect(response.status).toBe(200);
  const { id } = (await response.json()) as { id: string };
  const finished = await waitForDone(id);
  expect(finished.done).toBe(true);
  expect(finished.error).toBeUndefined();

  // The interceptor only runs when the relay actually calls the LLM.
  expect(seenRawBody).not.toBe("");
  return { rawBody: seenRawBody, messages: seenMessages };
}

const PT_BR_LINE =
  "Write all player-facing text in Brazilian Portuguese (pt-br). Keep ids, action names, component names and code in English.";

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

describe("POST /v1/answers follow-up history", () => {
  it("converts a stored follow-up in a 3-turn history while leaving plain turns unchanged", async () => {
    const storedFollowUp =
      ']]>openui:content\nTell me more\n]]>openui:context\n["User clicked: Tell me more",{},{"itemId":"iron_sword"}]';
    const assistantTurn = 'root = Stack([Text("Here is a sword")])';

    const { rawBody, messages } = await captureLlmRequest({
      messages: [
        { role: "user", content: "Show me a sword" },
        { role: "assistant", content: assistantTurn },
        { role: "user", content: storedFollowUp },
      ],
      playerId: "player-1",
      serverId: "server-1",
    });

    expect(messages).toEqual([
      { role: "system", content: SYSTEM_PROMPT },
      { role: "user", content: "Show me a sword" },
      { role: "assistant", content: assistantTurn },
      {
        role: "user",
        content:
          'Tell me more\ncontext and form values = ["User clicked: Tell me more",{},{"itemId":"iron_sword"}]',
      },
    ]);
    expect(rawBody).not.toContain("]]>openui:");
    for (const message of messages) {
      expect(message.content).not.toContain("]]>openui:");
    }
  });

  it("strips markers from a stored assistant turn before sending it to the LLM", async () => {
    const storedAssistant =
      ']]>openui:content?library=x\nroot = Text("hi")\n]]>openui:context\n{}\n]]>openui:end';

    const { rawBody, messages } = await captureLlmRequest({
      messages: [
        { role: "user", content: "Say hi" },
        { role: "assistant", content: storedAssistant },
        { role: "user", content: "Again" },
      ],
      playerId: "player-2",
      serverId: "server-2",
    });

    expect(messages.slice(1)).toEqual([
      { role: "user", content: "Say hi" },
      { role: "assistant", content: 'root = Text("hi")' },
      { role: "user", content: "Again" },
    ]);
    expect(rawBody).not.toContain("]]>openui:");
  });

  it("puts the game section before a trailing pt-br locale line in the system message", async () => {
    const game = {
      name: "Ironvale",
      actions: "Buy(itemId: string) — Buy an item",
      context: "120 gold",
    };

    const { messages } = await captureLlmRequest({
      messages: [{ role: "user", content: "O que posso comprar?" }],
      playerId: "player-3",
      serverId: "server-3",
      game,
      locale: "pt-br",
    });

    const system = messages[0];
    expect(system?.role).toBe("system");
    const content = system?.content ?? "";
    expect(content.startsWith(SYSTEM_PROMPT)).toBe(true);
    expect(content).toContain("## This game\nGame: Ironvale");
    expect(content).toContain(
      "### Game actions\nUse these for buttons that change the game, e.g. @Buy(\"iron_sword\"). Never invent other actions.\nBuy(itemId: string) — Buy an item",
    );
    expect(content).toContain("### Player right now\n120 gold");
    expect(content.endsWith(`\n\n${PT_BR_LINE}`)).toBe(true);
    expect(content.indexOf("## This game")).toBeGreaterThan(SYSTEM_PROMPT.length);
    expect(content.indexOf(PT_BR_LINE)).toBeGreaterThan(
      content.indexOf("### Player right now"),
    );
    expect(content.trimEnd().split("\n").at(-1)).toBe(PT_BR_LINE);
  });

  it("rejects an oversized stored follow-up with 413 before any LLM call", async () => {
    const padding = "x".repeat(MAX_PROMPT_CHARS);
    const storedFollowUp =
      `]]>openui:content\nTell me more\n]]>openui:context\n["User clicked: Tell me more",{},{"note":"${padding}"}]`;
    expect(storedFollowUp.length).toBeGreaterThan(MAX_PROMPT_CHARS);

    let llmCalled = false;
    fetchMock
      .get(LLM_ORIGIN)
      .intercept({ path: LLM_PATH, method: "POST" })
      .reply(() => {
        llmCalled = true;
        return {
          statusCode: 200,
          data: sseBody(["should not run"]),
          responseOptions: { headers: { "content-type": "text/event-stream" } },
        };
      });

    const response = await postAnswer({
      messages: [
        { role: "user", content: "Show me a sword" },
        { role: "assistant", content: 'root = Stack([Text("Here is a sword")])' },
        { role: "user", content: storedFollowUp },
      ],
      playerId: "player-4",
      serverId: "server-4",
    });

    expect(response.status).toBe(413);
    expect(await response.json()).toEqual({ error: "prompt too long" });
    expect(llmCalled).toBe(false);
    expect(fetchMock.pendingInterceptors()).toHaveLength(1);

    // Clear the unused interceptor so afterEach's pending check stays clean.
    // The runtime MockPool exposes cleanMocks(), though the test type omits it.
    const pool = fetchMock.get(LLM_ORIGIN) as unknown as {
      cleanMocks(): void;
    };
    pool.cleanMocks();
  });
});
