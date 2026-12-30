import { defineConfig } from "oxlint";
import antiSlop from "ultracite/oxlint/anti-slop";
import astro from "ultracite/oxlint/astro";
import core from "ultracite/oxlint/core";

export default defineConfig({
  env: { ...core.env, browser: true, node: true },
  extends: [core, antiSlop, astro],
  ignorePatterns: [...(core.ignorePatterns ?? []), "dist*/**", ".wrangler/**"],
  jsPlugins: [...(antiSlop.jsPlugins ?? [])],
  overrides: [
    // Astro components are named like the tags they create.
    { files: ["**/*.astro"], rules: { "unicorn/filename-case": "off" } },
  ],
});
