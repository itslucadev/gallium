import { de } from "./de.ts";
import { en } from "./en.ts";
import type { Copy } from "./en.ts";
import type { Lang } from "./lang.ts";

export const copy: Record<Lang, Copy> = { de, en };

/** One page per language: English at the root, German under `/de/`. */
export const langPaths = (): {
  params: { lang: string | undefined };
  props: { lang: Lang };
}[] => [
  { params: { lang: undefined }, props: { lang: "en" } },
  { params: { lang: "de" }, props: { lang: "de" } },
];
