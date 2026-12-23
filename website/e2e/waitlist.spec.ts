import { expect, test } from "@playwright/test";
import type { Page } from "@playwright/test";

import type { FakeContact, SentMail } from "../test/fake-services.ts";
import { FAKE } from "../test/fake-services.ts";
import { FAKE_PORT } from "./ports.ts";

interface State {
  contacts: FakeContact[];
  mails: SentMail[];
}

const readState = async (): Promise<State> => {
  const response = await fetch(`http://127.0.0.1:${FAKE_PORT}/state`);

  // SAFETY: our own fake server answers with this shape.
  return (await response.json()) as State;
};

const contactsNow = async (): Promise<FakeContact[]> => {
  const { contacts } = await readState();

  return contacts;
};

const lastMailTo = async (email: string): Promise<SentMail | undefined> => {
  const { mails } = await readState();

  return mails.findLast(({ to }) => to.includes(email));
};

const linkIn = (mail: SentMail | undefined): string =>
  /https?:\/\/\S+#\S+/u.exec(mail?.text ?? "")?.[0] ?? "";

/** Replaces Cloudflare's script with one that approves or refuses at once. */
const fakeTurnstile = async (page: Page, answer: string): Promise<void> => {
  await page.route("https://challenges.cloudflare.com/**", (route) =>
    route.fulfill({
      body: `window.turnstile = {
        getResponse: () => ${JSON.stringify(answer)},
        render: (_, options) => { queueMicrotask(options.callback); return "widget"; },
        reset: () => undefined,
      };`,
      contentType: "text/javascript",
    })
  );
};

test("joins and leaves the list by keyboard, in English", async ({ page }) => {
  const email = "ada@example.com";

  await fakeTurnstile(page, FAKE.turnstileToken);
  await page.goto("/");
  await page.getByLabel("Email address").focus();
  await page.keyboard.type("ada@");
  await page.keyboard.press("Enter");
  await expect(page.getByRole("status")).toContainText(
    "does not look like an email address"
  );
  await expect(page.getByLabel("Email address")).toBeFocused();

  await page.keyboard.type("example.com");
  await page.keyboard.press("Enter");
  await expect(page.getByRole("status")).toContainText("tick the box");
  await expect(page.getByRole("checkbox")).toBeFocused();

  await page.keyboard.press("Space");
  await page.keyboard.press("Enter");
  await expect(page.getByRole("status")).toContainText("Check your inbox");
  await expect(contactsNow()).resolves.not.toContainEqual(
    expect.objectContaining({ email })
  );

  await page.goto(linkIn(await lastMailTo(email)));
  await expect(contactsNow()).resolves.not.toContainEqual(
    expect.objectContaining({ email })
  );
  await page.getByRole("button", { name: "Confirm my place" }).click();
  await expect(page.getByRole("status")).toContainText("You are on the list");
  await expect(contactsNow()).resolves.toContainEqual(
    expect.objectContaining({ email, segments: ["segment-en"] })
  );
  expect(new URL(page.url()).hash).toBe("");

  await page.getByRole("link", { name: "Leave the list again" }).click();
  await page.getByRole("button", { name: "Leave the waitlist" }).click();
  await expect(page.getByRole("status")).toContainText("You are off the list");
  await expect(contactsNow()).resolves.not.toContainEqual(
    expect.objectContaining({ email })
  );
});

test("works in German up to the welcome mail", async ({ page }) => {
  const email = "grete@example.com";

  await fakeTurnstile(page, FAKE.turnstileToken);
  await page.goto("/de/");
  await page.getByLabel("E-Mail-Adresse").fill(email);
  await page.getByRole("checkbox").check();
  await page.getByRole("button", { name: "Auf die Warteliste" }).click();
  await expect(page.getByRole("status")).toContainText(
    "Schau in dein Postfach"
  );

  await page.goto(linkIn(await lastMailTo(email)));
  await page.getByRole("button", { name: "Platz bestätigen" }).click();
  await expect(page.getByRole("status")).toContainText(
    "Du stehst auf der Liste"
  );

  const welcome = await lastMailTo(email);

  expect(welcome?.subject).toBe("Du stehst auf der Gallium-Warteliste");
  await page.goto(linkIn(welcome));
  await expect(
    page.getByRole("button", { name: "Warteliste verlassen" })
  ).toBeVisible();
});

test("tells the visitor when the human check fails", async ({ page }) => {
  await fakeTurnstile(page, "robot");
  await page.goto("/");
  await page.getByLabel("Email address").fill("robot@example.com");
  await page.getByRole("checkbox").check();
  await page.getByRole("button", { name: "Join the waitlist" }).click();
  await expect(page.getByRole("status")).toContainText(
    "check that you are human"
  );
  await expect(lastMailTo("robot@example.com")).resolves.toBeUndefined();
});

test("explains itself without a link, and refuses a broken one", async ({
  page,
}) => {
  await page.goto("/confirm/");
  await expect(page.getByText("This page needs the link")).toBeVisible();
  await page.goto("/leave/#broken");
  await page.getByRole("button", { name: "Leave the waitlist" }).click();
  await expect(page.getByRole("status")).toContainText("not valid");
});
