// JS port of relay/src/game-prompt.ts, used by the eval harness so the
// per-game system-prompt section is assembled exactly like the real relay.
// Keep this in sync with relay/src/game-prompt.ts; game-prompt.test.mjs checks
// that both implementations produce identical output.

import { buildLocaleLine } from "./locale.mjs";

export const MAX_GAME_NAME_CHARS = 80;
export const MAX_GAME_ACTIONS_CHARS = 3000;
export const MAX_GAME_CATALOG_CHARS = 4000;
export const MAX_GAME_CONTEXT_CHARS = 2000;
export const MAX_GAME_SECTION_CHARS = 8000;

export const GAME_ACTIONS_INSTRUCTIONS =
  'Use these for buttons that change the game, e.g. @Buy("iron_sword"). Never invent other actions.';
export const GAME_ITEMS_INSTRUCTIONS = "Refer to items by their id.";

const HEADING_LINE = /^\s*#{1,6}(?:\s|$)/;

/**
 * Treats game-provided text as data: drops any line that looks like a
 * markdown heading so it cannot impersonate a prompt section.
 */
export function sanitizeGameText(text) {
  return text
    .replace(/\r\n?/g, "\n")
    .split("\n")
    .filter((line) => !HEADING_LINE.test(line))
    .join("\n")
    .trim();
}

export function buildGameSection(game) {
  if (!game) return "";

  const name =
    game.name === undefined
      ? ""
      : sanitizeGameText(game.name).replace(/\s+/g, " ");
  const actions =
    game.actions === undefined ? "" : sanitizeGameText(game.actions);
  const catalog =
    game.catalog === undefined ? "" : sanitizeGameText(game.catalog);
  const context =
    game.context === undefined ? "" : sanitizeGameText(game.context);

  const subsections = [];
  if (actions) {
    subsections.push(
      `### Game actions\n${GAME_ACTIONS_INSTRUCTIONS}\n${actions}`,
    );
  }
  if (catalog) {
    subsections.push(`### Items\n${GAME_ITEMS_INSTRUCTIONS}\n${catalog}`);
  }
  if (context) {
    subsections.push(`### Player right now\n${context}`);
  }

  if (!name && subsections.length === 0) return "";

  const header = name ? `## This game\nGame: ${name}` : "## This game";
  const section = [header, ...subsections].join("\n\n");
  return section.length > MAX_GAME_SECTION_CHARS
    ? section.slice(0, MAX_GAME_SECTION_CHARS)
    : section;
}

/**
 * Appends the per-game section (and optional locale line) to the static
 * generated system prompt. The static prompt itself is never mutated or
 * regenerated.
 */
export function assembleSystemPrompt(basePrompt, game, locale) {
  const parts = [basePrompt];
  const section = buildGameSection(game);
  if (section) parts.push(section);
  const localeLine = buildLocaleLine(locale);
  if (localeLine) parts.push(localeLine);
  return parts.join("\n\n");
}
