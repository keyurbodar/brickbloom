#!/usr/bin/env node
// Evaluates how well the relay's in-game LLM chain produces valid OpenUI Lang.
// Usage: node tools/eval/run.mjs [--model <name>] [--limit N] [--only <index>]
// Models: iceman-contributor-free (default), subq-savant-1.4-free, hy4-flash
// Indices in --only are 1-based (matching build/eval/<model>/<n>.txt).
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";
import crypto from "node:crypto";
import { mergeGameActions } from "../../library/game-actions.mjs";
import { assembleSystemPrompt } from "./game-prompt.mjs";
import { validateLocale } from "./locale.mjs";

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const OPENUI = path.join(ROOT, "openui");
const LANG_CORE = path.join(OPENUI, "packages/lang-core");
const require = createRequire(path.join(LANG_CORE, "package.json"));
const L = require(path.join(LANG_CORE, "dist/index.cjs"));

const ENDPOINT = "https://opencode.ai/zen/go/v1/chat/completions";
// Mirrors MODEL_OPTIONS in relay/src/answer-session.ts.
const MODEL_OPTIONS = { "hy4-flash": { reasoning_effort: "none" } };
const MODELS = new Set(["iceman-contributor-free", "subq-savant-1.4-free", "hy4-flash"]);
const CONCURRENCY = 4;
const MAX_RETRIES = 2;
const FIRST_BYTE_TIMEOUT_MS = 60_000;
const TOTAL_TIMEOUT_MS = 180_000;

const ALLOWED_EXIT = () => {
  process.exitCode = 0;
};

// ─── CLI ──────────────────────────────────────────────────────────────────────

function parseArgs(argv) {
  let model = "hy4-flash";
  let limit = null;
  let only = null;
  let game = null;
  let locale = null;
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    if (arg === "--model" || arg.startsWith("--model=")) {
      model = arg.includes("=") ? arg.slice(arg.indexOf("=") + 1) : argv[++i];
    } else if (arg === "--limit" || arg.startsWith("--limit=")) {
      const v = arg.includes("=") ? arg.slice(arg.indexOf("=") + 1) : argv[++i];
      limit = Number.parseInt(v, 10);
    } else if (arg === "--only" || arg.startsWith("--only=")) {
      const v = arg.includes("=") ? arg.slice(arg.indexOf("=") + 1) : argv[++i];
      only = String(v)
        .split(",")
        .map((x) => Number.parseInt(x.trim(), 10))
        .filter((x) => Number.isFinite(x));
    } else if (arg === "--game" || arg.startsWith("--game=")) {
      game = arg.includes("=") ? arg.slice(arg.indexOf("=") + 1) : argv[++i];
    } else if (arg === "--locale" || arg.startsWith("--locale=")) {
      locale = arg.includes("=") ? arg.slice(arg.indexOf("=") + 1) : argv[++i];
    }
  }
  return { model, limit, only, game, locale };
}

// ─── Secrets ──────────────────────────────────────────────────────────────────

function parseEnvFile(filePath) {
  const out = {};
  let text;
  try {
    text = fs.readFileSync(filePath, "utf8");
  } catch {
    return out;
  }
  for (const rawLine of text.split(/\r?\n/)) {
    let line = rawLine.trim();
    if (!line || line.startsWith("#")) continue;
    if (line.startsWith("export ")) line = line.slice(7).trim();
    const eq = line.indexOf("=");
    if (eq === -1) continue;
    const key = line.slice(0, eq).trim();
    let value = line.slice(eq + 1).trim();
    if (
      (value.startsWith('"') && value.endsWith('"')) ||
      (value.startsWith("'") && value.endsWith("'"))
    ) {
      value = value.slice(1, -1);
    }
    out[key] = value;
  }
  return out;
}

function getApiKey() {
  if (process.env.OPENCODE_API_KEY) return process.env.OPENCODE_API_KEY;
  const secretsPath = path.join(os.homedir(), ".config/openui-roblox/secrets.env");
  const parsed = parseEnvFile(secretsPath);
  return parsed.OPENCODE_API_KEY || "";
}

function redact(message, key) {
  let s = String(message ?? "");
  if (key) s = s.split(key).join("[redacted]");
  return s;
}

// ─── Inputs / prompt ──────────────────────────────────────────────────────────

// Same spec and prompt builder as the relay (relay/scripts/generate-system-prompt.mjs).
const specPath = path.join(ROOT, "library/brickbloom.spec.json");
const spec = JSON.parse(fs.readFileSync(specPath, "utf8"));
const schema = spec.schema ?? spec;
const { buildSystemPrompt, loadPromptOptions } = await import(
  path.join(ROOT, "library/build-prompt.mjs")
);
const STATIC_SYSTEM_PROMPT = buildSystemPrompt({
  spec,
  promptOptions: loadPromptOptions(),
  examplesNote:
    "Examples use the blacksmith demo's actions; use only the actions listed under 'This game'.",
});
const DEFAULT_GAME_FILE = path.join(ROOT, "tools/eval/game.blacksmith.json");

