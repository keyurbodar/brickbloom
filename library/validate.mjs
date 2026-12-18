#!/usr/bin/env node
// Validates every Brickbloom example against the library spec and builds the
// full system prompt into library/system-prompt.txt.
import { readFileSync, readdirSync, writeFileSync } from "node:fs";
import { createRequire } from "node:module";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const require = createRequire(import.meta.url);
const here = dirname(fileURLToPath(import.meta.url));
const langCore = require(resolve(here, "../openui/packages/lang-core/dist/index.cjs"));
const { createParser, generateSystemPrompt } = langCore;

const spec = JSON.parse(readFileSync(join(here, "brickbloom.spec.json"), "utf8"));

function loadPromptOptions() {
  const text = readFileSync(join(here, "prompt.md"), "utf8");
  const match = text.match(/```json\s*([\s\S]*?)```/);
  if (!match) throw new Error("library/prompt.md has no ```json PromptOptions block");
  return JSON.parse(match[1]);
}

const promptOptions = loadPromptOptions();
const parser = createParser(spec.schema, spec.root);
const examplesDir = join(here, "examples");
const files = readdirSync(examplesDir)
  .filter((name) => name.endsWith(".oui"))
  .sort();

let failures = 0;
for (const file of files) {
  const source = readFileSync(join(examplesDir, file), "utf8");
  const result = parser.parse(source);
  const meta = result.meta;
  const problems = [];
  if (!result.root) problems.push("no root");
  if (meta.incomplete) problems.push("incomplete program");
  if (meta.errors.length) problems.push(`${meta.errors.length} error(s)`);
  if (meta.unresolved.length) problems.push(`unresolved: ${meta.unresolved.join(", ")}`);
  if (meta.orphaned.length) problems.push(`orphans: ${meta.orphaned.join(", ")}`);

  if (problems.length) {
    failures += 1;
    console.error(`FAIL ${file}: ${problems.join("; ")}`);
    if (meta.errors.length) {
      console.error(JSON.stringify(meta.errors, null, 2));
    }
  } else {
    console.log(`ok   ${file}`);
  }
}

if (failures > 0) {
  console.error(`\n${files.length - failures}/${files.length} examples clean, ${failures} failed`);
  process.exit(1);
}

console.log(`\n${files.length}/${files.length} examples clean`);

const prompt = generateSystemPrompt({ library: spec, promptOptions });
const promptPath = join(here, "system-prompt.txt");
writeFileSync(promptPath, prompt, "utf8");
const chars = prompt.length;
const tokens = Math.round(chars / 4);
console.log(`wrote ${promptPath}`);
console.log(`system prompt size: ${chars} chars, ${tokens} tokens (chars/4)`);
