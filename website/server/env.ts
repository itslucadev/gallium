export interface WaitlistEnv {
  /** Resend key with Sending access, restricted to the sending domain. */
  RESEND_SENDING_KEY?: string;
  /** Resend key with Full access: the only permission that can write contacts. */
  RESEND_CONTACTS_KEY?: string;
  RESEND_SEGMENT_EN?: string;
  RESEND_SEGMENT_DE?: string;
  /** Sender, for example `Gallium <gallium@mail.example.com>`. */
  MAIL_FROM?: string;
  /** Random string of at least 32 characters that signs every link. */
  WAITLIST_SECRET?: string;
  TURNSTILE_SECRET_KEY?: string;
  /** Only set by the local tests, to reach the fake services. */
  RESEND_API_URL?: string;
  TURNSTILE_VERIFY_URL?: string;
}

export interface WaitlistConfig {
  contactsKey: string;
  from: string;
  resendUrl: string;
  secret: string;
  segments: { de: string; en: string };
  sendingKey: string;
  turnstileSecret: string;
  turnstileUrl: string;
}

const MIN_SECRET_LENGTH = 32;

/** Returns `null` while any setting is missing: the waitlist then stays closed. */
export const readConfig = (env: WaitlistEnv): WaitlistConfig | null => {
  const {
    MAIL_FROM: from,
    RESEND_CONTACTS_KEY: contactsKey,
    RESEND_SEGMENT_DE: de,
    RESEND_SEGMENT_EN: en,
    RESEND_SENDING_KEY: sendingKey,
    TURNSTILE_SECRET_KEY: turnstileSecret,
    WAITLIST_SECRET: secret,
  } = env;

  if (!(from && contactsKey && de && en && sendingKey && turnstileSecret)) {
    return null;
  }

  if (!secret || secret.length < MIN_SECRET_LENGTH) {
    return null;
  }

  return {
    contactsKey,
    from,
    resendUrl: env.RESEND_API_URL ?? "https://api.resend.com",
    secret,
    segments: { de, en },
    sendingKey,
    turnstileSecret,
    turnstileUrl:
      env.TURNSTILE_VERIFY_URL ??
      "https://challenges.cloudflare.com/turnstile/v0/siteverify",
  };
};