function loadGameConfig(gameArg) {
  if (gameArg && gameArg.toLowerCase() === "none") {
    return {
      enabled: false,
      gameFile: null,
      game: undefined,
      gameActions: undefined,
      declaredActionNames: new Set(),
      catalogIds: new Set(),
    };
  }
  const gameFile = gameArg
    ? path.resolve(process.cwd(), gameArg)
    : DEFAULT_GAME_FILE;
  if (!fs.existsSync(gameFile)) {
    throw new Error(`Game file not found: ${gameFile}`);
  }
  const game = JSON.parse(fs.readFileSync(gameFile, "utf8"));
  const base = path.basename(gameFile);
  const match = base.match(/^game\.([A-Za-z0-9_-]+)\.json$/i);
  const actionsFile = match
    ? path.join(ROOT, "library/games", `${match[1]}.actions.json`)
    : null;
  if (!actionsFile || !fs.existsSync(actionsFile)) {
    throw new Error(
      `No action declarations found for game file ${gameFile} (expected library/games/<name>.actions.json)`,
    );
  }
  const gameActions = JSON.parse(fs.readFileSync(actionsFile, "utf8"));
  const declaredActionNames = new Set(Object.keys(gameActions.actions ?? {}));
  const catalogIds = new Set();
  for (const rawLine of String(game.catalog ?? "").split(/\r?\n/)) {
    const line = rawLine.trim();
    if (!line || line.startsWith("#")) continue;
    const id = line.split("|")[0].trim();
    if (id) catalogIds.add(id);
  }
  return {
    enabled: true,
    gameFile,
    game,
    gameActions,
    declaredActionNames,
    catalogIds,
  };
}
const PROMPTS = JSON.parse(fs.readFileSync(path.join(ROOT, "tools/eval/prompts.json"), "utf8"));
const KNOWN_COMPONENTS = new Set(Object.keys(spec.components ?? {}));

// ─── SSE / streaming helpers ──────────────────────────────────────────────────

function extractContent(content) {
  if (typeof content === "string") return content;
  if (Array.isArray(content)) {
    return content
      .map((part) => {
        if (typeof part === "string") return part;
        if (part && typeof part === "object" && typeof part.text === "string") return part.text;
        return "";
      })
      .join("");
  }
  return "";
}

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

// Tracks the first statement terminated by a top-level newline, roughly
// mirroring lang-core's streaming statement-boundary rules.
function makeStatementScanner() {
  let mode = "unknown"; // unknown | outside | fenced | done
  let depth = 0;
  let inString = null;
  let escaped = false;
  let hasContent = false;
  let pending = "";
  let firstCompleteAt = null;

  function processCodeLine(line, now) {
    if (firstCompleteAt !== null) return;
    for (let i = 0; i < line.length; i++) {
      const c = line[i];
      if (escaped) {
        escaped = false;
        continue;
      }
      if (inString) {
        if (c === "\\") {
          escaped = true;
        } else if (c === inString) {
          inString = null;
        }
        continue;
      }
      if (c === '"' || c === "'") {
        inString = c;
        hasContent = true;
        continue;
      }
      if (c === "#") break;
      if (c === "/" && line[i + 1] === "/") break;
      if (c === "(" || c === "[" || c === "{") depth++;
      else if (c === ")" || c === "]" || c === "}") depth = Math.max(0, depth - 1);
      if (c !== " " && c !== "\t" && c !== "\r" && c !== "\n") hasContent = true;
    }
    if (depth === 0 && !inString && hasContent) {
      firstCompleteAt = now;
    }
  }

  function processLine(rawLine, now) {
    const line = rawLine.replace(/\r$/, "");
    const trim = line.trim();

    if (mode === "done") return;

    if (mode === "unknown") {
      if (!trim) return;
      if (trim.startsWith("```")) {
        mode = "fenced";
        return;
      }
      mode = "outside";
    }

    if (mode === "fenced") {
      if (trim.startsWith("```")) {
        mode = "done";
        return;
      }
      processCodeLine(line, now);
      return;
    }

    if (mode === "outside") {
      if (trim.startsWith("```")) {
        mode = "fenced";
        return;
      }
      processCodeLine(line, now);
    }
  }

  return {
    push(text, now) {
      pending += text;
      let nl;
      while ((nl = pending.indexOf("\n")) !== -1) {
        const line = pending.slice(0, nl);
        pending = pending.slice(nl + 1);
        processLine(line, now);
      }
    },
    finish(text, now) {
      this.push(text, now);
      if (pending.length > 0 && firstCompleteAt === null) {
        processLine(pending, now);
        pending = "";
      }
      // A single-statement answer with no trailing newline still completes at end.
      if (firstCompleteAt === null && hasContent) firstCompleteAt = now;
      return firstCompleteAt;
    },
    get firstCompleteAt() {
      return firstCompleteAt;
    },
  };
}

// ─── Answer analysis ────────────────────────────────────────────────────────

