#!/usr/bin/env node
// Generates tests/fixtures/brickbloom-blacksmith.spec.json from the base
// Brickbloom spec and the blacksmith game action declarations.
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { mergeGameActions } from "../../library/game-actions.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const root = resolve(here, "../..");
const specPath = resolve(root, "library/brickbloom.spec.json");
const actionsPath = resolve(root, "library/games/blacksmith.actions.json");
const outPath = resolve(root, "tests/fixtures/brickbloom-blacksmith.spec.json");

const spec = JSON.parse(readFileSync(specPath, "utf8"));
const actions = JSON.parse(readFileSync(actionsPath, "utf8"));
const merged = mergeGameActions(spec, actions);

mkdirSync(dirname(outPath), { recursive: true });
writeFileSync(outPath, JSON.stringify(merged, null, 2) + "\n", "utf8");
console.log(`wrote ${outPath}`);
