import { SELF, fetchMock } from "cloudflare:test";
import { afterAll, afterEach, beforeAll, describe, expect, it } from "vitest";
import {
  MAX_LOCALE_CHARS,
  buildLocaleLine,
  languageNameForLocale,
  validateLocale,
} from "../src/locale";
import { assembleSystemPrompt, type GameInfo } from "../src/game-prompt";
import { SYSTEM_PROMPT } from "../src/system-prompt.generated";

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

async function captureSystemPrompt(payload: {
  messages: Array<{ role: string; content: string }>;
  game?: unknown;
  locale?: unknown;
}): Promise<string> {
  let seenSystem = "";
  fetchMock
    .get(LLM_ORIGIN)
    .intercept({ path: LLM_PATH, method: "POST" })
    .reply((options) => {
      const parsed = JSON.parse(bodyText(options.body)) as {
        messages: Array<{ role: string; content: string }>;
      };
      seenSystem = parsed.messages[0]?.content ?? "";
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
  return seenSystem;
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

describe("locale validation", () => {
  it("accepts absent and valid locale tags", () => {
    expect(validateLocale(undefined)).toEqual({ ok: true, locale: undefined });
    for (const locale of [
      "en",
      "es",
      "pt-br",
      "fr",
      "de",
      "it",
      "ja",
      "ko",
      "zh-cn",
      "zh-tw",
      "ru",
      "tr",
      "id",
      "th",
      "vi",
      "pl",
      "ar",
      "en-US",
      "ab-bcdefgh-bcde",
    ]) {
      expect(locale.length).toBeLessThanOrEqual(MAX_LOCALE_CHARS);
      expect(validateLocale(locale)).toEqual({ ok: true, locale });
    }
  });

  it("rejects wrong types and invalid tags with 400", () => {
    for (const value of [null, 3, true, {}, []]) {
      expect(validateLocale(value)).toEqual({
        ok: false,
        status: 400,
        error: "locale must be a string",
      });
    }
    for (const value of [
      "",
      "e",
      "EN",
      "english",
      "en_US",
      "pt-br-",
      "en--us",
      "-en",
      "en-",
      "en-u",
      "abc-bcdefgh-bcdefg",
    ]) {
      expect(validateLocale(value)).toEqual({
        ok: false,
        status: 400,
        error: "locale must be a valid locale tag",
      });
    }
  });

  it("maps common Roblox locales to language names and falls back to the raw tag", () => {
    expect(languageNameForLocale("en")).toBe("English");
    expect(languageNameForLocale("es")).toBe("Spanish");
    expect(languageNameForLocale("pt-br")).toBe("Brazilian Portuguese");
    expect(languageNameForLocale("pt-BR")).toBe("Brazilian Portuguese");
    expect(languageNameForLocale("fr")).toBe("French");
    expect(languageNameForLocale("de")).toBe("German");
    expect(languageNameForLocale("it")).toBe("Italian");
    expect(languageNameForLocale("ja")).toBe("Japanese");
    expect(languageNameForLocale("ko")).toBe("Korean");
    expect(languageNameForLocale("zh-cn")).toBe("Simplified Chinese");
    expect(languageNameForLocale("zh-tw")).toBe("Traditional Chinese");
    expect(languageNameForLocale("ru")).toBe("Russian");
    expect(languageNameForLocale("tr")).toBe("Turkish");
    expect(languageNameForLocale("id")).toBe("Indonesian");
    expect(languageNameForLocale("th")).toBe("Thai");
    expect(languageNameForLocale("vi")).toBe("Vietnamese");
    expect(languageNameForLocale("pl")).toBe("Polish");
    expect(languageNameForLocale("ar")).toBe("Arabic");
    expect(languageNameForLocale("nl-NL")).toBe("nl-NL");
  });

  it("builds the prompt line only for non-English locales", () => {
    expect(buildLocaleLine(undefined)).toBeUndefined();
    expect(buildLocaleLine("en")).toBeUndefined();
    expect(buildLocaleLine("en-US")).toBeUndefined();
    expect(buildLocaleLine("pt-br")).toBe(PT_BR_LINE);
    expect(buildLocaleLine("ja")).toBe(
      "Write all player-facing text in Japanese (ja). Keep ids, action names, component names and code in English.",
    );
    expect(buildLocaleLine("nl-NL")).toBe(
      "Write all player-facing text in nl-NL (nl-NL). Keep ids, action names, component names and code in English.",
    );
  });

  it("appends the locale line after the game section, or after the base prompt", () => {
    const game: GameInfo = { name: "Ironvale" };
    expect(assembleSystemPrompt(SYSTEM_PROMPT, game, "pt-br")).toBe(
      `${SYSTEM_PROMPT}\n\n## This game\nGame: Ironvale\n\n${PT_BR_LINE}`,
    );
    expect(assembleSystemPrompt(SYSTEM_PROMPT, undefined, "pt-br")).toBe(
      `${SYSTEM_PROMPT}\n\n${PT_BR_LINE}`,
    );
    expect(assembleSystemPrompt(SYSTEM_PROMPT, game, "en")).toBe(
      assembleSystemPrompt(SYSTEM_PROMPT, game),
    );
  });
});

describe("POST /v1/answers locale field", () => {
  it("returns 400 for invalid locales", async () => {
    for (const locale of [123, null, "", "EN", "pt_br", "en_US", "pt-br-"]) {
      const response = await postAnswer({
        messages: [{ role: "user", content: "hi" }],
        locale,
      });
      expect(response.status).toBe(400);
      expect(await response.json()).toEqual({
        error:
          typeof locale === "string"
            ? "locale must be a valid locale tag"
            : "locale must be a string",
      });
    }
  });

  it("appends the pt-br line after the game section in the LLM system prompt", async () => {
    const game = {
      name: "Ironvale",
      actions: "Buy(itemId: string) — Buy an item",
      context: "120 gold",
    };
    const seenSystem = await captureSystemPrompt({
      messages: [{ role: "user", content: "O que posso comprar?" }],
      game,
      locale: "pt-br",
    });

    const expected = assembleSystemPrompt(SYSTEM_PROMPT, game, "pt-br");
    expect(seenSystem).toBe(expected);
    expect(seenSystem.endsWith(`\n\n${PT_BR_LINE}`)).toBe(true);
    expect(seenSystem.indexOf("## This game")).toBeGreaterThan(
      SYSTEM_PROMPT.length,
    );
    expect(seenSystem.indexOf(PT_BR_LINE)).toBeGreaterThan(
      seenSystem.indexOf("### Player right now"),
    );
  });

  it("appends the line after the base prompt when no game is sent", async () => {
    const seenSystem = await captureSystemPrompt({
      messages: [{ role: "user", content: "Hola" }],
      locale: "es",
    });
    expect(seenSystem).toBe(
      `${SYSTEM_PROMPT}\n\nWrite all player-facing text in Spanish (es). Keep ids, action names, component names and code in English.`,
    );
  });

  it("leaves the prompt unchanged for English or absent locales", async () => {
    expect(
      await captureSystemPrompt({
        messages: [{ role: "user", content: "Hello" }],
        locale: "en",
      }),
    ).toBe(SYSTEM_PROMPT);

    expect(
      await captureSystemPrompt({
        messages: [{ role: "user", content: "Hello" }],
        locale: "en-US",
      }),
    ).toBe(SYSTEM_PROMPT);

    expect(
      await captureSystemPrompt({
        messages: [{ role: "user", content: "Hello" }],
      }),
    ).toBe(SYSTEM_PROMPT);
  });
});
