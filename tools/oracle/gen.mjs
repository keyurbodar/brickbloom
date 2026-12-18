// Golden outputs from the reference implementation (@openuidev/lang-core), for the Luau port.
// Usage: node tools/oracle/gen.mjs   (after building openui/packages/lang-core)
// Writes tests/golden/<module>.json. Each Luau module's spec replays its file.
import fs from "node:fs";
import path from "node:path";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const OPENUI = path.join(ROOT, "openui");
const LANG_CORE = path.join(OPENUI, "packages/lang-core");
const require = createRequire(path.join(LANG_CORE, "package.json"));
const L = require(path.join(LANG_CORE, "dist/index.cjs"));
const z = require("zod/v4");
const OUT = path.join(ROOT, "tests/golden");
const FIXTURES = path.join(ROOT, "tests/fixtures/1.0");
fs.mkdirSync(OUT, { recursive: true });

// ─── Corpus ───────────────────────────────────────────────────────────────────

const corpus = new Map(); // text -> origin
const add = (text, origin) => {
  if (typeof text !== "string" || !text.trim() || text.length > 6000) return;
  if (!corpus.has(text)) corpus.set(text, origin);
};

function walk(dir, fn) {
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, e.name);
    if (e.isDirectory()) {
      if (e.name === "node_modules" || e.name === "dist" || e.name.startsWith(".")) continue;
      walk(p, fn);
    } else fn(p);
  }
}

// 1. Conformance fixtures.
walk(FIXTURES, (p) => {
  const rel = path.relative(FIXTURES, p);
  if (p.endsWith(".oui")) add(fs.readFileSync(p, "utf8"), `fixture:${rel}`);
  if (p.endsWith("chunks.json")) add(JSON.parse(fs.readFileSync(p, "utf8")).join(""), `fixture:${rel}`);
});

// 2. Code blocks in the spec and docs that look like programs.
const looksLikeProgram = (s) => /^\s*\$?[A-Za-z_]\w*\s*=(?!=)/m.test(s);
for (const dir of ["spec", "docs"]) {
  walk(path.join(OPENUI, dir), (p) => {
    if (!/\.(md|mdx)$/.test(p)) return;
    const text = fs.readFileSync(p, "utf8");
    for (const m of text.matchAll(/```[\w-]*\n([\s\S]*?)```/g)) {
      if (looksLikeProgram(m[1]) && !/import |export |const |function |=>|<\/?[A-Z]/.test(m[1]))
        add(m[1], `doc:${path.relative(OPENUI, p)}`);
    }
  });
}

// 3. Program strings in lang-core's own tests.
walk(path.join(LANG_CORE, "src"), (p) => {
  if (!/\.test\.ts$/.test(p)) return;
  const text = fs.readFileSync(p, "utf8");
  for (const m of text.matchAll(/`((?:[^`\\]|\\.)*)`/g)) {
    if (m[1].includes("${")) continue;
    const s = m[1].replace(/\\`/g, "`").replace(/\\\\/g, "\\");
    if (looksLikeProgram(s)) add(s, `test:${path.relative(LANG_CORE, p)}`);
  }
  for (const m of text.matchAll(/"((?:[^"\\\n]|\\.)*)"/g)) {
    let s;
    try {
      s = JSON.parse(`"${m[1]}"`);
    } catch {
      continue;
    }
    if (looksLikeProgram(s) && s.includes("(")) add(s, `test:${path.relative(LANG_CORE, p)}`);
  }
});

// 4. Hand-written edge cases (tools/oracle/corpus/*.oui; one program per file).
const extra = path.join(ROOT, "tools/oracle/corpus");
if (fs.existsSync(extra))
  for (const f of fs.readdirSync(extra).sort())
    if (f.endsWith(".oui")) add(fs.readFileSync(path.join(extra, f), "utf8"), `corpus:${f}`);

const programs = [...corpus.entries()].map(([src, origin]) => ({ src, origin }));

// ─── The test library (as in lang-core's conformance runner) ─────────────────

