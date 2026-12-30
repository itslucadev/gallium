import { expect, test } from "vitest";

import { buildWithoutSettings } from "./build";

test("without settings the waitlist is closed and the legal pages show their gaps", async () => {
  const read = buildWithoutSettings();

  const [home, imprint, privacy, datenschutz] = await Promise.all(
    ["", "imprint", "privacy", "de/privacy"].map(read)
  );

  expect(home).toContain("The waitlist opens soon.");
  expect(home).not.toContain("<form");
  expect(imprint).toContain("[Missing: full name]");
  expect(privacy).toContain("[Missing: checked wording");
  expect(datenschutz).toContain("[Fehlt: geprüfter Text");
}, 30_000);
