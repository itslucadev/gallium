import { readFile } from "node:fs/promises";

import { expect, test } from "@playwright/test";

import {
  PRODUCTS,
  SOURCES,
  SOURCES_READ_ON,
  TOPICS,
} from "../src/i18n/comparison.ts";

test("every statement links to its source and Gallium is marked as planned", async ({
  page,
}) => {
  await page.goto("/");

  const section = page.getByRole("region", { name: "Gallium and others" });
  const facts = section.locator(".fact");
  const expected = TOPICS.flatMap((topic) => topic.facts);

  await expect(facts).toHaveCount(expected.length);
  await expect(
    section.locator(`time[datetime="${SOURCES_READ_ON}"]`)
  ).toBeVisible();

  for (const [index, { product, sources }] of expected.entries()) {
    const fact = facts.nth(index);

    /* oxlint-disable no-await-in-loop -- one page, read in order */
    await expect(fact.locator("dt")).toContainText(
      product === "gallium" ? "(planned)" : PRODUCTS[product]
    );
    await expect(fact.getByRole("link")).toHaveCount(sources.length);
    /* oxlint-enable no-await-in-loop */
  }
});

test("sources.md lists every source with its link and date", async () => {
  const text = await readFile(
    new URL("../sources.md", import.meta.url),
    "utf-8"
  );

  for (const [id, { url }] of Object.entries(SOURCES)) {
    expect(text).toContain(`## ${id}`);
    expect(text).toContain(
      id === "gallium-plan"
        ? "docs/DECISIONS.md"
        : `${url} (read ${SOURCES_READ_ON})`
    );
  }
});
