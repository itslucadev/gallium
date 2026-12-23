/**
 * Renders the pictures in public/ from the live shader: the still orb, the icon and the share
 * images. Run `npm run assets` after changing the shader or the headline, and commit the result.
 */
import { readFile, writeFile } from "node:fs/promises";

import { chromium } from "@playwright/test";

import { copy } from "../src/i18n/index.ts";
import { LANGS } from "../src/i18n/lang.ts";

const ROOT = new URL("..", import.meta.url);

/** The moment the live orb starts from, see START_TIME in src/scripts/orb.ts. */
const STILL_TIME = 4;
const STILL_SIZE = 960;
const ICON_SIZE = 96;
const WEBP_QUALITY = 0.86;

const shader = await readFile(
  new URL("src/scripts/liquid-orb.frag.glsl", ROOT),
  "utf-8"
);

const font = await readFile(
  new URL(
    "node_modules/@fontsource-variable/funnel-display/files/funnel-display-latin-wght-normal.woff2",
    ROOT
  ),
  "base64"
);

const browser = await chromium.launch({
  args: ["--use-angle=metal", "--ignore-gpu-blocklist"],
  channel: "chromium",
});

const page = await browser.newPage({ viewport: { height: 630, width: 1200 } });

const [still = "", icon = ""] = await page.evaluate(
  ({ iconSize, quality, size, source, time }) => {
    const canvas = document.createElement("canvas");
    const gl = canvas.getContext("webgl2", { preserveDrawingBuffer: true });
    const program = gl?.createProgram();

    if (!(gl && program)) {
      throw new Error("This script needs WebGL 2");
    }

    const vertex = `#version 300 es
void main() {
  vec2 corner = vec2((gl_VertexID << 1) & 2, gl_VertexID & 2);
  gl_Position = vec4(corner * 2.0 - 1.0, 0.0, 1.0);
}`;

    for (const [type, text] of [
      [gl.VERTEX_SHADER, vertex],
      [gl.FRAGMENT_SHADER, source],
    ] as const) {
      const part = gl.createShader(type);

      if (part) {
        gl.shaderSource(part, text);
        gl.compileShader(part);
        gl.attachShader(program, part);
      }
    }

    gl.linkProgram(program);
    gl.useProgram(program);

    const y = time * 0.54;
    const x = Math.sin(time * 0.42) * 0.36;
    const [cy, sy] = [Math.cos(y), Math.sin(y)];
    const [cx, sx] = [Math.cos(x), Math.sin(x)];

    canvas.width = size;
    canvas.height = size;
    gl.viewport(0, 0, size, size);
    gl.uniform1f(gl.getUniformLocation(program, "uTime"), time);
    gl.uniform1f(gl.getUniformLocation(program, "uPhase"), time);
    gl.uniform2f(gl.getUniformLocation(program, "uResolution"), size, size);
    gl.uniformMatrix3fv(gl.getUniformLocation(program, "uRotation"), false, [
      cy,
      sx * sy,
      -cx * sy,
      0,
      cx,
      sx,
      sy,
      -sx * cy,
      cx * cy,
    ]);
    gl.drawArrays(gl.TRIANGLES, 0, 3);

    // The icon crops the empty margin around the droplet.
    const small = document.createElement("canvas");
    const crop = size * 0.7;
    const margin = (size - crop) / 2;

    small.width = iconSize;
    small.height = iconSize;
    small
      .getContext("2d")
      ?.drawImage(canvas, margin, margin, crop, crop, 0, 0, iconSize, iconSize);

    return [
      canvas.toDataURL("image/webp", quality),
      small.toDataURL("image/png"),
    ];
  },
  {
    iconSize: ICON_SIZE,
    quality: WEBP_QUALITY,
    size: STILL_SIZE,
    source: shader,
    time: STILL_TIME,
  }
);

const save = async (name: string, dataUrl: string): Promise<void> => {
  const [, data = ""] = dataUrl.split(",");

  await writeFile(new URL(`public/${name}`, ROOT), Buffer.from(data, "base64"));
};

await save("orb.webp", still);

await save("icon.png", icon);

/* oxlint-disable no-await-in-loop -- one browser page, used in turn */
for (const lang of LANGS) {
  const [first, last] = copy[lang].hero.lines;
  const size = lang === "en" ? 190 : 158;

  await page.setContent(`<style>
    @font-face { font-family: Display; src: url(data:font/woff2;base64,${font}); font-weight: 300 800 }
    body { margin: 0; height: 630px; display: grid; align-content: center; padding: 0 70px; background: #dfe4e7; color: #14181b; font: 560 ${size}px/0.94 Display; letter-spacing: -0.045em; overflow: hidden; box-sizing: border-box; white-space: nowrap }
    div:last-child { display: flex; align-items: flex-end }
    span { position: relative; width: 1.6em; height: 1.6em; margin: -1.6em 0 0.02em 0.1em }
    img { position: absolute; inset: -31%; width: 162% }
  </style><div>${first}</div><div>${last}<span><img src="${still}"></span></div>`);
  await page.evaluate(async () => {
    await document.fonts.ready;
  });
  await page.screenshot({
    path: new URL(`public/share-${lang}.png`, ROOT).pathname,
  });
}
/* oxlint-enable no-await-in-loop */

await browser.close();
