import { afterAll, beforeAll, beforeEach, expect, test, vi } from "vitest";

import type { WaitlistEnv } from "../server/env";
import { signToken } from "../server/token";
import {
  confirmJoin,
  leave,
  requestJoin,
  showLeavePage,
} from "../server/waitlist";
import { FAKE, FakeServices } from "./fake-services";

const ORIGIN = "https://gallium.test";
const NOW = Date.UTC(2026, 11, 23, 12);
const DAY = 86_400_000;
const SECRET = "a-test-secret-with-more-than-32-characters";
const fake = new FakeServices();
let env: WaitlistEnv = {};
let visitor = 0;

type Body = Record<string, string | boolean>;

beforeAll(async () => {
  const url = await fake.start();

  env = {
    MAIL_FROM: "Gallium <gallium@mail.example.com>",
    RESEND_API_URL: url,
    RESEND_CONTACTS_KEY: FAKE.contactsKey,
    RESEND_SEGMENT_DE: "segment-de",
    RESEND_SEGMENT_EN: "segment-en",
    RESEND_SENDING_KEY: FAKE.sendingKey,
    TURNSTILE_SECRET_KEY: FAKE.turnstileSecret,
    TURNSTILE_VERIFY_URL: `${url}/siteverify`,
    WAITLIST_SECRET: SECRET,
  };
});

beforeEach(() => {
  const stored = new Map<string, string>();

  fake.reset();
  visitor += 1;
  // Node has no Cloudflare cache. The end-to-end tests use the real one.
  vi.stubGlobal("caches", {
    open: () => ({
      match: (key: string) => {
        const text = stored.get(key);

        return text === undefined ? undefined : new Response(text);
      },
      put: async (key: string, response: Response) => {
        stored.set(key, await response.text());
      },
    }),
  });
  vi.spyOn(console, "error").mockImplementation(() => null);
});

afterAll(() => {
  fake.stop();
});

const jsonRequest = (path: string, body: Body, origin = ORIGIN): Request =>
  new Request(`${ORIGIN}${path}`, {
    body: JSON.stringify(body),
    headers: {
      "cf-connecting-ip": `192.0.2.${visitor}`,
      "content-type": "application/json",
      origin,
    },
    method: "POST",
  });

const signUp = (body: Body = {}, now = NOW): Promise<Response> =>
  requestJoin(
    jsonRequest("/api/waitlist", {
      consent: true,
      email: "ada@example.com",
      homepage: "",
      lang: "en",
      turnstile: FAKE.turnstileToken,
      ...body,
    }),
    env,
    now
  );

const linkToken = (mail = fake.mails.at(-1)): string =>
  /#(?<token>\S+)/u.exec(mail?.text ?? "")?.groups?.["token"] ?? "";

const confirm = (token: string, now = NOW): Promise<Response> =>
  confirmJoin(jsonRequest("/api/waitlist/confirm", { token }), env, now);

const leaveWith = (token: string): Promise<Response> =>
  leave(jsonRequest("/api/waitlist/leave", { token }), env);

test("adds the contact only after the link is confirmed", async () => {
  await expect(signUp()).resolves.toHaveProperty("status", 200);
  expect(fake.contacts).toHaveLength(0);
  expect(fake.mails[0]?.to).toStrictEqual(["ada@example.com"]);

  await expect(confirm(linkToken())).resolves.toHaveProperty("status", 200);
  expect(fake.contacts).toMatchObject([
    {
      email: "ada@example.com",
      properties: { gallium_consent: "v1 en 2026-12-23T12:00:00.000Z" },
      segments: ["segment-en"],
      unsubscribed: false,
    },
  ]);
});

test("writes in German and uses the German list", async () => {
  await signUp({ lang: "de" });
  expect(fake.mails[0]?.subject).toContain("Bestätige");
  expect(fake.mails[0]?.text).toContain(`${ORIGIN}/de/confirm/#`);

  await confirm(linkToken());
  expect(fake.contacts[0]?.segments).toStrictEqual(["segment-de"]);
});

test("sends one confirmation per mailbox and day, whatever the spelling", async () => {
  const later = NOW + 3_600_000;

  await expect(signUp()).resolves.toHaveProperty("status", 200);
  await expect(signUp({}, later)).resolves.toHaveProperty("status", 200);
  await expect(signUp({ email: "Ada+x@Example.com" })).resolves.toHaveProperty(
    "status",
    200
  );
  await expect(signUp({ lang: "de" })).resolves.toHaveProperty("status", 200);
  expect(fake.mails).toHaveLength(1);

  await signUp({}, NOW + DAY);
  expect(fake.mails).toHaveLength(2);
});

test("blocks the sixth sign-up from one connection, then frees it again", async () => {
  const statuses: number[] = [];

  for (let index = 0; index < 6; index += 1) {
    // oxlint-disable-next-line no-await-in-loop -- the limit counts one after the other
    const { status } = await signUp({ email: `person${index}@example.com` });

    statuses.push(status);
  }

  expect(statuses).toStrictEqual([200, 200, 200, 200, 200, 429]);
  await expect(signUp({}, NOW + 600_000)).resolves.toHaveProperty(
    "status",
    200
  );
});