const BUILTIN_FUNCTIONS = new Set([
  "Each",
  "Count",
  "First",
  "Last",
  "Sum",
  "Avg",
  "Min",
  "Max",
  "Sort",
  "Filter",
  "Round",
  "Abs",
  "Floor",
  "Ceil",
]);
const BUILTIN_ACTIONS = new Set([
  "ToAssistant",
  "OpenUrl",
  "Set",
  "Reset",
  "CopyToClipboard",
]);
const INPUT_COMPONENTS = new Set(["Input", "Select", "Toggle", "Slider", "Stepper"]);
const OPEN_TOKENS = new Set([1, 3, 5]);
const CLOSE_TOKENS = new Set([2, 4, 6]);

function tokenizeActionCalls(text) {
  let tokens;
  try {
    tokens = L.tokenize(text);
  } catch {
    return [];
  }
  const calls = [];
  for (let i = 0; i < tokens.length; i++) {
    const tok = tokens[i];
    if (!tok || tok.t !== 35 || typeof tok.v !== "string") continue;
    const name = tok.v;
    const args = [];
    if (tokens[i + 1] && tokens[i + 1].t === 1) {
      let depth = 0;
      let cur = null;
      for (let k = i + 1; k < tokens.length; k++) {
        const t = tokens[k];
        if (t.t === 1 && depth === 0) {
          depth = 1;
          cur = [];
          continue;
        }
        if (depth === 0) break;
        if (OPEN_TOKENS.has(t.t)) {
          depth++;
          continue;
        }
        if (CLOSE_TOKENS.has(t.t)) {
          depth--;
          if (depth === 0) {
            if (cur && cur.length) args.push(cur);
            break;
          }
          continue;
        }
        if (depth === 1 && t.t === 7) {
          if (cur && cur.length) args.push(cur);
          cur = [];
          continue;
        }
        if (cur) cur.push(t);
      }
    }
    const argStrings = args.map((arg) =>
      arg
        .filter((t) => t.t === 14 && typeof t.v === "string")
        .map((t) => t.v)
        .join(" "),
    );
    const firstStringArg = args[0]
      ? args[0].find((t) => t.t === 14 && typeof t.v === "string")?.v
      : undefined;
    calls.push({ name, argStrings, firstStringArg });
  }
  return calls;
}

function analyzeForms(ast) {
  let formsCount = 0;
  let formsWithUnboundInputs = 0;
  let formInputsCount = 0;
  const unboundInputs = [];

  const collectInputs = (node, out) => {
    if (!node || typeof node !== "object") return;
    if (Array.isArray(node)) {
      for (const item of node) collectInputs(item, out);
      return;
    }
    if (node.type === "element" && INPUT_COMPONENTS.has(node.typeName)) {
      out.push(node);
    }
    for (const value of Object.values(node)) collectInputs(value, out);
  };

  const walk = (node) => {
    if (!node || typeof node !== "object") return;
    if (Array.isArray(node)) {
      for (const item of node) walk(item);
      return;
    }
    if (node.type === "element" && node.typeName === "Form") {
      formsCount++;
      const inputs = [];
      collectInputs(node.props, inputs);
      let unbound = 0;
      for (const input of inputs) {
        formInputsCount++;
        const value = input.props?.value;
        const bound =
          value &&
          typeof value === "object" &&
          (value.k === "StateRef" ||
            (typeof value.n === "string" && value.n.startsWith("$")));
        if (!bound) {
          unbound++;
          unboundInputs.push(
            `${input.typeName}(${input.props?.name ?? "?"})`,
          );
        }
      }
      if (unbound > 0) formsWithUnboundInputs++;
      return;
    }
    for (const value of Object.values(node)) walk(value);
  };

  walk(ast);
  return {
    formsCount,
    formsWithUnboundInputs,
    formInputsCount,
    unboundInputs,
  };
}

function analyzeAnswer(text, ast, declaredActions, catalogIds) {
  const calls = tokenizeActionCalls(text);
  const declaredUsed = new Set();
  const undeclaredUsed = new Set();
  let actionCallsDeclared = 0;
  let actionCallsUndeclared = 0;
  const toAssistantGameEffect = [];
  const catalogIdsUsed = new Set();
  const catalogIdsInvented = new Set();

  for (const call of calls) {
    if (call.name === "ToAssistant") {
      const message = call.argStrings[0] ?? "";
      if (/(buy|equip|accept)/i.test(message)) {
        toAssistantGameEffect.push(message);
      }
      continue;
    }
    if (BUILTIN_ACTIONS.has(call.name) || BUILTIN_FUNCTIONS.has(call.name)) {
      continue;
    }
    if (declaredActions.has(call.name)) {
      declaredUsed.add(call.name);
      actionCallsDeclared++;
    } else {
      undeclaredUsed.add(call.name);
      actionCallsUndeclared++;
    }
    if (call.name === "Buy" || call.name === "Equip") {
      if (call.firstStringArg !== undefined) {
        if (catalogIds.has(call.firstStringArg)) {
          catalogIdsUsed.add(call.firstStringArg);
        } else {
          catalogIdsInvented.add(call.firstStringArg);
        }
      }
    }
  }

  const forms = analyzeForms(ast);
  return {
    actionsDeclaredUsed: [...declaredUsed],
    actionsUndeclaredUsed: [...undeclaredUsed],
    actionCallsDeclared,
    actionCallsUndeclared,
    toAssistantGameEffect,
    catalogIdsUsed: [...catalogIdsUsed],
    catalogIdsInvented: [...catalogIdsInvented],
    ...forms,
  };
}

