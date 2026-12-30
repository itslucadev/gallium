import { defineConfig } from "astro/config";

const site = process.env["SITE_URL"];

export default defineConfig({
  build: {
    // The Content-Security-Policy in public/_headers allows no inline code.
    inlineStylesheets: "never",
  },
  devToolbar: { enabled: false },
  output: "static",
  ...(site ? { site } : null),
  trailingSlash: "always",
  vite: { build: { assetsInlineLimit: 0 } },
});
