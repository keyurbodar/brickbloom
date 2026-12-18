// Generates docs/CONFORMANCE.md from a real test run.
// Usage (from repo root): node tools/report/conformance.mjs
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const RESULTS_JSON = path.join(ROOT, "build/conformance-results.json");
const OUT_DOC = path.join(ROOT, "docs/CONFORMANCE.md");

const lune = process.env.LUNE ?? path.join(os.homedir(), ".rokit/bin/lune");
fs.mkdirSync(path.dirname(RESULTS_JSON), { recursive: true });

const run = spawnSync(lune, ["run", "tests/run", "--", "--json", "build/conformance-results.json"], {
  cwd: ROOT,
  encoding: "utf8",
});
const stdout = run.stdout ?? "";
const stderr = run.stderr ?? "";
if (run.error) {
  console.error(`Failed to run ${lune}: ${run.error.message}`);
  process.exit(1);
}
if (!fs.existsSync(RESULTS_JSON)) {
  console.error(`Test runner did not write ${RESULTS_JSON}`);
  if (stdout) console.error(stdout);
  if (stderr) console.error(stderr);
  process.exit(1);
}

const report = JSON.parse(fs.readFileSync(RESULTS_JSON, "utf8"));
const results = report.results ?? [];
const passed = Number(report.passed ?? results.filter((r) => r.ok).length);
const failed = Number(report.failed ?? results.filter((r) => !r.ok).length);
const total = passed + failed;

const readText = (...parts) => fs.readFileSync(path.join(...parts), "utf8").trim();
const dirsIn = (dir) =>
  fs
    .readdirSync(dir, { withFileTypes: true })
    .filter((e) => e.isDirectory())
    .map((e) => e.name)
    .sort();

// ─── Fixture categories and interactions ─────────────────────────────────────

const FIXTURES = path.join(ROOT, "tests/fixtures/1.0");
const categories = dirsIn(FIXTURES);
const conformanceResults = results.filter((r) => r.file === "tests/conformance.spec.luau");
const categoryRows = categories.map((category) => {
  const rows = conformanceResults.filter((r) => r.name.startsWith(`${category}/`));
  return {
    category,
    passed: rows.filter((r) => r.ok).length,
    total: rows.length,
  };
});

const interactionResults = results.filter(
  (r) => r.file === "tests/interactions.spec.luau" && r.name.endsWith("#interactions"),
);
const interactionsPassed = interactionResults.filter((r) => r.ok).length;
const interactionsTotal = interactionResults.length;

// ─── Golden oracle suites ────────────────────────────────────────────────────

const GOLDEN_ORDER = ["lexer", "statements", "expressions", "parser", "streaming", "merge", "evaluate", "validation"];
const goldenRows = GOLDEN_ORDER.map((suite) => {
  const data = JSON.parse(fs.readFileSync(path.join(ROOT, "tests/golden", `${suite}.json`), "utf8"));
  const cases = Array.isArray(data) ? data.length : 0;
  const rows = results.filter((r) => r.file === `tests/golden/${suite}.spec.luau`);
  const ok = rows.filter((r) => r.ok).length;
  const status = rows.length > 0 && ok === rows.length ? "PASS" : "FAIL";
  return { suite, cases, ok, tests: rows.length, status };
});

// ─── Spec section → evidence mapping ─────────────────────────────────────────

const GOLDEN_KEYWORDS = {
  lexer: ["lexer", "lexical"],
  statements: ["statements", "statement"],
  expressions: ["expressions", "expression", "operator"],
  parser: ["parser", "grammar"],
  streaming: ["streaming", "streamed"],
  merge: ["merge", "editing"],
  evaluate: ["evaluation", "evaluate", "value", "coercion", "operator", "member", "function", "reference", "serialization"],
  validation: ["validation", "validate"],
};

// Explicit mappings only for headings whose text has no keyword hit.
// Keys are the exact heading text in openui/spec/language.md.
const EXPLICIT = {
  "1.2 Source text": { fixtures: ["grammar", "streaming"], golden: ["parser"] },
  "2. Program model": { fixtures: ["entry", "evaluation"], golden: ["statements", "parser", "evaluate"] },
  "8.1 Drop and render": { fixtures: ["errors"], golden: ["evaluate"] },
  "10. Client checklist": { fixtures: categories, golden: GOLDEN_ORDER },
  "Appendix B. Conformance fixtures": { fixtures: categories, golden: [] },
  // The official fixtures have no @Each case; the golden programs do (lang-core oracle).
  "3.5 Iteration with `@Each`": { fixtures: [], golden: ["lexer", "statements", "parser", "streaming", "merge", "evaluate"] },
};