const spec = JSON.parse(fs.readFileSync(path.join(FIXTURES, "library.json"), "utf8"));
const schema = spec.schema;
const library = {
  ...L.createLibrary({
    components: Object.entries(spec.components).map(([name, { signature, description }]) => {
      const bindable = new Set([...signature.matchAll(/(\w+)\??: \$binding</g)].map((m) => m[1]));
      const props = Object.keys(spec.schema.$defs[name].properties ?? {}).map((key) => {
        const s = z.any();
        if (bindable.has(key)) L.markReactive(s);
        return [key, s];
      });
      return L.defineComponent({ name, description, props: z.object(Object.fromEntries(props)), component: null });
    }),
    root: spec.root,
  }),
  toJSONSchema: () => schema,
};
const FUNCTIONS = { Upper: ({ text }) => String(text ?? "").toUpperCase() };
const functions = Object.fromEntries(
  Object.entries(schema.functions ?? {}).map(([name, f]) => [name, { ...f, fn: FUNCTIONS[name] }]),
);

// ─── Helpers ─────────────────────────────────────────────────────────────────

const json = (v) => (v === undefined ? null : JSON.parse(JSON.stringify(v)));
const safe = (fn) => {
  try {
    return { ok: json(fn()) };
  } catch (e) {
    return { throws: String(e && e.message ? e.message : e) };
  }
};
// Deterministic PRNG for chunk splits.
let seed = 42;
const rand = () => ((seed = (seed * 1103515245 + 12345) % 2147483648) / 2147483648);
const chunksOf = (s) => {
  const out = [];
  let i = 0;
  while (i < s.length) {
    const n = 1 + Math.floor(rand() * 12);
    out.push(s.slice(i, i + n));
    i += n;
  }
  return out;
};
const write = (name, cases) => {
  fs.writeFileSync(path.join(OUT, `${name}.json`), JSON.stringify(cases, null, 1) + "\n");
  console.log(`${name}: ${cases.length} cases`);
};

// ─── Modules ─────────────────────────────────────────────────────────────────

// parser/lexer.ts: tokenize(src)
write("lexer", programs.map(({ src, origin }) => ({ origin, src, out: safe(() => L.tokenize(src)) })));

// parser/statements.ts: autoClose(text) and split(tokenize(text)), on full programs and prefixes.
const prefixes = [];
for (const { src, origin } of programs) {
  prefixes.push({ src, origin });
  for (const cut of [0.25, 0.5, 0.75]) prefixes.push({ src: src.slice(0, Math.floor(src.length * cut)), origin });
}
write(
  "statements",
  prefixes.map(({ src, origin }) => ({
    origin,
    src,
    autoClose: safe(() => L.autoClose(src)),
    split: safe(() => L.split(L.tokenize(src))),
  })),
);

// parser/expressions.ts: parseExpression(tokens of each statement's expression)
const exprCases = [];
for (const { src, origin } of programs) {
  const r = safe(() => L.split(L.tokenize(src)));
  if (!r.ok) continue;
  for (const stmt of L.split(L.tokenize(src))) {
    const tokens = stmt.tokens ?? stmt.expr ?? stmt.value;
    if (!Array.isArray(tokens)) continue;
    exprCases.push({ origin, tokens: json(tokens), out: safe(() => L.parseExpression(tokens)) });
  }
}
write("expressions", exprCases);

// parser/parser.ts: full ParseResult with the fixture library (batch), and prefixes.
const parse = (text) => L.createParser(schema, spec.root).parse(text);
write("parser", prefixes.map(({ src, origin }) => ({ origin, src, out: safe(() => parse(src)) })));

// parser/parser.ts streaming: push chunks, result after each push, then the final result.
write(
  "streaming",
  programs.map(({ src, origin }) => {
    const chunks = chunksOf(src);
    const p = L.createStreamingParser(schema, spec.root);
    const results = [];
    let final;
    try {
      chunks.forEach((c, i) => {
        p.push(c, i === chunks.length - 1);
        // Record a handful of intermediate results to keep the file small.
        if (i % Math.max(1, Math.floor(chunks.length / 6)) === 0) results.push({ after: i, out: json(p.getResult()) });
      });
      final = { ok: json(p.getResult(true)) };
    } catch (e) {
      final = { throws: String(e.message ?? e) };
    }
    return { origin, chunks, results, final };
  }),
);