// ─── One request ──────────────────────────────────────────────────────────────

async function runPrompt({
  index,
  prompt,
  model,
  apiKey,
  systemPrompt,
  parserSchema,
  parserRoot,
  declaredActionNames,
  catalogIds,
}) {
  const base = {
    index,
    prompt,
    model,
    ok: false,
    error: null,
    attempts: 0,
    httpStatus: null,
    metrics: null,
    statements: 0,
    hasRootStatement: false,
    parseErrors: 0,
    parseErrorCodes: {},
    parseErrorDetails: [],
    unknownComponentNames: [],
    unknownComponentCount: 0,
    unresolvedReferences: [],
    unresolvedReferenceCount: 0,
    actionsDeclaredUsed: [],
    actionsUndeclaredUsed: [],
    actionCallsDeclared: 0,
    actionCallsUndeclared: 0,
    toAssistantGameEffect: [],
    catalogIdsUsed: [],
    catalogIdsInvented: [],
    formsCount: 0,
    formsWithUnboundInputs: 0,
    formInputsCount: 0,
    unboundInputs: [],
    streaming: null,
  };

  const t0 = performance.now();
  let attempt = 0;
  let lastError = null;
  let final = null;
  let streamFinal = null;
  let streamParseException = null;

  while (attempt <= MAX_RETRIES) {
    attempt++;
    let controller;
    let firstByteTimer;
    let totalTimer;
    let timedOutStage = null;
    try {
      controller = new AbortController();
      firstByteTimer = setTimeout(() => {
        timedOutStage = "first byte";
        controller.abort();
      }, FIRST_BYTE_TIMEOUT_MS);
      totalTimer = setTimeout(() => {
        timedOutStage = "total";
        controller.abort();
      }, TOTAL_TIMEOUT_MS);

      const response = await fetch(ENDPOINT, {
        method: "POST",
        headers: {
          Authorization: `Bearer ${apiKey}`,
          "Content-Type": "application/json",
          Accept: "text/event-stream",
          "x-opencode-session": crypto.randomUUID(),
          "User-Agent": "openui-roblox-relay/0.1",
        },
        body: JSON.stringify({
          model,
          messages: [
            { role: "system", content: systemPrompt },
            { role: "user", content: prompt },
          ],
          stream: true,
          ...(MODEL_OPTIONS[model] ?? {}),
        }),
        signal: controller.signal,
      });

      const headersMs = performance.now() - t0;

      if (!response.ok) {
        let detail = "";
        try {
          detail = await response.text();
          if (detail.length > 400) detail = detail.slice(0, 400) + "…";
        } catch {
          // ignore
        }
        const err = new Error(`HTTP ${response.status}${detail ? ` ${detail}` : ""}`);
        err.status = response.status;
        clearTimeout(firstByteTimer);
        clearTimeout(totalTimer);
        if ((response.status === 429 || response.status >= 500) && attempt <= MAX_RETRIES) {
          lastError = err;
          await sleep(1000 * 2 ** (attempt - 1));
          continue;
        }
        throw err;
      }

      const reader = response.body?.getReader();
      if (!reader) throw new Error("response had no body");

      const decoder = new TextDecoder();
      let buffer = "";
      let text = "";
      let ttfbMs = null;
      let firstTokenMs = null;
      let chunkCount = 0;
      let sawAny = false;

      const streamParser = L.createStreamingParser(parserSchema, parserRoot);
      streamParseException = null;
      const scanner = makeStatementScanner();

      const recordChunk = (content) => {
        const now = performance.now() - t0;
        if (firstTokenMs === null) firstTokenMs = now;
        text += content;
        chunkCount++;
        scanner.push(content, now);
        if (!streamParseException) {
          try {
            streamParser.push(content, false);
          } catch (e) {
            streamParseException = redact(e instanceof Error ? e.message : String(e), apiKey);
          }
        }
      };

      const handleLine = (rawLine) => {
        const line = rawLine.replace(/\r$/, "");
        if (!line || line.startsWith(":")) return;
        if (!line.startsWith("data:")) return;
        const data = line.slice(5).trim();
        if (!data || data === "[DONE]") return;
        let parsed;
        try {
          parsed = JSON.parse(data);
        } catch {
          return;
        }
        const obj = parsed;
        if (obj && obj.error) {
          const message =
            typeof obj.error === "string"
              ? obj.error
              : obj.error.message || JSON.stringify(obj.error);
          throw new Error(`provider stream error: ${message}`);
        }
        const choice = obj?.choices?.[0];
        const content = extractContent(choice?.delta?.content ?? choice?.message?.content);
        if (!content) return;
        sawAny = true;
        clearTimeout(firstByteTimer);
        recordChunk(content);
      };

      while (true) {
        const { done, value } = await reader.read();
        if (done) break;
        if (value && value.byteLength > 0) {
          if (ttfbMs === null) {
            ttfbMs = performance.now() - t0;
            clearTimeout(firstByteTimer);
          }
        }
        if (value) {
          buffer += decoder.decode(value, { stream: true });
          let nl;
          while ((nl = buffer.indexOf("\n")) !== -1) {
            handleLine(buffer.slice(0, nl));
            buffer = buffer.slice(nl + 1);
          }
        }
      }
      buffer += decoder.decode();
      if (buffer.trim()) handleLine(buffer);
      clearTimeout(firstByteTimer);
      clearTimeout(totalTimer);

      const totalMs = performance.now() - t0;
      const firstCompleteStatementMs = scanner.finish("", totalMs);
      streamFinal = null;
      if (!streamParseException) {
        try {
          streamFinal = streamParser.push("", true);
        } catch (e) {
          streamParseException = redact(e instanceof Error ? e.message : String(e), apiKey);
        }
      }
      if (!sawAny) {
        // Keep an HTTP-OK empty stream visible as a failure, not a silent zero.
        lastError = new Error("stream ended before any text token");
        final = {
          text,
          headersMs,
          ttfbMs,
          firstTokenMs,
          firstCompleteStatementMs,
          totalMs,
          chunkCount,
          streamFinal,
          streamParseException,
          emptyStream: true,
        };
        break;
      }
      final = {
        text,
        headersMs,
        ttfbMs,
        firstTokenMs,
        firstCompleteStatementMs,
        totalMs,
        chunkCount,
        streamFinal,
        streamParseException,
        emptyStream: false,
      };
      break;
    } catch (e) {
      clearTimeout(firstByteTimer);
      clearTimeout(totalTimer);
      const rawMessage = e instanceof Error ? e.message : String(e);
      const message =
        timedOutStage && !/abort/i.test(rawMessage)
          ? `${rawMessage} (${timedOutStage} timeout)`
          : timedOutStage && /abort/i.test(rawMessage)
            ? `timeout waiting for ${timedOutStage}`
            : rawMessage;
      lastError = new Error(redact(message, apiKey));
      // Only retry failures that happened before any stream content was committed.
      if (!final && attempt <= MAX_RETRIES) {
        await sleep(1000 * 2 ** (attempt - 1));
        continue;
      }
      break;
    }
  }

  if (!final) {
    return {
      ...base,
      _rawText: "",
      attempts: attempt,
      error: redact(lastError?.message || "request failed", apiKey),
      metrics: {
        headersMs: null,
        ttfbMs: null,
        firstTokenMs: null,
        firstCompleteStatementMs: null,
        totalMs: Math.round(performance.now() - t0),
        chars: 0,
      },
    };
  }

  const text = final.text ?? "";
  let batch = null;
  let batchException = null;
  try {
    const parser = L.createParser(parserSchema, parserRoot);
    batch = parser.parse(text);
  } catch (e) {
    batchException = redact(e instanceof Error ? e.message : String(e), apiKey);
  }

  const statementsRaw = (() => {
    try {
      return L.split(L.tokenize(text));
    } catch {
      return [];
    }
  })();
  const hasRootStatement = statementsRaw.some((s) => s.id === "root");

  const errors = batch?.meta?.errors ?? [];
  const parseErrorCodes = {};
  for (const err of errors) {
    parseErrorCodes[err.code] = (parseErrorCodes[err.code] ?? 0) + 1;
  }
  const unknownComponentNames = [
    ...new Set(
      errors
        .filter((e) => e.code === "unknown-component")
        .map((e) => e.component)
        .filter((name) => name && !KNOWN_COMPONENTS.has(name)),
    ),
  ];
  const unresolvedReferences = [...new Set(batch?.meta?.unresolved ?? [])];

  const streamErrors = streamFinal?.meta?.errors ?? [];
  const streamUnknown = [
    ...new Set(
      streamErrors
        .filter((e) => e.code === "unknown-component")
        .map((e) => e.component)
        .filter((name) => name && !KNOWN_COMPONENTS.has(name)),
    ),
  ];

  const streaming = {
    statements: streamFinal?.meta?.statementCount ?? 0,
    parseErrors: streamErrors.length,
    unknownComponentNames: streamUnknown,
    unresolvedReferences: [...new Set(streamFinal?.meta?.unresolved ?? [])],
    matchesBatch:
      !!batch &&
      !!streamFinal &&
      batch.meta.statementCount === streamFinal.meta.statementCount &&
      batch.meta.errors.length === streamFinal.meta.errors.length &&
      JSON.stringify(batch.meta.unresolved) === JSON.stringify(streamFinal.meta.unresolved),
    parseException: streamParseException,
  };

  const analysis = analyzeAnswer(
    text,
    batch?.root ?? null,
    declaredActionNames,
    catalogIds,
  );

  return {
    ...base,
    _rawText: text,
    ...analysis,
    ok: !batchException && !final.emptyStream,
    error: final.emptyStream
      ? "stream ended before any text token"
      : batchException
        ? `parse exception: ${batchException}`
        : lastError
          ? redact(lastError.message, apiKey)
          : null,
    attempts: attempt,
    metrics: {
      headersMs: Math.round(final.headersMs ?? 0),
      ttfbMs: final.ttfbMs === null ? null : Math.round(final.ttfbMs),
      firstTokenMs: final.firstTokenMs === null ? null : Math.round(final.firstTokenMs),
      firstCompleteStatementMs:
        final.firstCompleteStatementMs === null
          ? null
          : Math.round(final.firstCompleteStatementMs),
      totalMs: Math.round(final.totalMs ?? 0),
      chars: text.length,
      streamChunks: final.chunkCount,
    },
    statements: batch?.meta?.statementCount ?? 0,
    hasRootStatement,
    parseErrors: errors.length,
    parseErrorCodes,
    parseErrorDetails: errors.map((e) => ({
      code: e.code,
      statementId: e.statementId,
      component: e.component,
      path: e.path,
      message: e.message,
    })),
    unknownComponentNames,
    unknownComponentCount: unknownComponentNames.length,
    unresolvedReferences,
    unresolvedReferenceCount: unresolvedReferences.length,
    streaming,
  };
}

