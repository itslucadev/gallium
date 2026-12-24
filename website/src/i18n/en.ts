export const en = {
  confirm: {
    action: "Confirm my place",
    busy: "One moment",
    done: "You are on the list. We have sent you an email with a link to leave whenever you like.",
    intro: "One click and your address joins the Gallium waitlist.",
    leave: "Changed your mind? Leave the list again",
    noToken:
      "This page needs the link from the confirmation email. Open it from there.",
    title: "Confirm your place",
  },
  control: {
    items: [
      {
        text: "Mic off will release the microphone completely. Voice off will turn every answer into text. Both are planned for the pill at the top of your screen, the menu bar and the keyboard.",
        title: "Two switches",
      },
      {
        text: "The plan is to run Gallium on Claude Code, Codex or another agent you already use, with your own sign-in, or on an API key you bring. There will be no subscription to us.",
        title: "Your choice of model",
      },
      {
        text: "Speech recognition is planned to stay on your Mac. Screenshots and requests will go to the model you choose, and by default the text of spoken answers to a voice service. A fully offline mode is planned for later.",
        title: "What leaves your Mac",
      },
      {
        text: "Gallium is written in the open under GPL-3.0. You can already read the decisions and the plan, and follow every change.",
        title: "Open source",
      },
    ],
    title: "You stay in charge",
  },
  errors: {
    challenge:
      "The check that you are human did not go through. Please try again.",
    closed: "The waitlist is not open yet. Please come back a little later.",
    consent: "Please tick the box so that we may write to you.",
    email: "That does not look like an email address. Please check it.",
    expired: "This link has expired. Please sign up again to get a new one.",
    invalid:
      "Something was wrong with the request. Please reload the page and try again.",
    limit:
      "Too many attempts in a short time. Please try again in ten minutes.",
    link: "This link is incomplete or not valid. Please open it from the email again.",
    unavailable:
      "That did not work, and it is not your fault. Please try again later.",
  },
  footer: {
    imprint: "Imprint",
    language: "Deutsch",
    note: "Gallium is a metal that melts in your hand.",
    privacy: "Privacy",
  },
  hero: {
    // The orb is the full stop after the last word.
    lines: ["Talk to", "your Mac"],
    pause: "Pause motion",
    play: "Play motion",
    repo: "View on GitHub",
    status: "In development. There is nothing to download yet.",
    text: "Gallium is going to be an open-source voice agent for macOS. It is being built to see your screen, click and type for you, and answer out loud.",
    waitlist: "Join the waitlist",
  },
  leave: {
    action: "Leave the waitlist",
    busy: "One moment",
    done: "You are off the list. You will not get any more email about Gallium.",
    intro: "One click takes your address off the Gallium waitlist.",
    noToken:
      "This page needs the link from one of our emails. Open it from there.",
    title: "Leave the waitlist",
  },
  legal: {
    draft: "Draft. This page still has gaps.",
    gaps: {
      address: "address where legal mail can be served",
      email: "email address",
      name: "full name",
      processing:
        "checked wording on the data processing agreements with Cloudflare and Resend, the basis for transfers to the USA and how long sending logs are kept",
    },
    missing: "Missing",
  },
  meta: {
    description:
      "An open-source voice agent for macOS, in development. It is being built to see your screen, act for you and answer out loud.",
    title: "Gallium: talk to your Mac",
  },
  nav: { home: "Gallium, home", language: "Language", skip: "Skip to content" },
  notFound: {
    back: "Back to the start",
    text: "There is nothing at this address.",
    title: "Page not found",
  },
  plan: {
    first: {
      items: [
        "The orb and the pill at the top of the screen",
        "Listening without a wake word, with extra care for voices it does not know",
        "Seeing the screen, clicking, typing and scrolling",
        "Spoken answers you can interrupt, or text instead",
        "A confirmation before anything that is hard to undo",
        "Your own agent sign-in or API key",
        "English and German",
      ],
      title: "Planned for 0.1",
    },
    later: {
      items: [
        "A fully offline mode with local models",
        "More voices to choose from",
        "A guide that points and explains without acting",
      ],
      title: "Planned for 0.2",
    },
    link: "Read the full plan",
    needs: "It will need macOS 26 or later on a Mac with Apple silicon.",
    text: "Gallium is being written right now. Nothing on this page is a finished feature, and plans can change along the way.",
    title: "Where it stands",
  },
  steps: {
    items: [
      {
        text: "No wake word. Gallium should notice when you are speaking to it, and leave alone what people say to each other, music and its own voice.",
        title: "Listens",
      },
      {
        text: "It will see the app in front of you and find its buttons and fields through the accessibility interface of macOS.",
        title: "Looks",
      },
      {
        text: "It will open apps, click, type and scroll with a pointer of its own. Moving your mouse will pause it. Pressing Esc twice will stop it.",
        title: "Acts",
      },
      {
        text: "Before it sends, buys, pays or deletes anything, it will ask you, and silence will count as no. Typing passwords stays your job.",
        title: "Asks",
      },
      {
        text: "It will reply in the language you spoke. You will be able to interrupt it, follow up or simply ask a question.",
        title: "Answers",
      },
    ],
    title: "What it is being built to do",
  },
  waitlist: {
    closed:
      "The waitlist opens soon. Until then you can follow the work on GitHub.",
    consent:
      "Email me when Gallium can be tried, and now and then about how it is coming along. I can leave at any time.",
    email: "Email address",
    homepage: "Leave this field empty",
    noScript:
      "The form needs JavaScript for its protection against automated sign-ups.",
    privacy: "How we handle your address",
    send: "Join the waitlist",
    sending: "Sending",
    sent: "Check your inbox. If your address is right, an email with a confirmation link is on its way. You get at most one a day, so have a look in the spam folder too.",
    text: "We write when there is something to try. You confirm by email first, and every email has a way out.",
    title: "Be there when it wakes up",
  },
};

export type Copy = typeof en;
