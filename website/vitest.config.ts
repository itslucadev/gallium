import { defineConfig } from "vitest/config";

export default defineConfig({
  test: {
    // Two test files build the site, and Astro builds share a working folder.
    fileParallelism: false,
    include: ["test/**/*.test.ts"],
  },
});
