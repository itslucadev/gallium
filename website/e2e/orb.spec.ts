import { expect, test } from "@playwright/test";
import type { Page } from "@playwright/test";

declare global {
  interface Window {
    drawCalls: number;
  }
}

/** CI has no GPU. Running the shader on its CPU starves every other test, so there the runs are only counted. */
const hasGpu = process.platform === "darwin";

// Only here: with these switches every page would draw on the CPU in CI.
test.use({
  launchOptions: {
    args: [
      "--ignore-gpu-blocklist",
      hasGpu ? "--use-angle=metal" : "--enable-unsafe-swiftshader",
    ],
  },
});

/** Counts shader runs, and accepts the CPU renderer of machines without a GPU. */
const watchDrawing = async (page: Page): Promise<void> => {
  await page.addInitScript((draws) => {
    const { getContext } = HTMLCanvasElement.prototype;
    const { drawArrays: original } = WebGL2RenderingContext.prototype;

    window.drawCalls = 0;
    // oxlint-disable-next-line no-extend-native -- the page under test has no seam for this
    // SAFETY: it passes every call on and only changes one option.
    HTMLCanvasElement.prototype.getContext = function get(
      this: HTMLCanvasElement,
      type: string,
      options?: WebGLContextAttributes
    ) {
      return getContext.call(this, type, {
        ...options,
        failIfMajorPerformanceCaveat: false,
      });
    } as typeof getContext;
    WebGL2RenderingContext.prototype.drawArrays = function drawArrays(...args) {
      window.drawCalls += 1;

      if (draws) {
        original.apply(this, args);
      }
    };
  }, hasGpu);
};

const drawsWithin = async (page: Page, ms: number): Promise<number> => {
  const before = await page.evaluate(() => window.drawCalls);

  await page.waitForTimeout(ms);

  return (await page.evaluate(() => window.drawCalls)) - before;
};

const live = (page: Page) => page.locator("[data-orb][data-live=true]");

test("runs live, and stops off screen and when paused", async ({ page }) => {
  await watchDrawing(page);
  await page.goto("/");
  await expect(live(page)).toBeVisible();
  await expect.poll(() => drawsWithin(page, 300)).toBeGreaterThan(0);

  await page.locator("footer").scrollIntoViewIfNeeded();
  await expect.poll(() => drawsWithin(page, 300)).toBe(0);

  await page.evaluate(() => scrollTo({ behavior: "instant", top: 0 }));
  await expect.poll(() => drawsWithin(page, 300)).toBeGreaterThan(0);

  await page.getByRole("button", { name: "Pause motion" }).click();
  await expect.poll(() => drawsWithin(page, 300)).toBe(0);

  await page.getByRole("button", { name: "Play motion" }).click();
  await expect.poll(() => drawsWithin(page, 300)).toBeGreaterThan(0);
});

test("shows the still image for reduced motion and never loads the shader", async ({
  page,
}) => {
  const scripts: string[] = [];

  page.on("request", (request) => scripts.push(request.url()));
  await watchDrawing(page);
  await page.emulateMedia({ reducedMotion: "reduce" });
  await page.goto("/", { waitUntil: "networkidle" });

  await expect(page.locator("[data-orb] img")).toBeVisible();
  await expect(live(page)).toHaveCount(0);
  await expect(page.getByRole("button", { name: "Pause motion" })).toBeHidden();
  expect(scripts.filter((url) => url.includes("orb-renderer"))).toStrictEqual(
    []
  );
  await expect(drawsWithin(page, 300)).resolves.toBe(0);
});

test("keeps the still image without WebGL", async ({ page }) => {
  await page.addInitScript(() => {
    // oxlint-disable-next-line no-extend-native -- simulates a browser without WebGL
    HTMLCanvasElement.prototype.getContext = () => null;
  });
  await page.goto("/", { waitUntil: "networkidle" });

  await expect(page.locator("[data-orb] img")).toBeVisible();
  await expect(live(page)).toHaveCount(0);
});

test("falls back to the still image when the GPU drops the page", async ({
  page,
}) => {
  await watchDrawing(page);
  await page.goto("/");
  await expect(live(page)).toBeVisible();
  await page.evaluate(() => {
    document
      .querySelector("canvas")
      ?.dispatchEvent(new Event("webglcontextlost"));
  });
  await expect(live(page)).toHaveCount(0);
  await expect(page.locator("[data-orb] img")).toBeVisible();
});