// Headings that describe the document itself rather than behavior.
const NOT_APPLICABLE = new Set(["1.1 Notation", "Appendix C. Changelog"]);

const STOPWORDS = new Set([
  "and", "the", "with", "from", "what", "into", "that", "this", "are", "for", "its", "has", "have",
  "not", "but", "all", "can", "may", "must", "should", "is", "of", "to", "in", "on", "a", "an", "as",
  "by", "or", "at", "be", "it", "element",
]);
const TOKEN_ALIASES = new Map([
  ["reference", "ref"],
  ["coercion", "coerce"],
  ["op", "operator"],
  ["serialization", "roundtrip"],
  ["lexical", "lex"],
  ["expression", "expr"],
]);

function canonicalToken(raw) {
  let t = raw.toLowerCase();
  if (t.length > 4 && t.endsWith("ies")) t = `${t.slice(0, -3)}y`;
  else if (t.length > 3 && t.endsWith("s") && !t.endsWith("ss") && !t.endsWith("us")) t = t.slice(0, -1);
  return TOKEN_ALIASES.get(t) ?? t;
}

function tokens(text) {
  return text
    .replace(/`/g, " ")
    .toLowerCase()
    .split(/[^a-z0-9@]+/)
    .map(canonicalToken)
    .filter((t) => t.length >= 3 && !STOPWORDS.has(t) && !/^\d+$/.test(t));
}

const fixtureCases = [];
for (const category of categories) {
  for (const name of dirsIn(path.join(FIXTURES, category))) {
    fixtureCases.push({
      category,
      name,
      tokens: new Set(tokens(`${category} ${name}`)),
    });
  }
}

const goldenKeywordSets = Object.fromEntries(
  Object.entries(GOLDEN_KEYWORDS).map(([suite, words]) => [suite, new Set(words.flatMap((w) => tokens(w)))]),
);

const specText = readText(ROOT, "openui/spec/language.md");
const headings = [];
for (const line of specText.split("\n")) {
  const m = line.match(/^(#{2,3})[ \t]+(.+?)\s*$/);
  if (m) headings.push(m[2]);
}

const categoryOrder = new Map(categories.map((c, i) => [c, i]));
const goldenOrder = new Map(GOLDEN_ORDER.map((s, i) => [s, i]));

const sectionRows = headings.map((heading) => {
  const ht = tokens(heading);
  const fixtureSet = new Set();
  for (const c of fixtureCases) {
    if (ht.some((t) => c.tokens.has(t))) fixtureSet.add(c.category);
  }
  const goldenSet = new Set();
  for (const suite of GOLDEN_ORDER) {
    const kws = goldenKeywordSets[suite];
    if (ht.some((t) => kws.has(t))) goldenSet.add(suite);
  }
  if (fixtureSet.size === 0 && goldenSet.size === 0 && EXPLICIT[heading]) {
    for (const f of EXPLICIT[heading].fixtures) fixtureSet.add(f);
    for (const g of EXPLICIT[heading].golden) goldenSet.add(g);
  }
  const fixtures = [...fixtureSet].sort(
    (a, b) =>
      (categoryOrder.has(a) ? categoryOrder.get(a) : 999) - (categoryOrder.has(b) ? categoryOrder.get(b) : 999),
  );
  const golden = [...goldenSet].sort(
    (a, b) =>
      (goldenOrder.has(a) ? goldenOrder.get(a) : 999) - (goldenOrder.has(b) ? goldenOrder.get(b) : 999),
  );
  const parts = [];
  if (fixtures.length) parts.push(`fixtures: ${fixtures.map((x) => `\`${x}\``).join(", ")}`);
  if (golden.length) parts.push(`golden: ${golden.map((x) => `\`${x}\``).join(", ")}`);
  if (!parts.length && NOT_APPLICABLE.has(heading)) {
    return { heading, evidence: "n/a (describes the document, no behavior)", covered: true };
  }
  return { heading, evidence: parts.length ? parts.join("; ") : "not covered", covered: parts.length > 0 };
});

// ─── Upstream commit and date ────────────────────────────────────────────────

const upstreamPath = ["tests/fixtures/1.0/UPSTREAM_COMMIT", "tests/fixtures/UPSTREAM_COMMIT"]
  .map((p) => path.join(ROOT, p))
  .find((p) => fs.existsSync(p));
const upstreamCommit = upstreamPath ? fs.readFileSync(upstreamPath, "utf8").trim() : "unknown";
const upstreamRel = upstreamPath ? path.relative(ROOT, upstreamPath) : "(missing)";
const date = new Date().toISOString().slice(0, 10);

// ─── Write docs/CONFORMANCE.md ───────────────────────────────────────────────

const escapeCell = (s) => String(s).replace(/\|/g, "\\|");
const summaryLine = stdout
  .split("\n")
  .map((l) => l.trim())
  .filter(Boolean)
  .at(-1);

const lines = [];
lines.push("# OpenUI Lang conformance coverage", "");
lines.push(
  `Generated on **${date}** by \`tools/report/conformance.mjs\` from a live \`lune run tests/run\` run. Every number below is read from that run or from the golden JSON files; nothing is hand-written.`,
  "",
);
lines.push(`- Upstream spec commit: \`${upstreamCommit}\` (from \`${upstreamRel}\`)`);
lines.push("- Spec: `openui/spec/language.md`");
lines.push("- Conformance fixtures: `tests/fixtures/1.0/`");
lines.push("- Reproduce from repo root: `node tools/report/conformance.mjs`");
lines.push(
  "- Underlying test command: `~/.rokit/bin/lune run tests/run -- --json build/conformance-results.json`",
  "",
);

lines.push("## Overall totals", "");
lines.push("| Metric | Count |");
lines.push("| --- | ---: |");
lines.push(`| Passed | ${passed} |`);
lines.push(`| Failed | ${failed} |`);
lines.push(`| Total | ${total} |`);
lines.push("");
if (summaryLine) lines.push(`Lune runner summary: \`${summaryLine}\``, "");

if (failed > 0) {
  const failing = results.filter((r) => !r.ok);
  lines.push("### Failing tests", "");
  for (const r of failing) {
    lines.push(`- \`${r.file}\` > ${r.name.replace(/\n/g, " ")}`);
  }
  lines.push("");
}

lines.push("## Conformance fixtures (level 1)", "");
lines.push("| Category | Passed | Total |");
lines.push("| --- | ---: | ---: |");
for (const row of categoryRows) {
  lines.push(`| ${row.category} | ${row.passed} | ${row.total} |`);
}
const catPassed = categoryRows.reduce((n, r) => n + r.passed, 0);
const catTotal = categoryRows.reduce((n, r) => n + r.total, 0);
lines.push(`| **Total** | **${catPassed}** | **${catTotal}** |`);
lines.push("");

lines.push("## Level 2 interactions", "");
lines.push("| Suite | Passed | Total |");
lines.push("| --- | ---: | ---: |");
lines.push(`| \`interactions.json\` cases | ${interactionsPassed} | ${interactionsTotal} |`);
lines.push("");

lines.push("## Golden oracle suites", "");
lines.push("Case counts are read from `tests/golden/<suite>.json`; status is from the matching Luau spec run.", "");
lines.push("| Suite | Cases | Tests | Status |");
lines.push("| --- | ---: | ---: | --- |");
for (const row of goldenRows) {
  lines.push(`| \`${row.suite}\` | ${row.cases} | ${row.ok}/${row.tests} | ${row.status} |`);
}
lines.push("");

lines.push("## Spec section → evidence", "");
lines.push(
  "Each top-level (`##`) and second-level (`###`) heading of `openui/spec/language.md` is listed. Evidence is derived by keyword match of the heading text against fixture case names and golden suite names; headings with no keyword hit use the small explicit mapping in `tools/report/conformance.mjs`, and headings with no evidence are marked **not covered**.",
  "",
);
lines.push("| Spec section | Evidence |");
lines.push("| --- | --- |");
for (const row of sectionRows) {
  lines.push(`| ${escapeCell(row.heading)} | ${escapeCell(row.evidence)} |`);
}
lines.push("");

fs.mkdirSync(path.dirname(OUT_DOC), { recursive: true });
fs.writeFileSync(OUT_DOC, lines.join("\n"));

if (stderr.trim()) console.error(stderr.trim());
if (failed > 0 || run.status !== 0) {
  console.error(
    `Wrote ${path.relative(ROOT, OUT_DOC)} with ${failed} failed test(s); see Overall totals in the report.`,
  );
} else {
  console.log(`Wrote ${path.relative(ROOT, OUT_DOC)}: ${passed} passed, ${failed} failed.`);
}
