// Shared Brickbloom system-prompt builder used by library/validate.mjs and the
// relay's build-time prompt generator.
import { readFileSync } from "node:fs";
import { createRequire } from "node:module";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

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
const { generateSystemPrompt } = langCore;

export function loadPromptOptions(promptPath = resolve(here, "prompt.md")) {
  const text = readFileSync(promptPath, "utf8");
  const match = text.match(/```json\s*([\s\S]*?)```/);
  if (!match) throw new Error("library/prompt.md has no ```json PromptOptions block");
  return JSON.parse(match[1]);
}

export function buildSystemPrompt({ spec, promptOptions, examplesNote }) {
  const prompt = generateSystemPrompt({ library: spec, promptOptions });
  if (!examplesNote) return prompt;
  const marker = "\n## Examples\n\n";
  if (!prompt.includes(marker)) {
    throw new Error("Generated prompt has no Examples section for examplesNote");
  }
  return prompt.replace(marker, `${marker}${examplesNote}\n\n`);
}
