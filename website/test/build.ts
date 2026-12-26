import { spawnSync } from "node:child_process";
import { mkdtempSync } from "node:fs";
import { readFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import path from "node:path";

const SETTINGS = /^(?:LEGAL_|SHOW_COMPARISON$|SITE_URL$|TURNSTILE_SITE_KEY$)/u;

/** Builds the site without any setting and returns a reader for its pages. */
export const buildWithoutSettings = (): ((page: string) => Promise<string>) => {
  const out = mkdtempSync(path.join(tmpdir(), "gallium-build-"));

  const env = Object.fromEntries(
    Object.entries(process.env).filter(([name]) => !SETTINGS.test(name))
  );

  const { status, stderr } = spawnSync(
    "npx",
    ["astro", "build", "--outDir", out],
    { encoding: "utf-8", env }
  );

  if (status !== 0) {
    throw new Error(`The build failed: ${stderr}`);
  }

  return (page) => readFile(path.join(out, page, "index.html"), "utf-8");
};