// parser/merge.ts: mergeStatements(existing, patch)
const mergeCases = [];
walk(path.join(FIXTURES, "editing"), (p) => {
  if (!p.endsWith("patch.oui")) return;
  const dir = path.dirname(p);
  const a = fs.readFileSync(path.join(dir, "input.oui"), "utf8");
  const b = fs.readFileSync(p, "utf8");
  mergeCases.push({ origin: `fixture:${path.relative(FIXTURES, dir)}`, existing: a, patch: b, out: safe(() => L.mergeStatements(a, b)) });
});
for (let i = 0; i + 1 < programs.length && mergeCases.length < 400; i += 3) {
  const a = programs[i].src;
  const b = programs[i + 1].src.split("\n").slice(1, 4).join("\n");
  mergeCases.push({ origin: "pair", existing: a, patch: b, out: safe(() => L.mergeStatements(a, b)) });
  const c = a.split("\n").filter((l) => l.trim()).slice(-1)[0] ?? "";
  const del = (c.match(/^(\$?\w+)\s*=/) ?? [])[1];
  if (del) mergeCases.push({ origin: "delete", existing: a, patch: `${del} = null`, out: safe(() => L.mergeStatements(a, `${del} = null`)) });
}
write("merge", mergeCases);

// runtime: the canonical result at stream end (conformance summary), per program.
function summarizeAction(s, ev) {
  switch (s.type) {
    case "continue_conversation":
      return { action: "ToAssistant", args: s.context == null ? [s.message] : [s.message, s.context] };
    case "open_url":
      return { action: "OpenUrl", args: [s.url] };
    case "set":
      return { action: "Set", args: [s.target, ev(s.valueAST) ?? null] };
    case "reset":
      return { action: "Reset", args: s.targets };
    case "run":
      return { action: "Run", args: [s.statementId] };
    default: {
      const params = s.params ?? {};
      const keys = Object.keys(schema.actions?.[s.name]?.params?.properties ?? params);
      return { action: s.name, args: keys.map((k) => summarize(params[k], ev)) };
    }
  }
}
function summarize(v, ev) {
  if (v == null || typeof v !== "object") return v ?? null;
  if (Array.isArray(v)) return v.map((x) => summarize(x, ev));
  if (v.type === "element") {
    const props = Object.entries(v.props).map(([k, pv]) => [k, summarize(pv, ev)]).filter(([, s]) => s !== null);
    return { type: v.typeName, props: Object.fromEntries(props) };
  }
  if (Array.isArray(v.steps)) return { actions: v.steps.map((s) => summarizeAction(s, ev)) };
  if (v.__reactive === "assign") return { $binding: v.target };
  return Object.fromEntries(Object.entries(v).map(([k, pv]) => [k, summarize(pv, ev)]));
}
function evaluateResult(result) {
  const store = L.createStore();
  store.initialize(result.stateDeclarations ?? {}, {});
  const ctx = {
    getState: (name) => store.get(name) ?? null,
    resolveRef: (name) => {
      const q = result.queryStatements.find((s) => s.statementId === name);
      if (q) return q.defaultsAST ? L.evaluate(q.defaultsAST, ctx) : null;
      const m = result.mutationStatements.some((s) => s.statementId === name);
      return m ? { status: "idle", data: null, error: null } : null;
    },
    functions,
    actions: schema.actions,
  };
  const runtimeErrors = [];
  const tree = L.evaluateRoot(result, { ctx, library, store, errors: runtimeErrors });
  return {
    tree: json(tree),
    root: json(summarize(tree, (ast) => L.evaluate(ast, ctx))),
    errors: [...result.meta.errors.map((e) => ({ source: "parser", ...e, path: e.path || undefined })), ...runtimeErrors].map(
      ({ code, statementId }) => json({ code, statementId }),
    ),
    unresolved: result.meta.unresolved,
    orphans: result.meta.orphaned,
    incomplete: result.meta.incomplete,
    state: json(result.stateDeclarations ?? {}),
    serialized: tree ? safe(() => L.jsonToOpenUI(tree, library)).ok ?? null : null,
  };
}
write("evaluate", programs.map(({ src, origin }) => ({ origin, src, out: safe(() => evaluateResult(parse(src))) })));

// utils/validation.ts: validate(value, parseStructuredRules(rules)) from the validation fixtures.
const valCases = [];
walk(FIXTURES, (p) => {
  if (!p.endsWith("validation.json")) return;
  for (const c of JSON.parse(fs.readFileSync(p, "utf8")).cases)
    valCases.push({ origin: path.relative(FIXTURES, p), rules: c.rules, value: c.value, out: safe(() => L.validate(c.value, L.parseStructuredRules(c.rules)) ?? null) });
});
write("validation", valCases);

console.log(`corpus: ${programs.length} programs`);
