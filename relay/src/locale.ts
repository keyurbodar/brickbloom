export const MAX_LOCALE_CHARS = 16;

// BCP-47-ish tag: a lowercase primary language plus optional alphanumeric subtags.
export const LOCALE_PATTERN = /^[a-z]{2,3}(-[A-Za-z0-9]{2,8})*$/;

const LANGUAGE_NAMES: Record<string, string> = {
  en: "English",
  es: "Spanish",
  "pt-br": "Brazilian Portuguese",
  fr: "French",
  de: "German",
  it: "Italian",
  ja: "Japanese",
  ko: "Korean",
  "zh-cn": "Simplified Chinese",
  "zh-tw": "Traditional Chinese",
  ru: "Russian",
  tr: "Turkish",
  id: "Indonesian",
  th: "Thai",
  vi: "Vietnamese",
  pl: "Polish",
  ar: "Arabic",
};

export type LocaleValidationResult =
  | { ok: true; locale: string | undefined }
  | { ok: false; status: 400; error: string };

/**
 * Validates the optional `locale` field from a POST /v1/answers body.
 * Accepts a short BCP-47-ish tag; wrong types or malformed tags return 400.
 */
export function validateLocale(value: unknown): LocaleValidationResult {
  if (value === undefined) return { ok: true, locale: undefined };
  if (typeof value !== "string") {
    return { ok: false, status: 400, error: "locale must be a string" };
  }
  if (value.length > MAX_LOCALE_CHARS || !LOCALE_PATTERN.test(value)) {
    return { ok: false, status: 400, error: "locale must be a valid locale tag" };
  }
  return { ok: true, locale: value };
}

export function isEnglishLocale(locale: string): boolean {
  const key = locale.toLowerCase();
  return key === "en" || key.startsWith("en-");
}

export function languageNameForLocale(locale: string): string {
  return LANGUAGE_NAMES[locale.toLowerCase()] ?? locale;
}

/**
 * Returns the extra system-prompt line for a non-English locale, or undefined
 * when the locale is absent or English.
 */
export function buildLocaleLine(locale: string | undefined): string | undefined {
  if (!locale || isEnglishLocale(locale)) return undefined;
  const language = languageNameForLocale(locale);
  return `Write all player-facing text in ${language} (${locale}). Keep ids, action names, component names and code in English.`;
}
