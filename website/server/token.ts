import type { Lang } from "../src/i18n/lang";

/** Asks to join. Expires, and carries the address because nothing is stored before the click. */
interface ConfirmToken {
  email: string;
  expires: number;
  kind: "confirm";
  lang: Lang;
}

/** Leaves the list. Never expires, and carries the contact id instead of the address. */
interface LeaveToken {
  contact: string;
  kind: "leave";
  lang: Lang;
}

export type Token = ConfirmToken | LeaveToken;

const encoder = new TextEncoder();
const decoder = new TextDecoder("utf-8", { fatal: true });

const toBase64Url = (bytes: Uint8Array): string =>
  btoa(String.fromCodePoint(...bytes))
    .replaceAll("+", "-")
    .replaceAll("/", "_")
    .replaceAll("=", "");

const fromBase64Url = (text: string): Uint8Array<ArrayBuffer> =>
  Uint8Array.from(
    atob(text.replaceAll("-", "+").replaceAll("_", "/")),
    (char) => char.codePointAt(0) ?? 0
  );

const importKey = (secret: string): Promise<CryptoKey> =>
  crypto.subtle.importKey(
    "raw",
    encoder.encode(secret),
    { hash: "SHA-256", name: "HMAC" },
    false,
    ["sign", "verify"]
  );

/** Keyed hash: names something (an address, an IP) without revealing it. */
export const fingerprint = async (
  value: string,
  secret: string
): Promise<string> => {
  const key = await importKey(secret);

  const signature = await crypto.subtle.sign(
    "HMAC",
    key,
    encoder.encode(`fingerprint:${value}`)
  );

  return toBase64Url(new Uint8Array(signature));
};

/** The same token always gives the same string, so a repeated mail has an identical body. */
export const signToken = async (
  token: Token,
  secret: string
): Promise<string> => {
  const body = toBase64Url(encoder.encode(JSON.stringify(token)));
  const key = await importKey(secret);

  const signature = await crypto.subtle.sign(
    "HMAC",
    key,
    encoder.encode(`token:${body}`)
  );

  return `${body}.${toBase64Url(new Uint8Array(signature))}`;
};

/** Returns the token only when this server signed it. The caller checks `kind` and `expires`. */
export const verifyToken = async (
  text: string,
  secret: string
): Promise<Token | null> => {
  const [body, signature, ...rest] = text.split(".");

  if (!(body && signature) || rest.length > 0) {
    return null;
  }

  try {
    const key = await importKey(secret);

    const isValid = await crypto.subtle.verify(
      "HMAC",
      key,
      fromBase64Url(signature),
      encoder.encode(`token:${body}`)
    );

    if (!isValid) {
      return null;
    }

    // SAFETY: the signature proves that signToken wrote this JSON from a Token.
    return JSON.parse(decoder.decode(fromBase64Url(body))) as Token;
  } catch {
    return null;
  }
};
