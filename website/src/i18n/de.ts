import type { Copy } from "./en.ts";

export const de: Copy = {
  confirm: {
    action: "Platz bestätigen",
    busy: "Einen Moment",
    done: "Du stehst auf der Liste. Wir haben dir eine E-Mail mit einem Link geschickt, über den du dich jederzeit austragen kannst.",
    intro: "Ein Klick, und deine Adresse kommt auf die Gallium-Warteliste.",
    leave: "Anders überlegt? Wieder austragen",
    noToken:
      "Diese Seite braucht den Link aus der Bestätigungsmail. Öffne sie bitte von dort.",
    title: "Bestätige deinen Platz",
  },
  control: {
    items: [
      {
        text: "Mikro aus soll das Mikrofon ganz freigeben. Stimme aus soll jede Antwort als Text zeigen. Beides ist für die Pille oben am Bildschirm, die Menüleiste und die Tastatur geplant.",
        title: "Zwei Schalter",
      },
      {
        text: "Geplant ist, dass Gallium mit Claude Code, Codex oder einem anderen Agenten läuft, den du schon nutzt, über deine eigene Anmeldung oder mit deinem API-Schlüssel. Ein Abo bei uns wird es nicht geben.",
        title: "Modell nach Wahl",
      },
      {
        text: "Die Spracherkennung soll auf deinem Mac bleiben. Bildschirmfotos und Anfragen gehen später an das Modell, das du wählst, und in der Grundeinstellung geht der Text gesprochener Antworten an einen Stimmdienst. Ein reiner Offline-Modus ist für später geplant.",
        title: "Was deinen Mac verlässt",
      },
      {
        text: "Gallium entsteht öffentlich unter der GPL-3.0. Du kannst schon jetzt die Entscheidungen und den Plan lesen und jede Änderung verfolgen.",
        title: "Quelloffen",
      },
    ],
    title: "Du behältst die Kontrolle",
  },
  errors: {
    challenge:
      "Die Prüfung, ob du ein Mensch bist, hat nicht geklappt. Bitte versuch es noch einmal.",
    closed:
      "Die Warteliste ist noch nicht offen. Schau bitte etwas später wieder vorbei.",
    consent: "Bitte setz den Haken, damit wir dir schreiben dürfen.",
    email:
      "Das sieht nicht nach einer E-Mail-Adresse aus. Bitte prüf sie noch einmal.",
    expired:
      "Dieser Link ist abgelaufen. Trag dich bitte neu ein, dann bekommst du einen frischen.",
    invalid:
      "Mit der Anfrage stimmte etwas nicht. Bitte lade die Seite neu und versuch es noch einmal.",
    limit:
      "Zu viele Versuche in kurzer Zeit. Bitte versuch es in zehn Minuten noch einmal.",
    link: "Dieser Link ist unvollständig oder ungültig. Bitte öffne ihn noch einmal aus der E-Mail.",
    unavailable:
      "Das hat nicht geklappt, und es liegt nicht an dir. Bitte versuch es später noch einmal.",
  },
  footer: {
    imprint: "Impressum",
    language: "English",
    note: "Gallium ist ein Metall, das in der Hand schmilzt.",
    privacy: "Datenschutz",
  },
  hero: {
    lines: ["Sprich mit", "deinem Mac"],
    pause: "Bewegung anhalten",
    play: "Bewegung abspielen",
    repo: "Auf GitHub ansehen",
    status: "In Entwicklung. Es gibt noch nichts zum Herunterladen.",
    text: "Gallium wird ein quelloffener Sprachagent für macOS. Er soll deinen Bildschirm sehen, für dich klicken und tippen und dir laut antworten.",
    waitlist: "Auf die Warteliste",
  },
  leave: {
    action: "Warteliste verlassen",
    busy: "Einen Moment",
    done: "Du bist von der Liste runter. Du bekommst keine E-Mails mehr zu Gallium.",
    intro: "Ein Klick nimmt deine Adresse von der Gallium-Warteliste.",
    noToken:
      "Diese Seite braucht den Link aus einer unserer E-Mails. Öffne sie bitte von dort.",
    title: "Warteliste verlassen",
  },
  legal: {
    draft: "Entwurf. Diese Seite hat noch Lücken.",
    gaps: {
      address: "ladungsfähige Anschrift",
      email: "E-Mail-Adresse",
      name: "vollständiger Name",
      processing:
        "geprüfter Text zu den Auftragsverarbeitungsverträgen mit Cloudflare und Resend, zur Grundlage für die Übermittlung in die USA und zur Aufbewahrungsdauer der Versandprotokolle",
    },
    missing: "Fehlt",
  },
  meta: {
    description:
      "Ein quelloffener Sprachagent für macOS, in Entwicklung. Er soll deinen Bildschirm sehen, für dich handeln und laut antworten.",
    title: "Gallium: Sprich mit deinem Mac",
  },
  nav: { home: "Gallium, Startseite", language: "Sprache", skip: "Zum Inhalt" },
  notFound: {
    back: "Zurück zum Anfang",
    text: "Unter dieser Adresse gibt es nichts.",
    title: "Seite nicht gefunden",
  },
  plan: {
    first: {
      items: [
        "Der Orb und die Pille oben am Bildschirm",
        "Zuhören ohne Aktivierungswort, bei fremden Stimmen mit mehr Vorsicht",
        "Den Bildschirm sehen, klicken, tippen und scrollen",
        "Gesprochene Antworten, die du unterbrechen kannst, oder Text",
        "Eine Rückfrage vor allem, was sich schwer rückgängig machen lässt",
        "Deine eigene Agenten-Anmeldung oder dein API-Schlüssel",
        "Deutsch und Englisch",
      ],
      title: "Geplant für 0.1",
    },
    later: {
      items: [
        "Ein reiner Offline-Modus mit lokalen Modellen",
        "Mehr Stimmen zur Auswahl",
        "Ein Modus, der zeigt und erklärt, ohne selbst zu handeln",
      ],
      title: "Geplant für 0.2",
    },
    link: "Den ganzen Plan lesen",
    needs:
      "Gallium wird macOS 26 oder neuer und einen Mac mit Apple-Chip brauchen.",
    text: "Gallium wird gerade geschrieben. Nichts auf dieser Seite ist eine fertige Funktion, und Pläne können sich unterwegs ändern.",
    title: "Wo es gerade steht",
  },
  steps: {
    items: [
      {
        text: "Kein Aktivierungswort. Gallium soll merken, wenn du mit ihm sprichst, und Gespräche unter anderen, Musik und die eigene Stimme überhören.",
        title: "Hört zu",
      },
      {
        text: "Es soll die App sehen, die du vor dir hast, und ihre Knöpfe und Felder über die Bedienungshilfen von macOS finden.",
        title: "Sieht hin",
      },
      {
        text: "Es soll Apps öffnen, klicken, tippen und scrollen, mit einem eigenen Mauszeiger. Bewegst du die Maus, soll es warten. Drückst du zweimal Esc, soll es aufhören.",
        title: "Handelt",
      },
      {
        text: "Senden, kaufen, bezahlen und löschen sollen dein Ja brauchen, und Schweigen soll als Nein gelten. Passwörter tippst du weiter selbst.",
        title: "Fragt nach",
      },
      {
        text: "Es soll in der Sprache antworten, in der du gesprochen hast. Du sollst unterbrechen, nachhaken oder einfach nur etwas fragen können.",
        title: "Antwortet",
      },
    ],
    title: "Was es können soll",
  },
  waitlist: {
    closed:
      "Die Warteliste öffnet bald. Bis dahin kannst du die Arbeit auf GitHub verfolgen.",
    consent:
      "Schreibt mir, wenn man Gallium ausprobieren kann, und ab und zu, wie es vorangeht. Ich kann mich jederzeit austragen.",
    email: "E-Mail-Adresse",
    homepage: "Dieses Feld leer lassen",
    noScript:
      "Das Formular braucht JavaScript, um automatische Anmeldungen abzuwehren.",
    privacy: "So gehen wir mit deiner Adresse um",
    send: "Auf die Warteliste",
    sending: "Wird gesendet",
    sent: "Schau in dein Postfach. Wenn die Adresse stimmt, ist eine E-Mail mit einem Bestätigungslink unterwegs. Es kommt höchstens eine am Tag, also sieh auch im Spam-Ordner nach.",
    text: "Wir schreiben, sobald es etwas zum Ausprobieren gibt. Vorher bestätigst du per E-Mail, und aus jeder Nachricht kannst du dich austragen.",
    title: "Sei dabei, wenn es aufwacht",
  },
};