// ─── Summary / report ─────────────────────────────────────────────────────────

function fmtMs(v) {
  return v === null || v === undefined ? "-" : String(v);
}

function buildMarkdown(summary) {
  const rows = summary.rows;
  const errCount = rows.filter((r) => !r.ok).length;
  const avg = (selector) => {
    const vals = rows.map(selector).filter((v) => typeof v === "number" && Number.isFinite(v));
    if (!vals.length) return null;
    return Math.round(vals.reduce((a, b) => a + b, 0) / vals.length);
  };
  const lines = [];
  lines.push(`# OpenUI eval — ${summary.model}`);
  lines.push("");
  lines.push(`Ran at: ${summary.ranAt}`);
  lines.push(`Endpoint: \`${summary.endpoint}\``);
  lines.push(`Game: ${summary.selection?.game ?? "none"}`);
  lines.push(`Prompts: ${rows.length} (requests failed: ${errCount})`);
  lines.push("");
  lines.push(
    "| # | Prompt | TTFB ms | 1st stmt ms | Total ms | Chars | Stmts | Root | Parse err | Unknown comp | Unresolved | Notes |",
  );
  lines.push("|---:|---|---:|---:|---:|---:|---:|:---:|---:|---|---:|---|");
  for (const r of rows) {
    const prompt = r.prompt.replace(/\|/g, "\\|").replace(/\r?\n/g, " ");
    const snippet = prompt.length > 42 ? prompt.slice(0, 39) + "..." : prompt;
    const m = r.metrics || {};
    const notes = [];
    if (r.error) notes.push(r.error);
    if (r.parseErrorCodes && Object.keys(r.parseErrorCodes).length) {
      notes.push(
        Object.entries(r.parseErrorCodes)
          .map(([k, v]) => `${k}:${v}`)
          .join(","),
      );
    }
    if (r.unknownComponentNames?.length) notes.push(`bad:${r.unknownComponentNames.join("+")}`);
    if (r.unresolvedReferences?.length) notes.push(`unres:${r.unresolvedReferences.join("+")}`);
    if (r.actionsUndeclaredUsed?.length) {
      notes.push(`undeclared:${r.actionsUndeclaredUsed.join("+")}`);
    }
    if (r.catalogIdsInvented?.length) {
      notes.push(`invented:${r.catalogIdsInvented.join("+")}`);
    }
    if (r.toAssistantGameEffect?.length) notes.push("toAssistant-game-effect");
    if (r.formsWithUnboundInputs > 0) {
      notes.push(`unboundInputs:${r.unboundInputs.join("+")}`);
    }
    if (r.streaming && !r.streaming.matchesBatch) notes.push("stream!=batch");
    const noteText = notes.join("; ").replace(/\|/g, "\\|").slice(0, 160);
    lines.push(
      `| ${r.index} | ${snippet.replace(/\|/g, "\\|")} | ${fmtMs(m.ttfbMs)} | ${fmtMs(
        m.firstCompleteStatementMs,
      )} | ${fmtMs(m.totalMs)} | ${fmtMs(m.chars)} | ${r.statements} | ${
        r.hasRootStatement ? "yes" : "no"
      } | ${r.parseErrors} | ${r.unknownComponentCount} | ${r.unresolvedReferenceCount} | ${noteText} |`,
    );
  }
  lines.push("");
  lines.push("## Aggregate");
  lines.push("");
  lines.push(`- Average TTFB: ${fmtMs(avg((r) => r.metrics?.ttfbMs))} ms`);
  lines.push(
    `- Average first complete statement: ${fmtMs(
      avg((r) => r.metrics?.firstCompleteStatementMs),
    )} ms`,
  );
  lines.push(`- Average total time: ${fmtMs(avg((r) => r.metrics?.totalMs))} ms`);
  lines.push(`- Requests ok: ${rows.length - errCount}/${rows.length}`);
  lines.push(
    `- Answers with root statement: ${rows.filter((r) => r.hasRootStatement).length}/${rows.length}`,
  );
  lines.push(
    `- Answers with parse errors: ${rows.filter((r) => r.parseErrors > 0).length}/${rows.length}`,
  );
  lines.push(
    `- Answers with unknown components: ${rows.filter((r) => r.unknownComponentCount > 0).length}/${rows.length}`,
  );
  lines.push(
    `- Answers with unresolved references: ${rows.filter((r) => r.unresolvedReferenceCount > 0).length}/${rows.length}`,
  );
  if (summary.unknownComponentFrequency && Object.keys(summary.unknownComponentFrequency).length) {
    lines.push(
      `- Unknown component names: ${Object.entries(summary.unknownComponentFrequency)
        .sort((a, b) => b[1] - a[1])
        .map(([k, v]) => `${k} (${v})`)
        .join(", ")}`,
    );
  }
  lines.push(
    `- Streaming/batch mismatches: ${rows.filter((r) => r.streaming && !r.streaming.matchesBatch).length}`,
  );
  const collect = (field) => {
    const counts = {};
    let total = 0;
    for (const r of rows) {
      for (const name of r[field] ?? []) {
        counts[name] = (counts[name] ?? 0) + 1;
        total++;
      }
    }
    return { counts, total };
  };
  const fmtCounts = (counts) =>
    Object.entries(counts)
      .sort((a, b) => b[1] - a[1])
      .map(([k, v]) => `${k} (${v})`)
      .join(", ");
  const declaredActions = collect("actionsDeclaredUsed");
  const undeclaredActions = collect("actionsUndeclaredUsed");
  const catalogUsed = collect("catalogIdsUsed");
  const catalogInvented = collect("catalogIdsInvented");
  const answersWithDeclared = rows.filter((r) => (r.actionCallsDeclared ?? 0) > 0).length;
  const answersWithUndeclared = rows.filter((r) => (r.actionCallsUndeclared ?? 0) > 0).length;
  const totalDeclared = rows.reduce((sum, r) => sum + (r.actionCallsDeclared ?? 0), 0);
  const totalUndeclared = rows.reduce((sum, r) => sum + (r.actionCallsUndeclared ?? 0), 0);
  lines.push(
    `- Answers using declared game actions: ${answersWithDeclared}/${rows.length} (${totalDeclared} calls${
      declaredActions.total ? `; ${fmtCounts(declaredActions.counts)}` : ""
    })`,
  );
  lines.push(
    `- Answers using undeclared actions: ${answersWithUndeclared}/${rows.length} (${totalUndeclared} calls${
      undeclaredActions.total ? `; ${fmtCounts(undeclaredActions.counts)}` : ""
    })`,
  );
  lines.push(
    `- Answers using ToAssistant for game effects: ${
      rows.filter((r) => (r.toAssistantGameEffect?.length ?? 0) > 0).length
    }/${rows.length}`,
  );
  const answersWithForms = rows.filter((r) => (r.formsCount ?? 0) > 0).length;
  const answersWithUnboundForms = rows.filter(
    (r) => (r.formsWithUnboundInputs ?? 0) > 0,
  ).length;
  const totalForms = rows.reduce((sum, r) => sum + (r.formsCount ?? 0), 0);
  const totalUnboundForms = rows.reduce(
    (sum, r) => sum + (r.formsWithUnboundInputs ?? 0),
    0,
  );
  const totalFormInputs = rows.reduce((sum, r) => sum + (r.formInputsCount ?? 0), 0);
  const totalUnboundInputs = rows.reduce(
    (sum, r) => sum + (r.unboundInputs?.length ?? 0),
    0,
  );
  lines.push(
    `- Answers with forms: ${answersWithForms}/${rows.length} (${totalForms} forms, ${totalFormInputs} inputs)`,
  );
  lines.push(
    `- Answers with forms whose inputs lack $ bindings: ${answersWithUnboundForms}/${rows.length} (${totalUnboundForms} forms, ${totalUnboundInputs} unbound inputs)`,
  );
  lines.push(
    `- Answers using catalog ids: ${
      rows.filter((r) => (r.catalogIdsUsed?.length ?? 0) > 0).length
    }/${rows.length} (${catalogUsed.total} calls${
      catalogUsed.total ? `; ${fmtCounts(catalogUsed.counts)}` : ""
    })`,
  );
  lines.push(
    `- Answers using invented catalog ids: ${
      rows.filter((r) => (r.catalogIdsInvented?.length ?? 0) > 0).length
    }/${rows.length} (${catalogInvented.total} calls${
      catalogInvented.total ? `; ${fmtCounts(catalogInvented.counts)}` : ""
    })`,
  );
  lines.push("");
  return lines.join("\n");
}

