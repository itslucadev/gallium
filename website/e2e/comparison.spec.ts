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

  // Read in one go: a call per statement is slow on a busy machine.
  const shown = await facts.evaluateAll((elements) =>
    elements.map((element) => ({
      links: element.querySelectorAll("a[href]").length,
      name: element.querySelector("dt")?.textContent ?? "",
    }))
  );

  expect(shown).toStrictEqual(
    expected.map(({ product, sources }) => ({
      links: sources.length,
      name: expect.stringContaining(
        product === "gallium" ? "(planned)" : PRODUCTS[product]
      ),
    }))
  );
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
