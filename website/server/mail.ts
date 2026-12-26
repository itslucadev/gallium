import { localPath } from "../src/i18n/lang";
import type { Lang } from "../src/i18n/lang";
import type { Mail } from "./resend";

interface MailText {
  action: string;
  after: string[];
  before: string[];
  privacy: string;
  subject: string;
}

const CONFIRM: Record<Lang, MailText> = {
  de: {
    action: "Anmeldung bestätigen",
    after: [
      "Der Link gilt höchstens drei Tage. Erst nach deiner Bestätigung kommt deine Adresse auf die Liste.",
      "Du hast das nicht angefordert? Dann lösche diese E-Mail einfach. Es passiert nichts weiter.",
    ],
    before: [
      "jemand, hoffentlich du, hat diese Adresse auf der Warteliste für Gallium eingetragen, den Sprachagenten für macOS, der gerade entsteht.",
    ],
    privacy: "Datenschutz",
    subject: "Bestätige deinen Platz auf der Gallium-Warteliste",
  },
  en: {
    action: "Confirm your place",
    after: [
      "The link works for up to three days. Your address joins the list only after you confirm.",
      "You did not ask for this? Then delete this email. Nothing else will happen.",
    ],
    before: [
      "Someone, hopefully you, put this address on the waitlist for Gallium, the voice agent for macOS that is in the making.",
    ],
    privacy: "Privacy",
    subject: "Confirm your place on the Gallium waitlist",
  },
};

const WELCOME: Record<Lang, MailText> = {
  de: {
    action: "Warteliste verlassen",
    after: [
      "Der Link bleibt gültig. Heb diese E-Mail auf, falls du ihn brauchst.",
    ],
    before: [
      "du stehst auf der Liste. Wir schreiben dir, sobald man Gallium ausprobieren kann, und ab und zu, wie es vorangeht.",
      "Du hast es dir anders überlegt? Hier trägst du dich aus:",
    ],
    privacy: "Datenschutz",
    subject: "Du stehst auf der Gallium-Warteliste",
  },
  en: {
    action: "Leave the waitlist",
    after: [
      "The link keeps working. Hold on to this email in case you need it.",
    ],
    before: [
      "You are on the list. We will write when Gallium can be tried, and now and then about how it is coming along.",
      "Changed your mind? This takes you off:",
    ],
    privacy: "Privacy",
    subject: "You are on the Gallium waitlist",
  },
};

const GREETING: Record<Lang, string> = { de: "Hallo,", en: "Hello," };

const paragraph = (text: string): string =>
  `<p style="margin:0 0 16px">${text}</p>`;

/** Every value is our own copy or a URL we built, so nothing here needs escaping. */
const render = (
  copy: MailText,
  lang: Lang,
  origin: string,
  link: string
): Omit<Mail, "to"> => {
  const privacyUrl = `${origin}${localPath(lang, "privacy")}`;
  const greeting = GREETING[lang];

  return {
    html: `<!doctype html><html lang="${lang}"><head><meta charset="utf-8"><meta name="color-scheme" content="light dark"><title>${copy.subject}</title></head><body style="margin:0;padding:32px 20px;font:16px/1.5 -apple-system,system-ui,sans-serif"><div style="max-width:480px;margin:0 auto">${[greeting, ...copy.before].map(paragraph).join("")}<p style="margin:0 0 24px"><a href="${link}" style="display:inline-block;padding:12px 20px;border-radius:10px;background:#14181b;color:#ffffff;text-decoration:none;font-weight:600">${copy.action}</a></p>${copy.after.map(paragraph).join("")}<p style="margin:32px 0 0;font-size:14px"><a href="${origin}${localPath(lang)}">Gallium</a> &middot; <a href="${privacyUrl}">${copy.privacy}</a></p></div></body></html>`,
    subject: copy.subject,
    text: [
      greeting,
      ...copy.before,
      `${copy.action}:\n${link}`,
      ...copy.after,
      `${copy.privacy}: ${privacyUrl}`,
    ].join("\n\n"),
  };
};

/** The token sits behind `#`, so it never reaches a server log. */
export const pageLink = (
  origin: string,
  lang: Lang,
  page: "confirm" | "leave",
  token: string
): string => `${origin}${localPath(lang, page)}#${token}`;

export const confirmMail = (
  to: string,
  lang: Lang,
  origin: string,
  token: string
): Mail => ({
  ...render(
    CONFIRM[lang],
    lang,
    origin,
    pageLink(origin, lang, "confirm", token)
  ),
  to,
});

export const welcomeMail = (
  to: string,
  lang: Lang,
  origin: string,
  token: string
): Mail => ({
  ...render(
    WELCOME[lang],
    lang,
    origin,
    pageLink(origin, lang, "leave", token)
  ),
  headers: {
    "List-Unsubscribe": `<${origin}/api/waitlist/leave?t=${token}>`,
    "List-Unsubscribe-Post": "List-Unsubscribe=One-Click",
  },
  to,
});
