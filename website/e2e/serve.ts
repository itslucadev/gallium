/** Builds the site with test settings and serves it in Cloudflare's local runtime, with fakes. */
import { spawn, spawnSync } from "node:child_process";
import { mkdtempSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";

import { FAKE, FakeServices } from "../test/fake-services.ts";
import { FAKE_PORT, SITE_PORT } from "./ports.ts";

const OUT = "dist-test";
const fakeUrl = await new FakeServices().start(FAKE_PORT);

const build = spawnSync("npx", ["astro", "build", "--outDir", OUT], {
  env: {
    ...process.env,
    LEGAL_ADDRESS: "Example Street 1|12345 Example",
    LEGAL_EMAIL: "operator@example.com",
    LEGAL_NAME: "Test Operator",
    LEGAL_PROCESSING_DE: "Testtext.",
    LEGAL_PROCESSING_EN: "Test wording.",
    SHOW_COMPARISON: process.env["SHOW_COMPARISON"] ?? "true",
    SITE_URL: "https://gallium.example",
    TURNSTILE_SITE_KEY: "test-site-key",
  },
  stdio: "inherit",
});

if (build.status !== 0) {
  process.exit(1);
}

const settings = {
  MAIL_FROM: "Gallium <gallium@mail.example.com>",
  RESEND_API_URL: fakeUrl,
  RESEND_CONTACTS_KEY: FAKE.contactsKey,
  RESEND_SEGMENT_DE: "segment-de",
  RESEND_SEGMENT_EN: "segment-en",
  RESEND_SENDING_KEY: FAKE.sendingKey,
  TURNSTILE_SECRET_KEY: FAKE.turnstileSecret,
  TURNSTILE_VERIFY_URL: `${fakeUrl}/siteverify`,
  WAITLIST_SECRET: "an-end-to-end-secret-with-32-characters",
};

const wrangler = spawn(
  "npx",
  [
    "wrangler",
    "pages",
    "dev",
    OUT,
    "--ip=127.0.0.1",
    `--port=${SITE_PORT}`,
    `--persist-to=${mkdtempSync(path.join(tmpdir(), "gallium-e2e-"))}`,
    ...Object.entries(settings).flatMap(([name, value]) => [
      "--binding",
      `${name}=${value}`,
    ]),
  ],
  {
    env: { ...process.env, WRANGLER_SEND_METRICS: "false" },
    stdio: "inherit",
  }
);

wrangler.on("exit", (code) => process.exit(code ?? 1));

process.on("SIGTERM", () => wrangler.kill());
