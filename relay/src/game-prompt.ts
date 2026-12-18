import { buildLocaleLine } from "./locale";

export interface GameInfo {
  name?: string;
  actions?: string;
  catalog?: string;
  context?: string;
}

export const MAX_GAME_NAME_CHARS = 80;
export const MAX_GAME_ACTIONS_CHARS = 3000;
export const MAX_GAME_CATALOG_CHARS = 4000;
export const MAX_GAME_CONTEXT_CHARS = 2000;
export const MAX_GAME_SECTION_CHARS = 8000;

export const GAME_ACTIONS_INSTRUCTIONS =
  'Use these for buttons that change the game, e.g. @Buy("iron_sword"). Never invent other actions.';
export const GAME_ITEMS_INSTRUCTIONS = "Refer to items by their id.";

export type GameField = "name" | "actions" | "catalog" | "context";

const GAME_FIELD_LIMITS: Record<GameField, number> = {
  name: MAX_GAME_NAME_CHARS,
  actions: MAX_GAME_ACTIONS_CHARS,
  catalog: MAX_GAME_CATALOG_CHARS,
  context: MAX_GAME_CONTEXT_CHARS,
};

export type GameValidationResult =
  | { ok: true; game: GameInfo | undefined }
  | { ok: false; status: 400 | 413; error: string };

/**
 * Validates the optional `game` field from a POST /v1/answers body.
 * Wrong shapes/types return 400; oversized text returns 413.
 */
export function validateGame(value: unknown): GameValidationResult {
  if (value === undefined) return { ok: true, game: undefined };
  if (value === null || typeof value !== "object" || Array.isArray(value)) {
    return { ok: false, status: 400, error: "game must be an object" };
  }

  const raw = value as Record<string, unknown>;
  const game: GameInfo = {};
  const fields: GameField[] = ["name", "actions", "catalog", "context"];

  for (const field of fields) {
    const fieldValue = raw[field];
    if (fieldValue === undefined) continue;
    if (typeof fieldValue !== "string") {
      return {
        ok: false,
        status: 400,
        error: `game.${field} must be a string`,
      };
    }
    game[field] = fieldValue;
  }

  for (const field of fields) {
    const fieldValue = game[field];
    if (fieldValue !== undefined && fieldValue.length > GAME_FIELD_LIMITS[field]) {
      return {
        ok: false,
        status: 413,
        error: `game.${field} too long`,
      };
    }
  }

  return { ok: true, game };
}

const HEADING_LINE = /^\s*#{1,6}(?:\s|$)/;

/**
 * Treats game-provided text as data: drops any line that looks like a
 * markdown heading so it cannot impersonate a prompt section.
 */
export function sanitizeGameText(text: string): string {
  return text
    .replace(/\r\n?/g, "\n")
    .split("\n")
    .filter((line) => !HEADING_LINE.test(line))
    .join("\n")
    .trim();
}

export function buildGameSection(game: GameInfo | undefined): string {
  if (!game) return "";

  const name = game.name === undefined
    ? ""
    : sanitizeGameText(game.name).replace(/\s+/g, " ");
  const actions =
    game.actions === undefined ? "" : sanitizeGameText(game.actions);
  const catalog =
    game.catalog === undefined ? "" : sanitizeGameText(game.catalog);
  const context =
    game.context === undefined ? "" : sanitizeGameText(game.context);

  const subsections: string[] = [];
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
export function assembleSystemPrompt(
  basePrompt: string,
  game: GameInfo | undefined,
  locale?: string,
): string {
  const parts = [basePrompt];
  const section = buildGameSection(game);
  if (section) parts.push(section);
  const localeLine = buildLocaleLine(locale);
  if (localeLine) parts.push(localeLine);
  return parts.join("\n\n");
}