test.each([
  ["no human", { turnstile: "robot" }, 403, "challenge"],
  ["no check", { turnstile: "" }, 403, "challenge"],
  ["no consent", { consent: false }, 422, "consent"],
  ["consent as text", { consent: "true" }, 422, "consent"],
  ["a broken address", { email: "ada@example" }, 422, "email"],
  ["two addresses", { email: "a@b.co,c@d.co" }, 422, "email"],
  ["a header break", { email: "a@b.co\r\nBcc: c@d.co" }, 422, "email"],
])("refuses a sign-up with %s", async (_name, body, status, error) => {
  const response = await signUp(body);

  expect(response.status).toBe(status);
  await expect(response.json()).resolves.toStrictEqual({ error });
  expect(fake.mails).toHaveLength(0);
});

test("lets a script that fills the hidden field believe it worked", async () => {
  await expect(
    signUp({ homepage: "https://spam.example" })
  ).resolves.toHaveProperty("status", 200);
  expect(fake.mails).toHaveLength(0);
});

test("refuses requests from other sites and other formats", async () => {
  const foreign = jsonRequest("/api/waitlist", {}, "https://evil.example");

  const form = new Request(`${ORIGIN}/api/waitlist`, {
    body: new URLSearchParams({ email: "ada@example.com" }),
    method: "POST",
  });

  await expect(requestJoin(foreign, env, NOW)).resolves.toHaveProperty(
    "status",
    400
  );
  await expect(requestJoin(form, env, NOW)).resolves.toHaveProperty(
    "status",
    400
  );
});

test("stays closed while a setting is missing or the secret is short", async () => {
  await expect(
    requestJoin(jsonRequest("/api/waitlist", {}), {}, NOW)
  ).resolves.toHaveProperty("status", 503);
  await expect(
    requestJoin(
      jsonRequest("/api/waitlist", {}),
      { ...env, WAITLIST_SECRET: "short" },
      NOW
    )
  ).resolves.toHaveProperty("status", 503);
});

test("reports an empty mail quota without naming the address", async () => {
  fake.isQuotaEmpty = true;

  await expect(signUp()).resolves.toHaveProperty("status", 502);
  expect(console.error).toHaveBeenCalledWith(
    "waitlist join: Resend answered 429 daily_quota_exceeded"
  );
});

test("refuses expired, forged and mixed-up links", async () => {
  await signUp();

  const token = linkToken();
  const [body = "", signature = ""] = token.split(".");
  const forged = btoa(atob(body).replace("ada@", "eve@")).replaceAll("=", "");

  const leaving = await signToken(
    { contact: "someone", kind: "leave", lang: "en" },
    SECRET
  );

  await expect(confirm(token, NOW + 3 * DAY)).resolves.toHaveProperty(
    "status",
    410
  );
  await expect(confirm(`${forged}.${signature}`)).resolves.toHaveProperty(
    "status",
    400
  );
  await expect(confirm(leaving)).resolves.toHaveProperty("status", 400);
  await expect(confirm("")).resolves.toHaveProperty("status", 400);
  await expect(leaveWith(token)).resolves.toHaveProperty("status", 400);
  expect(fake.contacts).toHaveLength(0);
});

test("deletes the contact when it leaves, and leaving twice is fine", async () => {
  await signUp();
  await confirm(linkToken());

  const token = linkToken();

  await expect(leaveWith(token)).resolves.toHaveProperty("status", 200);
  expect(fake.contacts).toHaveLength(0);
  await expect(leaveWith(token)).resolves.toHaveProperty("status", 200);
});

test("supports one-click unsubscribe from the mail app", async () => {
  await signUp();
  await confirm(linkToken());

  const header = fake.mails.at(-1)?.headers?.["List-Unsubscribe"] ?? "";
  const url = header.slice(1, -1);

  expect(url).not.toContain("ada");

  const page = await showLeavePage(new Request(url), env);

  expect(page.headers.get("location")).toContain(`${ORIGIN}/leave/#`);
  expect(fake.contacts).toHaveLength(1);

  const response = await leave(
    new Request(url, {
      body: new URLSearchParams({ "List-Unsubscribe": "One-Click" }),
      method: "POST",
    }),
    env
  );

  expect(response.status).toBe(200);
  expect(fake.contacts).toHaveLength(0);
});

test("leaves other lists in the same Resend account alone", async () => {
  fake.contacts.push({
    email: "ada@example.com",
    id: "existing",
    properties: {},
    segments: ["other-list"],
    unsubscribed: true,
  });
  await signUp();
  await confirm(linkToken());
  expect(fake.contacts).toMatchObject([
    { segments: ["other-list", "segment-en"], unsubscribed: true },
  ]);

  await leaveWith(linkToken());
  expect(fake.contacts).toMatchObject([
    { id: "existing", segments: ["other-list"] },
  ]);
});

test("moves a returning contact to the new language and subscribes it again", async () => {
  fake.contacts.push({
    email: "ada@example.com",
    id: "existing",
    properties: {},
    segments: ["segment-en"],
    unsubscribed: true,
  });
  await signUp({ lang: "de" });
  await confirm(linkToken());

  expect(fake.contacts).toMatchObject([
    { id: "existing", segments: ["segment-de"], unsubscribed: false },
  ]);
});
