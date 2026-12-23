import { expect, test } from "vitest";

import { buildWithoutSettings } from "./build";

test("the comparison is off by default", async () => {
  const read = buildWithoutSettings();
  const pages = await Promise.all(["", "de"].map(read));

  for (const page of pages) {
    expect(page).not.toContain("Skydive");
  }
}, 30_000);
