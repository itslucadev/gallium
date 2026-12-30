import type { Lang } from "./lang";

/** Day all sources were read. Read them again before changing it. See sources.md. */
export const SOURCES_READ_ON = "2026-12-23";

export const PRODUCTS = {
  claude: "Claude computer use",
  gallium: "Gallium",
  skydive: "ChatGPT Skydive",
  voiceControl: "Apple Voice Control",
} as const;

export type Product = keyof typeof PRODUCTS;

/** Every id is a heading in sources.md. */
export const SOURCES = {
  "apple-accessibility": {
    title: "Apple: Accessibility on your Mac",
    url: "https://support.apple.com/guide/mac-pro/accessibility-apd4c143b3c5/mac",
  },
  "apple-voice-control": {
    title: "Apple: Voice Control commands",
    url: "https://support.apple.com/guide/mac-help/use-voice-control-commands-mh40719/mac",
  },
  "claude-computer-use": {
    title: "Anthropic: Computer use in Cowork",
    url: "https://support.claude.com/en/articles/14128542-let-claude-use-your-computer-in-cowork",
  },
  "gallium-plan": {
    title: "Gallium: Founding decisions",
    url: "https://github.com/itslucadev/gallium/blob/main/docs/DECISIONS.md",
  },
  "skydive-help": {
    title: "OpenAI: Using Skydive",
    url: "https://help.openai.com/en/articles/20001745-using-skydive-on-mac-and-windows",
  },
  "skydive-launch": {
    title: "OpenAI: Meet Skydive",
    url: "https://openai.com/index/meet-skydive/",
  },
} as const;

export type SourceId = keyof typeof SOURCES;

interface Fact {
  product: Product;
  sources: SourceId[];
  text: Record<Lang, string>;
}

interface Topic {
  facts: Fact[];
  id: string;
  title: Record<Lang, string>;
}

