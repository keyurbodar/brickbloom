#!/usr/bin/env node
// Generate the component reference table for docs/GUIDE.md from
// library/brickbloom.spec.json. Run from the repo root or anywhere:
//   node tools/docs/components-table.mjs
import { readFileSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const specPath = resolve(here, "../../library/brickbloom.spec.json");
const spec = JSON.parse(readFileSync(specPath, "utf8"));

function cell(value) {
  return String(value ?? "")
    .replace(/\r?\n/g, " ")
    .replace(/\|/g, "\\|")
    .trim();
}

const lines = [
  "| Component | Signature | Description |",
  "| --- | --- | --- |",
];

for (const [name, component] of Object.entries(spec.components ?? {})) {
  lines.push(
    `| \`${cell(name)}\` | \`${cell(component.signature)}\` | ${cell(component.description)} |`,
  );
}

process.stdout.write(lines.join("\n") + "\n");
