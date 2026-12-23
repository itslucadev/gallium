import { defineConfig, devices } from "@playwright/test";

import { SITE_PORT } from "./e2e/ports.ts";

const baseURL = `http://127.0.0.1:${SITE_PORT}`;

/** Lets headless Chromium draw the shader: on the GPU of a Mac, on the CPU in CI. */
const launchOptions = {
  args: [
    "--ignore-gpu-blocklist",
    process.platform === "darwin"
      ? "--use-angle=metal"
      : "--enable-unsafe-swiftshader",
  ],
};

export default defineConfig({
  forbidOnly: Boolean(process.env["CI"]),
  fullyParallel: true,
  outputDir: "test-results",
  projects: [
    {
      name: "desktop",
      use: { ...devices["Desktop Chrome"], channel: "chromium", launchOptions },
    },
    {
      name: "phone",
      // The sign-up flow counts requests per connection, so it runs once.
      testIgnore: "waitlist.spec.ts",
      use: { ...devices["Pixel 7"], channel: "chromium", launchOptions },
    },
  ],
  reporter: process.env["CI"]
    ? [["github"], ["html", { open: "never" }]]
    : "list",
  testDir: "e2e",
  use: { baseURL, trace: "retain-on-failure" },
  webServer: {
    command: "node e2e/serve.ts",
    gracefulShutdown: { signal: "SIGTERM", timeout: 5000 },
    reuseExistingServer: false,
    timeout: 60_000,
    url: baseURL,
  },
  // The CI machine has fewer cores.
  workers: process.env["CI"] ? 2 : 4,
});