// ─── Main ─────────────────────────────────────────────────────────────────────

async function main() {
  const args = parseArgs(process.argv.slice(2));
  if (!MODELS.has(args.model)) {
    console.error(
      `Unknown model "${args.model}". Expected one of: ${[...MODELS].join(", ")}`,
    );
    return;
  }
  if (!Array.isArray(PROMPTS) || PROMPTS.length === 0) {
    console.error("tools/eval/prompts.json is empty or invalid");
    return;
  }

  const apiKey = getApiKey();
  if (!apiKey) {
    console.error(
      "OPENCODE_API_KEY is not set and was not found in ~/.config/openui-roblox/secrets.env",
    );
    return;
  }

  let locale;
  if (args.locale !== null) {
    const localeValidation = validateLocale(args.locale);
    if (!localeValidation.ok) {
      console.error(localeValidation.error);
      return;
    }
    locale = localeValidation.locale;
  }

  let indices = PROMPTS.map((_, i) => i + 1);
  if (args.only && args.only.length > 0) {
    indices = indices.filter((i) => args.only.includes(i));
  } else if (Number.isFinite(args.limit) && args.limit > 0) {
    indices = indices.slice(0, args.limit);
  }
  if (indices.length === 0) {
    console.error("No prompts selected");
    return;
  }

  const outDir = path.join(ROOT, "build/eval", args.model);
  fs.mkdirSync(outDir, { recursive: true });

  const gameConfig = loadGameConfig(args.game);
  const activeSpec = gameConfig.gameActions
    ? mergeGameActions(spec, gameConfig.gameActions)
    : spec;
  const parserSchema = activeSpec.schema ?? activeSpec;
  const parserRoot = activeSpec.root;
  const systemPrompt = assembleSystemPrompt(
    STATIC_SYSTEM_PROMPT,
    gameConfig.game,
    locale,
  );

  const tasks = indices.map((index) => ({
    index,
    prompt: PROMPTS[index - 1],
    model: args.model,
    apiKey,
    systemPrompt,
    parserSchema,
    parserRoot,
    declaredActionNames: gameConfig.declaredActionNames,
    catalogIds: gameConfig.catalogIds,
  }));
  const results = new Array(tasks.length);
  let next = 0;

  const worker = async () => {
    while (true) {
      const i = next++;
      if (i >= tasks.length) return;
      const task = tasks[i];
      const result = await runPrompt(task);
      results[i] = result;
      console.log(
        `[${task.index}/${PROMPTS.length}] ${args.model} ${
          result.ok ? "ok" : "ERR"
        } ttfb=${fmtMs(result.metrics?.ttfbMs)}ms total=${fmtMs(
          result.metrics?.totalMs,
        )}ms chars=${result.metrics?.chars ?? 0} stmts=${result.statements} errs=${
          result.parseErrors
        }`,
      );
    }
  };

  await Promise.all(Array.from({ length: Math.min(CONCURRENCY, tasks.length) }, () => worker()));

  const rawTexts = new Map();
  const rows = results.filter(Boolean).map((r) => {
    rawTexts.set(r.index, r._rawText ?? "");
    delete r._rawText;
    return r;
  });

  for (const r of rows) {
    const raw = rawTexts.get(r.index) ?? "";
    fs.writeFileSync(path.join(outDir, `${r.index}.txt`), raw, "utf8");
  }

  rows.sort((a, b) => a.index - b.index);

  const unknownComponentFrequency = {};
  for (const r of rows) {
    for (const name of r.unknownComponentNames ?? []) {
      unknownComponentFrequency[name] = (unknownComponentFrequency[name] ?? 0) + 1;
    }
  }

  const summary = {
    model: args.model,
    ranAt: new Date().toISOString(),
    endpoint: ENDPOINT,
    selection: {
      indices,
      limit: args.limit,
      only: args.only,
      game: gameConfig.enabled
        ? path.relative(ROOT, gameConfig.gameFile)
        : "none",
      locale: locale ?? null,
    },
    rows,
    unknownComponentFrequency,
  };

  fs.writeFileSync(
    path.join(outDir, "summary.json"),
    JSON.stringify(summary, null, 2) + "\n",
    "utf8",
  );
  const markdown = buildMarkdown(summary);
  fs.writeFileSync(path.join(outDir, "summary.md"), markdown, "utf8");
  console.log("");
  console.log(markdown);
}

ALLOWED_EXIT();
main()
  .catch((e) => {
    // Never print secrets; redact the key if we can read it safely.
    let key = "";
    try {
      key = getApiKey();
    } catch {
      // ignore
    }
    const msg = e instanceof Error ? e.message : String(e);
    console.error(redact(msg, key));
  })
  .finally(() => {
    process.exitCode = 0;
  });
