#!/usr/bin/env node
// Validates every Brickbloom example against the library spec and builds the
// full system prompt into library/system-prompt.txt (or
// library/system-prompt.<game>.txt when --game is passed).
import { existsSync, readFileSync, readdirSync, writeFileSync } from "node:fs";
import { createRequire } from "node:module";
import { basename, dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { buildSystemPrompt, loadPromptOptions } from "./build-prompt.mjs";
import { mergeGameActions } from "./game-actions.mjs";

const require = createRequire(import.meta.url);
const here = dirname(fileURLToPath(import.meta.url));
// The published package (installed with the relay) first, so CI needs no reference clone.
const langCore = (() => {
  try {
    return createRequire(resolve(here, "../relay/package.json"))("@openuidev/lang-core");
  } catch {
    return require(resolve(here, "../openui/packages/lang-core/dist/index.cjs"));
  }
})();
const { createParser } = langCore;

// The examples are written for the blacksmith demo, so its actions are merged by default.
// Pass --no-game to check the bare library (examples that use game actions will fail).
const DEFAULT_GAME = new URL("./games/blacksmith.actions.json", import.meta.url).pathname;

function parseArgs(argv) {
  let gameFile = DEFAULT_GAME;
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === "--game") {
      gameFile = argv[i + 1];
      i += 1;
      if (!gameFile) throw new Error("--game requires a path to an actions JSON file");
    } else if (arg.startsWith("--game=")) {
      gameFile = arg.slice("--game=".length);
      if (!gameFile) throw new Error("--game requires a path to an actions JSON file");
    } else if (arg === "--no-game") {
      gameFile = undefined;
    } else {
      throw new Error(`Unknown argument: ${arg}`);
    }
  }
  return { gameFile };
}

function gameNameFromPath(filePath) {
  const raw = basename(filePath);
  const name = raw.replace(/\.actions\.json$/i, "").replace(/\.json$/i, "");
  if (!name) throw new Error(`Cannot derive a game name from ${filePath}`);
  return name;
}

const { gameFile } = parseArgs(process.argv.slice(2));
let spec = JSON.parse(readFileSync(join(here, "brickbloom.spec.json"), "utf8"));
let gameName;
if (gameFile) {
  const gamePath = resolve(process.cwd(), gameFile);
  if (!existsSync(gamePath)) {
    console.error(`Game actions file not found: ${gamePath}`);
    process.exit(1);
  }
  gameName = gameNameFromPath(gamePath);
  const gameActions = JSON.parse(readFileSync(gamePath, "utf8"));
  spec = mergeGameActions(spec, gameActions);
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

const prompt = buildSystemPrompt({ spec, promptOptions });
const promptPath = join(
  here,
  gameName ? `system-prompt.${gameName}.txt` : "system-prompt.txt",
);
writeFileSync(promptPath, prompt, "utf8");
const chars = prompt.length;
const tokens = Math.round(chars / 4);
console.log(`wrote ${promptPath}`);
console.log(`system prompt size: ${chars} chars, ${tokens} tokens (chars/4)`);
