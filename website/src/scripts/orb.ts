import type { OrbRenderer } from "./orb-renderer";

/** The still image shows this moment, so the live orb takes over without a jump. */
const START_TIME = 4;
const MAX_SIZE = 960;
const MIN_SIZE = 320;
const SHRINK = 0.75;

/** Slower than about 45 frames a second counts as too heavy. */
const SLOW_FRAME_MS = 22;
const FRAMES_PER_CHECK = 40;

/** A longer gap is a hidden tab or a stalled page, not a slow GPU. */
const MAX_FRAME_MS = 100;
const PULSE_EASING = 4;

/**
 * Runs the live orb only while it is on screen, in a visible tab, not paused, and while the visitor
 * accepts motion. Everything else leaves the still image or the last frame, at no GPU cost.
 */
class LiveOrb {
  readonly #canvas: HTMLCanvasElement;
  readonly #root: HTMLElement;
  readonly #toggle: HTMLButtonElement;
  readonly #reducedMotion = matchMedia("(prefers-reduced-motion: reduce)");
  #frame = 0;
  #frameCount = 0;
  #isLoading = false;
  #isOnScreen = false;
  #isPaused = false;
  #lastFrameAt = 0;
  #limit = MAX_SIZE;
  #phase = START_TIME;
  #pulse = 0;
  #pulseTarget = 0;
  #renderer: OrbRenderer | null = null;
  #slowness = 0;
  #time = START_TIME;

  constructor(
    root: HTMLElement,
    canvas: HTMLCanvasElement,
    toggle: HTMLButtonElement
  ) {
    this.#root = root;
    this.#canvas = canvas;
    this.#toggle = toggle;
  }

  start(): void {
    new IntersectionObserver(([entry]) => {
      this.#isOnScreen = entry?.isIntersecting ?? false;
      this.#update();
    }).observe(this.#root);
    new ResizeObserver(() => this.#resize()).observe(this.#root);
    document.addEventListener("visibilitychange", () => this.#update());
    this.#reducedMotion.addEventListener("change", () => this.#update());
    this.#toggle.addEventListener("click", () => {
      this.#isPaused = !this.#isPaused;
      this.#toggle.dataset["paused"] = String(this.#isPaused);
      this.#update();
    });
    this.#root.addEventListener("pointerenter", () => {
      this.#pulseTarget = 1;
    });
    this.#root.addEventListener("pointerleave", () => {
      this.#pulseTarget = 0;
    });
    this.#canvas.addEventListener("webglcontextlost", () => {
      this.#renderer = null;
      this.#setLive(false);
      this.#update();
    });
  }

  get #shouldRun(): boolean {
    return (
      this.#isOnScreen &&
      !(this.#isPaused || document.hidden || this.#reducedMotion.matches)
    );
  }

  #setLive(isLive: boolean): void {
    this.#root.dataset["live"] = String(isLive);
    this.#toggle.hidden = !isLive;
  }

  #update(): void {
    cancelAnimationFrame(this.#frame);
    this.#lastFrameAt = 0;

    if (this.#reducedMotion.matches) {
      this.#setLive(false);

      return;
    }

    if (this.#renderer) {
      this.#setLive(true);
    }

    if (!this.#shouldRun) {
      return;
    }

    if (this.#renderer) {
      this.#frame = requestAnimationFrame((now) => this.#draw(now));
    } else if (!this.#isLoading) {
      void this.#load();
    }
  }

  /** The shader is fetched once, and never for visitors who asked for less motion. */
  async #load(): Promise<void> {
    this.#isLoading = true;

    const { createOrbRenderer } = await import("./orb-renderer");

    this.#renderer = createOrbRenderer(this.#canvas);

    if (this.#renderer) {
      this.#resize();
      this.#update();
    }
  }

  #resize(): void {
    const wanted = this.#canvas.clientWidth * devicePixelRatio;
    const size = Math.round(Math.min(wanted, this.#limit));

    if (this.#renderer && size > 0 && size !== this.#canvas.width) {
      this.#renderer.resize(size);
      this.#renderer.draw({
        phase: this.#phase,
        pulse: this.#pulse,
        time: this.#time,
      });
    }
  }

  #draw(now: number): void {
    const elapsed = this.#lastFrameAt ? now - this.#lastFrameAt : 0;

    this.#lastFrameAt = now;

    if (elapsed < MAX_FRAME_MS) {
      this.#advance(elapsed / 1000);
      this.#checkSpeed(elapsed);
    }

    this.#renderer?.draw({
      phase: this.#phase,
      pulse: this.#pulse,
      time: this.#time,
    });
    this.#frame = requestAnimationFrame((next) => this.#draw(next));
  }

  #advance(seconds: number): void {
    const step = Math.min(1, seconds * PULSE_EASING);

    this.#pulse += (this.#pulseTarget - this.#pulse) * step;
    this.#time += seconds;
    // The original scales time by the pulse. Adding it up keeps a changing pulse from jumping.
    this.#phase += seconds * (1 + this.#pulse * 0.65);
  }

  /** Renders fewer pixels when the GPU cannot keep up. */
  #checkSpeed(elapsed: number): void {
    this.#frameCount += 1;
    this.#slowness += elapsed;

    if (this.#frameCount < FRAMES_PER_CHECK) {
      return;
    }

    const isSlow = this.#slowness / this.#frameCount > SLOW_FRAME_MS;

    this.#frameCount = 0;
    this.#slowness = 0;

    if (isSlow && this.#canvas.width > MIN_SIZE) {
      this.#limit = Math.max(MIN_SIZE, this.#canvas.width * SHRINK);
      this.#resize();
    }
  }
}

const root = document.querySelector<HTMLElement>("[data-orb]");
const canvas = root?.querySelector("canvas");
const toggle = document.querySelector<HTMLButtonElement>("[data-orb-toggle]");

if (root && canvas && toggle) {
  new LiveOrb(root, canvas, toggle).start();
}
