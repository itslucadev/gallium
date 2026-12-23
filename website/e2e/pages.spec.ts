import { AxeBuilder } from "@axe-core/playwright";
import { expect, test } from "@playwright/test";

const PAGES = [
  "/",
  "/de/",
  "/privacy/",
  "/de/privacy/",
  "/imprint/",
  "/de/imprint/",
  "/confirm/#token",
  "/de/leave/#token",
  "/404.html",
];

/** Before compression. */
const MAX_FIRST_LOAD_BYTES = 150_000;

for (const path of PAGES) {
  for (const colorScheme of ["light", "dark"] as const) {
    test(`${path} is accessible in ${colorScheme} and fits the screen`, async ({
      page,
    }) => {
      const problems: string[] = [];

      page.on("console", (message) => {
        if (message.type() === "error") {
          problems.push(message.text());
        }
      });
      page.on("pageerror", (error) => problems.push(error.message));
      await page.emulateMedia({ colorScheme });
      await page.goto(path);

      const { violations } = await new AxeBuilder({ page }).analyze();

      const overflow = await page.evaluate(
        () => document.documentElement.scrollWidth - innerWidth
      );

      expect(violations).toStrictEqual([]);
      expect(overflow).toBeLessThanOrEqual(0);
      expect(problems).toStrictEqual([]);
    });
  }
}

test("says that Gallium is in development, in both languages", async ({
  page,
}) => {
  await page.goto("/");
  await expect(page.getByRole("heading", { level: 1 })).toHaveText(
    /Talk to\s+your Mac\s*\./u
  );
  await expect(page.getByText("In development.")).toBeVisible();
  await page.getByRole("link", { name: "Deutsch" }).click();
  await expect(page).toHaveURL(/\/de\/$/u);
  await expect(page.getByText("In Entwicklung.")).toBeVisible();
  await expect(page.locator("html")).toHaveAttribute("lang", "de");
});

test("the first load stays light and talks to nobody else", async ({
  baseURL,
  page,
}) => {
  const foreign: string[] = [];

  page.on("request", (request) => {
    if (!request.url().startsWith(baseURL ?? "")) {
      foreign.push(request.url());
    }
  });
  await page.goto("/", { waitUntil: "networkidle" });

  // The browser's own list: a late response cannot disturb it, unlike a listener.
  const bytes = await page.evaluate(() =>
    [
      ...performance.getEntriesByType("navigation"),
      ...performance.getEntriesByType("resource"),
    ]
      .filter((entry) => entry instanceof PerformanceResourceTiming)
      .reduce((sum, entry) => sum + entry.decodedBodySize, 0)
  );

  expect(foreign).toStrictEqual([]);
  // Less than the fonts and the still image alone would mean the count is broken.
  expect(bytes).toBeGreaterThan(60_000);
  expect(bytes).toBeLessThan(MAX_FIRST_LOAD_BYTES);
});

test("the skip link is the first stop for the keyboard", async ({ page }) => {
  await page.goto("/");
  await page.keyboard.press("Tab");
  await expect(
    page.getByRole("link", { name: "Skip to content" })
  ).toBeFocused();
  await page.keyboard.press("Enter");
  await expect(page.locator("main")).toBeFocused();
});
