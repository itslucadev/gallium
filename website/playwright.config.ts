import { defineConfig, devices } from "@playwright/test";

import { SITE_PORT } from "./e2e/ports.ts";

const baseURL = `http://127.0.0.1:${SITE_PORT}`;

export default defineConfig({
  forbidOnly: Boolean(process.env["CI"]),
  fullyParallel: true,
  outputDir: "test-results",
  projects: [
    {
      name: "desktop",
      use: { ...devices["Desktop Chrome"], channel: "chromium" },
    },
    {
      name: "phone",
      // The sign-up flow counts requests per connection, so it runs once.
      testIgnore: "waitlist.spec.ts",
      use: { ...devices["Pixel 7"], channel: "chromium" },
    },
  ],
  reporter: process.env["CI"]
    ? [["github"], ["html", { open: "never" }]]
    : "list",
  testDir: "e2e",
  // Without a GPU the drawn orb slows the start page down a lot.
  timeout: process.env["CI"] ? 60_000 : 30_000,
  use: { baseURL, trace: "retain-on-failure" },
  webServer: {
    command: "node e2e/serve.ts",
    gracefulShutdown: { signal: "SIGTERM", timeout: 5000 },
    reuseExistingServer: false,
    timeout: 60_000,
    url: baseURL,
  },
  // The CI machine has few cores, and drawing without a GPU needs them all.
  workers: process.env["CI"] ? 1 : 4,
});
