import { post } from "./api";
import type { ApiError } from "./api";

interface Turnstile {
  getResponse: (widget: string) => string | undefined;
  render: (
    container: HTMLElement,
    options: {
      action: string;
      callback: () => void;
      "error-callback": () => void;
      language: string;
      sitekey: string;
      size: "flexible";
      theme: "auto";
    }
  ) => string;
  reset: (widget: string) => void;
}

declare global {
  interface Window {
    turnstile?: Turnstile;
  }
}

const TURNSTILE_URL =
  "https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit";

const EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]+$/u;
const CHALLENGE_TIMEOUT_MS = 20_000;

const loadScript = (url: string): Promise<void> =>
  // oxlint-disable-next-line promise/avoid-new -- script elements only offer load events
  new Promise((resolve, reject) => {
    const script = document.createElement("script");

    script.src = url;
    script.addEventListener("load", () => resolve());
    script.addEventListener("error", () =>
      reject(new Error("The bot protection did not load"))
    );
    document.head.append(script);
  });

/** Loads the bot protection on first use, so that a mere visit contacts nobody but this site. */
class Challenge {
  readonly #container: HTMLElement;
  readonly #siteKey: string;
  #ready: Promise<string> | null = null;
  #solved = Promise.withResolvers<boolean>();

  constructor(container: HTMLElement, siteKey: string) {
    this.#container = container;
    this.#siteKey = siteKey;
  }

  async #load(): Promise<string> {
    await loadScript(TURNSTILE_URL);

    const widget = window.turnstile?.render(this.#container, {
      action: "waitlist",
      callback: () => this.#solved.resolve(true),
      "error-callback": () => this.#solved.resolve(false),
      language: document.documentElement.lang,
      sitekey: this.#siteKey,
      size: "flexible",
      theme: "auto",
    });

    if (!widget) {
      throw new Error("The bot protection did not start");
    }

    return widget;
  }

  prepare(): Promise<string> {
    this.#ready ??= this.#load();

    return this.#ready;
  }

  /** Waits for the visitor or the automatic check. An empty string means it failed. */
  async solve(): Promise<string> {
    try {
      const widget = await this.prepare();

      const timeout = setTimeout(
        () => this.#solved.resolve(false),
        CHALLENGE_TIMEOUT_MS
      );

      await this.#solved.promise;
      clearTimeout(timeout);

      return window.turnstile?.getResponse(widget) ?? "";
    } catch {
      this.#ready = null;

      return "";
    }
  }

  /** Every answer works once, so the next attempt needs a new one. */
  async reset(): Promise<void> {
    if (this.#ready) {
      this.#solved = Promise.withResolvers<boolean>();
      window.turnstile?.reset(await this.#ready);
    }
  }
}

const start = (form: HTMLFormElement): void => {
  const email = form.querySelector<HTMLInputElement>("#email");
  const homepage = form.querySelector<HTMLInputElement>("#homepage");
  const consent = form.querySelector<HTMLInputElement>("[name=consent]");
  const button = form.querySelector<HTMLButtonElement>("button");
  const message = form.querySelector<HTMLElement>("[data-message]");
  const container = form.querySelector<HTMLElement>("[data-turnstile]");
  const { siteKey } = form.dataset;

  if (!(
    email &&
    homepage &&
    consent &&
    button &&
    message &&
    container &&
    siteKey
  )) {
    return;
  }

  // SAFETY: Waitlist.astro writes this attribute from the typed error texts.
  const errors = JSON.parse(form.dataset["errors"] ?? "{}") as Record<
    ApiError,
    string
  >;

  const challenge = new Challenge(container, siteKey);
  const label = button.textContent;

  const showError = (error: ApiError): void => {
    message.textContent = errors[error];
    message.dataset["tone"] = "alert";
    email.setAttribute("aria-invalid", String(error === "email"));

    if (error === "email") {
      email.focus();
    } else if (error === "consent") {
      consent.focus();
    }
  };

  const setBusy = (isBusy: boolean): void => {
    button.setAttribute("aria-disabled", String(isBusy));
    button.textContent = isBusy ? (button.dataset["busy"] ?? label) : label;
  };

  const submit = async (): Promise<void> => {
    if (!EMAIL.test(email.value.trim())) {
      showError("email");

      return;
    }

    if (!consent.checked) {
      showError("consent");

      return;
    }

    message.textContent = "";
    email.removeAttribute("aria-invalid");
    setBusy(true);

    const turnstile = await challenge.solve();

    const { error } = turnstile
      ? await post("/api/waitlist", {
          consent: consent.checked,
          email: email.value.trim(),
          homepage: homepage.value,
          lang: document.documentElement.lang,
          turnstile,
        })
      : { error: "challenge" as const };

    setBusy(false);

    if (error) {
      showError(error);
      await challenge.reset();

      return;
    }

    message.dataset["tone"] = "good";
    message.textContent = form.dataset["sent"] ?? "";
    form.dataset["state"] = "sent";
  };

  form.addEventListener("focusin", () => {
    // A failure here shows up as a failed check on submit.
    challenge.prepare().catch(() => null);
  });
  form.addEventListener("submit", (event) => {
    event.preventDefault();

    if (button.getAttribute("aria-disabled") !== "true") {
      void submit();
    }
  });
};

const form = document.querySelector<HTMLFormElement>("[data-waitlist]");

if (form) {
  start(form);
}