/** A product without a public source for a topic is left out of it. */
export const TOPICS: Topic[] = [
  {
    facts: [
      {
        product: "gallium",
        sources: ["gallium-plan"],
        text: {
          de: "macOS 26 oder neuer, nur auf Macs mit Apple-Chip.",
          en: "macOS 26 or later, only on Macs with Apple silicon.",
        },
      },
      {
        product: "skydive",
        sources: ["skydive-help"],
        text: {
          de: "In der ChatGPT-App für Mac und Windows. Auf dem Mac ab macOS 26.",
          en: "In the ChatGPT app for Mac and Windows. On a Mac it needs macOS 26 or later.",
        },
      },
      {
        product: "claude",
        sources: ["claude-computer-use"],
        text: {
          de: "In Claude Desktop für macOS und Windows, auf dem Mac auch in Claude Code im Terminal.",
          en: "In Claude Desktop for macOS and Windows, and on a Mac also in Claude Code in the terminal.",
        },
      },
      {
        product: "voiceControl",
        sources: ["apple-accessibility"],
        text: {
          de: "Auf dem Mac in den Systemeinstellungen unter Bedienungshilfen.",
          en: "On the Mac, in System Settings under Accessibility.",
        },
      },
    ],
    id: "where",
    title: { de: "Wo es läuft", en: "Where it runs" },
  },
  {
    facts: [
      {
        product: "gallium",
        sources: ["gallium-plan"],
        text: {
          de: "Die Anmeldung bei einem Agenten, den du schon nutzt, oder ein API-Schlüssel. Kein Abo bei uns, in jedem Land.",
          en: "The sign-in of an agent you already use, or an API key. No subscription to us, in every country.",
        },
      },
      {
        product: "skydive",
        sources: ["skydive-help"],
        text: {
          de: "Einen Pro-Tarif außerhalb von EWR, Großbritannien und Schweiz oder einen Premium-Platz in ChatGPT Business. Eine begrenzte Probezeit für weitere Tarife endet am 2. Januar 2027.",
          en: "A Pro plan outside the EEA, the UK and Switzerland, or a Premium seat in ChatGPT Business. A limited trial for further plans ends on January 2, 2027.",
        },
      },
      {
        product: "claude",
        sources: ["claude-computer-use"],
        text: {
          de: "Einen Pro-, Max- oder Ultra-Tarif. In Team und Enterprise als Beta, sobald ein Owner es einschaltet.",
          en: "A Pro, Max or Ultra plan. On Team and Enterprise it is in beta, once an owner turns it on.",
        },
      },
    ],
    id: "access",
    title: { de: "Was du dafür brauchst", en: "What you need" },
  },
  {
    facts: [
      {
        product: "gallium",
        sources: ["gallium-plan"],
        text: {
          de: "Du sprichst ohne Aktivierungswort oder tippst. Antworten kommen gesprochen oder als Text.",
          en: "You speak without a wake word, or type. Answers come as speech or as text.",
        },
      },
      {
        product: "skydive",
        sources: ["skydive-help"],
        text: {
          de: "Du sprichst oder tippst und kannst neue Anweisungen geben, während es arbeitet.",
          en: "You speak or type, and can give new instructions while it works.",
        },
      },
      {
        product: "voiceControl",
        sources: ["apple-voice-control"],
        text: {
          de: "Du sprichst Befehle wie „Open Mail“ oder „Click Done“. Namen, Nummern oder ein Raster helfen beim Zielen.",
          en: "You speak commands such as “Open Mail” or “Click Done”. Names, numbers or a grid help you aim.",
        },
      },
    ],
    id: "input",
    title: { de: "Wie du es steuerst", en: "How you direct it" },
  },
  {
    facts: [
      {
        product: "gallium",
        sources: ["gallium-plan"],
        text: {
          de: "Senden, Kaufen, Bezahlen und Löschen brauchen eine Bestätigung. Keine Antwort zählt als Nein.",
          en: "Sending, buying, paying and deleting need a confirmation. No answer counts as no.",
        },
      },
      {
        product: "skydive",
        sources: ["skydive-launch"],
        text: {
          de: "Bittet dich vor bestimmten Aktionen um einen Blick darauf und wartet ein paar Sekunden, etwa vor dem Senden einer Nachricht oder dem endgültigen Löschen von Dateien.",
          en: "Asks for your review and pauses for a few seconds before certain actions, like sending a message or permanently deleting files.",
        },
      },
      {
        product: "claude",
        sources: ["claude-computer-use"],
        text: {
          de: "Fragt, bevor es eine App benutzt. Ist außerdem darauf trainiert, bei Aktionen nachzufragen, die dein Auftrag nicht klar abdeckt, etwa beim Senden einer Nachricht.",
          en: "Asks before it uses an app. It is also trained to check with you about actions your request does not clearly cover, such as sending a message.",
        },
      },
    ],
    id: "safety",
    title: { de: "Bevor etwas Heikles passiert", en: "Before something risky" },
  },
  {
    facts: [
      {
        product: "gallium",
        sources: ["gallium-plan"],
        text: {
          de: "Die Sprache wird auf dem Mac erkannt. Was auf dem Bildschirm ist, geht an das Modell, das du wählst.",
          en: "Speech is recognized on the Mac. What is on the screen goes to the model you choose.",
        },
      },
      {
        product: "skydive",
        sources: ["skydive-help", "skydive-launch"],
        text: {
          de: "Laut OpenAI werden Video und Ton nicht gespeichert und Daten der App nicht zum Training genutzt. Schlägt eine Sicherheitsprüfung an, können Mitschrift, Beschreibung des Bildschirms und Aktionen aufbewahrt werden.",
          en: "OpenAI says it keeps no video or audio and does not train on data from the app. If a safety check flags a concern, it may keep a transcript, a text summary of the screen and a record of actions.",
        },
      },
      {
        product: "claude",
        sources: ["claude-computer-use"],
        text: {
          de: "Bildschirmfotos werden mit dem Chat, der Aufgabe oder der Sitzung gespeichert.",
          en: "Screenshots are saved with the chat, task or session.",
        },
      },
      {
        product: "voiceControl",
        sources: ["apple-accessibility"],
        text: {
          de: "Laut Apple wird der Ton vollständig auf dem Mac verarbeitet.",
          en: "Apple says all audio processing happens on your Mac.",
        },
      },
    ],
    id: "data",
    title: {
      de: "Was mit Bild und Ton passiert",
      en: "What happens to screen and sound",
    },
  },
];

export const comparisonCopy = {
  de: {
    intro:
      "Gallium ist noch nicht fertig, die anderen kannst du heute benutzen. Bei Gallium steht deshalb nur, was geplant ist. Über die anderen steht hier nur, was ihre Hersteller öffentlich schreiben. Wo wir keine Quelle gefunden haben, fehlt der Eintrag.",
    names:
      "Produktnamen gehören ihren Inhabern. Gallium ist mit keinem davon verbunden.",
    planned: "geplant",
    readOn: "Quellen gelesen am",
    source: "Quelle",
    title: "Gallium und andere",
  },
  en: {
    intro:
      "Gallium is not finished, and the others can be used today. So for Gallium you only see what is planned. About the others you only see what their makers state in public. Where we found no source, the entry is missing.",
    names:
      "Product names belong to their owners. Gallium is not affiliated with any of them.",
    planned: "planned",
    readOn: "Sources read on",
    source: "Source",
    title: "Gallium and others",
  },
} satisfies Record<Lang, Record<string, string>>;
