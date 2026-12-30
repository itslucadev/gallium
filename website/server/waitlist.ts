import { isLang } from "../src/i18n/lang";
import type { Lang } from "../src/i18n/lang";
import type { ApiError, ApiResult } from "../src/scripts/api";
import { readConfig } from "./env";
import type { WaitlistConfig, WaitlistEnv } from "./env";
import { confirmMail, pageLink, welcomeMail } from "./mail";
import { isOverLimit } from "./rate-limit";
import { joinList, leaveList, ResendError, sendMail } from "./resend";
import { fingerprint, signToken, verifyToken } from "./token";

const DAY_MS = 86_400_000;
const LINK_DAYS = 3;
const MAX_BODY_LENGTH = 8192;
const MAX_EMAIL_LENGTH = 254;

const EMAIL =
  /^[^\s@<>"(),:;[\]\\]+@[^\s@<>"(),:;[\]\\.]+(?:\.[^\s@<>"(),:;[\]\\.]+)+$/u;

const PLUS_TAG = /\+.*$/u;

/** Raise this when the wording next to the consent box changes. */
const CONSENT_VERSION = "v1";

const reply = (body: ApiResult, status = 200): Response =>
  Response.json(body, { headers: { "cache-control": "no-store" }, status });

const fail = (error: ApiError, status: number): Response =>
  reply({ error }, status);

/** Logs the reason without the address. */
const failUnavailable = (step: string, error: Error): Response => {
  const reason =
    error instanceof ResendError ? error.message : `${error.name} in request`;

  console.error(`waitlist ${step}: ${reason}`);

  return fail("unavailable", 502);
};

const asError = (cause: unknown): Error =>
  cause instanceof Error ? cause : new Error("Unknown failure", { cause });

interface FormInput {
  consent: boolean;
  email: string;
  /** Hidden from people. Whoever fills it in is a script. */
  homepage: string;
  lang: Lang;
  token: string;
  turnstile: string;
}

const EMPTY_INPUT: FormInput = {
  consent: false,
  email: "",
  homepage: "",
  lang: "en",
  token: "",
  turnstile: "",
};

/** Accepts JSON from our own pages only; other sites cannot send that type without CORS. */
const readInput = async (request: Request): Promise<FormInput | null> => {
  const origin = request.headers.get("origin");

  const isJson = request.headers
    .get("content-type")
    ?.startsWith("application/json");

  if (!isJson || (origin && origin !== new URL(request.url).origin)) {
    return null;
  }

  const text = await request.text();

  if (text.length > MAX_BODY_LENGTH) {
    return null;
  }

  try {
    const raw = new Map<string, string | boolean>(
      Object.entries(JSON.parse(text))
    );

    const read = (name: string): string => String(raw.get(name) ?? "").trim();
    const lang = read("lang");

    return {
      ...EMPTY_INPUT,
      consent: raw.get("consent") === true,
      email: read("email"),
      homepage: read("homepage"),
      lang: isLang(lang) ? lang : "en",
      token: read("token"),
      turnstile: read("turnstile"),
    };
  } catch {
    return null;
  }
};

const isHuman = async (
  config: WaitlistConfig,
  response: string
): Promise<boolean> => {
  if (!response) {
    return false;
  }

  const answer = await fetch(config.turnstileUrl, {
    body: JSON.stringify({ response, secret: config.turnstileSecret }),
    headers: { "content-type": "application/json" },
    method: "POST",
  });

  const { success } = await answer.json<{ success: boolean }>();

  return success === true;
};

/** `Ann+news@Example.com` and `ann@example.com` share one mailbox and so one mail per day. */
const mailbox = (email: string): string => {
  const at = email.lastIndexOf("@");
  const name = email.slice(0, at).replace(PLUS_TAG, "");

  return `${name}@${email.slice(at + 1)}`.toLowerCase();
};

/**
 * Sends the confirmation mail and stores nothing. The link and the idempotency key depend only on
 * address and day, so Resend itself drops every repeat within the day.
 */
export const requestJoin = async (
  request: Request,
  env: WaitlistEnv,
  now: number
): Promise<Response> => {
  const config = readConfig(env);

  if (!config) {
    return fail("closed", 503);
  }

  const input = await readInput(request);

  if (!input) {
    return fail("invalid", 400);
  }

  if (input.homepage) {
    return reply({ ok: true });
  }

  if (input.email.length > MAX_EMAIL_LENGTH || !EMAIL.test(input.email)) {
    return fail("email", 422);
  }

  if (!input.consent) {
    return fail("consent", 422);
  }

  try {
    if (await isOverLimit(request, config.secret, now)) {
      return fail("limit", 429);
    }

    if (!(await isHuman(config, input.turnstile))) {
      return fail("challenge", 403);
    }

    const { origin } = new URL(request.url);
    const day = Math.floor(now / DAY_MS);

    const token = await signToken(
      {
        email: input.email,
        expires: (day + LINK_DAYS) * DAY_MS,
        kind: "confirm",
        lang: input.lang,
      },
      config.secret
    );

    const who = await fingerprint(mailbox(input.email), config.secret);

    await sendMail(
      config,
      confirmMail(input.email, input.lang, origin, token),
      `gallium-confirm/${who}/${day}`
    );
  } catch (error) {
    return failUnavailable("join", asError(error));
  }

  // The same answer for new, repeated and already listed addresses reveals nothing about the list.
  return reply({ ok: true });
};

/** Adds the address after the click in the mail. */
export const confirmJoin = async (
  request: Request,
  env: WaitlistEnv,
  now: number
): Promise<Response> => {
  const config = readConfig(env);

  if (!config) {
    return fail("closed", 503);
  }

  const input = await readInput(request);
  const token = input && (await verifyToken(input.token, config.secret));

  if (token?.kind !== "confirm") {
    return fail("link", 400);
  }

  if (token.expires <= now) {
    return fail("expired", 410);
  }

  const { email, lang } = token;
  const { origin } = new URL(request.url);
  let contact = "";

  try {
    contact = await joinList(config, {
      consent: `${CONSENT_VERSION} ${lang} ${new Date(now).toISOString()}`,
      email,
      lang,
    });
  } catch (error) {
    return failUnavailable("confirm", asError(error));
  }

  const leave = await signToken(
    { contact, kind: "leave", lang },
    config.secret
  );

  try {
    await sendMail(
      config,
      welcomeMail(email, lang, origin, leave),
      `gallium-welcome/${contact}/${Math.floor(now / DAY_MS)}`
    );
  } catch (error) {
    // The address is on the list and the page shows the leave link, so this is no failure.
    failUnavailable("welcome mail", asError(error));
  }

  return reply({ leave: pageLink(origin, lang, "leave", leave), ok: true });
};

/** The button on our page sends JSON; mail apps send a one-click form post (RFC 8058). */
export const leave = async (
  request: Request,
  env: WaitlistEnv
): Promise<Response> => {
  const config = readConfig(env);

  if (!config) {
    return fail("closed", 503);
  }

  const oneClick = new URL(request.url).searchParams.get("t");
  const input = oneClick === null ? await readInput(request) : null;
  const text = oneClick ?? input?.token ?? "";
  const token = await verifyToken(text, config.secret);

  if (token?.kind !== "leave") {
    return fail("link", 400);
  }

  try {
    await leaveList(config, token.contact);
  } catch (error) {
    return failUnavailable("leave", asError(error));
  }

  return reply({ ok: true });
};

/** Opening the header link by hand shows the page. Nothing changes without a click there. */
export const showLeavePage = async (
  request: Request,
  env: WaitlistEnv
): Promise<Response> => {
  const { origin, searchParams } = new URL(request.url);
  const text = searchParams.get("t") ?? "";
  const config = readConfig(env);
  const token = config && (await verifyToken(text, config.secret));

  const location = token
    ? pageLink(origin, token.lang, "leave", text)
    : `${origin}/leave/`;

  return new Response(null, { headers: { location }, status: 302 });
};
