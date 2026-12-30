import type { Lang } from "../i18n/lang";

/**
 * Build settings. All come from the environment, because the operator's name and address must not
 * sit in a public repository. README.md lists them.
 */
const read = (name: string): string | null => {
  const value = process.env[name]?.trim();

  return value || null;
};

export const REPO_URL = "https://github.com/itslucadev/gallium";

/** Who runs the site. `null` shows up as a marked gap on the legal pages. */
export const operator = {
  /** Lines are separated by `|`. */
  address: read("LEGAL_ADDRESS")?.split("|") ?? null,
  email: read("LEGAL_EMAIL"),
  name: read("LEGAL_NAME"),
};

/**
 * Lucas's checked wording on processor contracts, transfers to the USA and log retention, one text
 * per language. The privacy page shows a gap until both exist.
 */
export const processing: Record<Lang, string | null> = {
  de: read("LEGAL_PROCESSING_DE"),
  en: read("LEGAL_PROCESSING_EN"),
};

export const hasLegalGaps = !(
  operator.address &&
  operator.email &&
  operator.name &&
  processing.de &&
  processing.en
);

export const turnstileSiteKey = read("TURNSTILE_SITE_KEY");

/** The form opens only with bot protection and complete legal pages. */
export const isWaitlistOpen = turnstileSiteKey !== null && !hasLegalGaps;
