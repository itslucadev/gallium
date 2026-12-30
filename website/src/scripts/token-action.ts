import { post } from "./api";
import type { ApiError } from "./api";

/**
 * The links in our mails only open a page. Mail scanners open links too, so nothing changes until
 * someone presses the button.
 */
const start = (section: HTMLElement): void => {
  const token = location.hash.slice(1);
  const ready = section.querySelector<HTMLElement>("[data-ready]");
  const missing = section.querySelector<HTMLElement>("[data-missing]");
  const message = section.querySelector<HTMLElement>("[data-message]");
  const leave = section.querySelector<HTMLAnchorElement>("[data-leave]");
  const button = section.querySelector("button");
  const action = section.dataset["tokenAction"];

  if (!(token && ready && missing && message && button && action)) {
    return;
  }

  // SAFETY: TokenAction.astro writes this attribute from the typed error texts.
  const errors = JSON.parse(section.dataset["errors"] ?? "{}") as Record<
    ApiError,
    string
  >;

  const label = button.textContent;

  const run = async (): Promise<void> => {
    button.setAttribute("aria-disabled", "true");
    button.textContent = button.dataset["busy"] ?? label;

    const result = await post(action, { token });

    button.removeAttribute("aria-disabled");
    button.textContent = label;

    if (result.error) {
      message.dataset["tone"] = "alert";
      message.textContent = errors[result.error];

      return;
    }

    // Keeps the address inside the token out of the browser history.
    history.replaceState(null, "", location.pathname);
    ready.hidden = true;
    message.dataset["tone"] = "good";
    message.textContent = section.dataset["done"] ?? "";

    if (leave && result.leave) {
      leave.href = result.leave;
      leave.hidden = false;
    }
  };

  missing.hidden = true;
  ready.hidden = false;
  button.addEventListener("click", () => {
    if (button.getAttribute("aria-disabled") !== "true") {
      void run();
    }
  });
};

const section = document.querySelector<HTMLElement>("[data-token-action]");

if (section) {
  start(section);
}

// Following a second mail link in the same tab changes only the part behind `#`.
addEventListener("hashchange", () => location.reload());
