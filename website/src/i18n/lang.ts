export const LANGS = ["en", "de"] as const;

export type Lang = (typeof LANGS)[number];

export const isLang = (value: string): value is Lang =>
  value === "en" || value === "de";

/** English lives at the root, German under `/de/`. */
export const localPath = (lang: Lang, page = ""): string => {
  const prefix = lang === "en" ? "/" : `/${lang}/`;

  return page ? `${prefix}${page}/` : prefix;
};
