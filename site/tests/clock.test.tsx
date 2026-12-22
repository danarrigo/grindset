import { cleanup, render, waitFor } from "@testing-library/react";
import { afterEach, beforeEach, expect, test, vi } from "vitest";
import { Clock } from "@/components/clock";
import { ClockStage } from "@/components/clock-stage";
import { DemoAppProvider } from "@/components/demo-app";
import { digitOutlines, DigitTrack, unitsPerEm } from "@/lib/clock-digits";
import { type ClockPose, flightPose } from "@/lib/clock-flight";
import { FramePace } from "@/lib/frame-pace";

const hero: ClockPose = { baseline: 480, em: 468, bar: { x: 132, y: 520, width: 1176, height: 14 } };
const dock: ClockPose = { baseline: 322, em: 111, bar: { x: 156, y: 354, width: 336, height: 10 } };

test("the clock leaves the hero exactly and lands in the app window exactly", () => {
  expect(flightPose(hero, dock, 0)).toEqual(hero);
  expect(flightPose(hero, dock, -1)).toEqual(hero);
  const landed = flightPose(hero, dock, 1);
  expect(landed.baseline).toBeCloseTo(dock.baseline);
  expect(landed.em).toBeCloseTo(dock.em);
  for (const side of ["x", "y", "width", "height"] as const) expect(landed.bar[side]).toBeCloseTo(dock.bar[side]);
  expect(flightPose(hero, dock, 2)).toEqual(landed);
});

test("the clock only ever shrinks on the way, and is small before it lands", () => {
  const sizes = Array.from({ length: 51 }, (_, i) => flightPose(hero, dock, i / 50).em);
  sizes.slice(1).forEach((size, i) => expect(size).toBeLessThanOrEqual(sizes[i]));
  expect(flightPose(hero, dock, 0.75).em).toBeCloseTo(dock.em);
});

test("a digit eases from the last one to the next, and the others stay put", () => {
  const track = new DigitTrack("17:59");
  expect(track.at(0)).toEqual({ from: [1, 7, 10, 5, 9], to: [1, 7, 10, 5, 9], mix: [1, 1, 1, 1, 1] });
  track.set("17:58", 1000);
  expect(track.at(1000).mix).toEqual([1, 1, 1, 1, 0]);
  const halfway = track.at(1095);
  expect([halfway.from[4], halfway.to[4]]).toEqual([9, 8]);
  expect(halfway.mix[4]).toBeCloseTo(0.5);
  expect(track.at(1190).mix[4]).toBe(1);
  track.set("17:58", 5000);
  expect(track.at(5000).mix[4]).toBe(1);
});

test("the clock stays flush with its bar while the first digit changes", () => {
  const left = (char: string) => digitOutlines[char].left / unitsPerEm;
  const track = new DigitTrack("10:00");
  expect(track.leftBearing(0)).toBeCloseTo(left("1"));
  track.set("09:59", 0);
  expect(track.leftBearing(95)).toBeCloseTo((left("1") + left("0")) / 2);
  expect(track.leftBearing(500)).toBeCloseTo(left("0"));
});

test("only sustained slow drawing counts as slow, not hiccups or a slower screen", () => {
  const run = (refreshMs: number, frame: (i: number) => number, frames = 360) => {
    const pace = new FramePace(refreshMs);
    return Array.from({ length: frames }, (_, i) => pace.isSlow(frame(i))).filter(Boolean).length;
  };
  expect(run(16.7, () => 16.7)).toBe(0);
  expect(run(6.9, () => 16.7)).toBe(0);
  expect(run(33.3, () => 33.4)).toBe(0);
  expect(run(16.7, (i) => (i % 5 === 0 ? 4000 : 16.7))).toBe(0);
  expect(run(16.7, () => 40)).toBe(4);
  expect(run(16.7, () => 40, 89)).toBe(0);
  expect(run(Infinity, () => 200)).toBe(0);
});

function renderStage() {
  const view = render(
    <DemoAppProvider>
      <ClockStage>
        <section className="hero">
          <div className="hero-inner">
            <Clock slot="hero" text="18:00" done={0.28} />
          </div>
        </section>
        <Clock slot="dock" text="18:00" done={0.28} />
      </ClockStage>
      <section data-light-end="">
        <div className="light-host" />
        <Clock slot="end" text="25:00" done={0} />
        <a href="/download/windows/">Download</a>
      </section>
    </DemoAppProvider>,
  );
  // jsdom has no layout, so put the last section well below the fold.
  view.container.querySelector("[data-light-end]")!.getBoundingClientRect = () => ({ top: 5000 }) as DOMRect;
  return view;
}

type Message = Record<string, unknown>;

let workers: { sent: Message[]; terminated: boolean; reply: (data: string) => void }[] = [];
const reducedMotion = { matches: false };
const canvas = HTMLCanvasElement.prototype as { transferControlToOffscreen?: () => unknown };

beforeEach(() => {
  workers = [];
  reducedMotion.matches = false;
  vi.stubGlobal(
    "matchMedia",
    vi.fn((query: string) => ({
      matches: query.includes("reduced-motion") && reducedMotion.matches,
      addEventListener: vi.fn(),
      removeEventListener: vi.fn(),
    })),
  );
  vi.stubGlobal(
    "ResizeObserver",
    class {
      observe() {}
      disconnect() {}
    },
  );
  vi.stubGlobal(
    "Worker",
    class {
      onmessage: ((event: { data: string }) => void) | null = null;
      sent: Message[] = [];
      terminated = false;
      constructor() {
        workers.push(this);
      }
      reply = (data: string) => this.onmessage?.({ data });
      postMessage(message: Message) {
        this.sent.push(message);
      }
      terminate() {
        this.terminated = true;
      }
    },
  );
  canvas.transferControlToOffscreen = () => ({});
});

afterEach(() => {
  cleanup();
  delete canvas.transferControlToOffscreen;
  vi.unstubAllGlobals();
});

const stageOf = (container: HTMLElement) => container.querySelector<HTMLElement>(".stage")!;

function expectPlainText(container: HTMLElement) {
  expect(stageOf(container).dataset.phase).toBe("static");
  expect(stageOf(container).hasAttribute("data-lit")).toBe(false);
  expect(container.querySelector("canvas")).toBeNull();
  expect(container.querySelector("[data-clock='hero']")!.textContent).toBe("18:00");
}

test("the text clock stays until the first lit frame is drawn, and the drawing stops with the page", async () => {
  const { container, unmount } = renderStage();
  const [worker] = workers;
  expect(worker.sent).toHaveLength(1);
  expect(worker.sent[0]).toHaveProperty("canvas");

  worker.reply("ready");
  await waitFor(() => expect(worker.sent).toHaveLength(2));
  expect(worker.sent[1]).toHaveProperty("frame.digits.to", [1, 7, 10, 5, 9]);
  expect(stageOf(container).hasAttribute("data-lit")).toBe(false);

  worker.reply("drawn");
  expect(stageOf(container).hasAttribute("data-lit")).toBe(true);
  await waitFor(() => expect(worker.sent.length).toBeGreaterThan(2));

  unmount();
  expect(worker.terminated).toBe(true);
});

test("no new frame is sent while the last one is still being drawn", async () => {
  renderStage();
  const [worker] = workers;
  worker.reply("ready");
  await waitFor(() => expect(worker.sent).toHaveLength(2));
  await new Promise((resolve) => setTimeout(resolve, 80));
  expect(worker.sent).toHaveLength(2);
});

test("the clocks stay plain text when the light can't start or its graphics context is lost", async () => {
  const { container } = renderStage();
  workers[0].reply("failed");
  expectPlainText(container);
  expect(workers[0].terminated).toBe(true);
  cleanup();

  const second = renderStage();
  workers[1].reply("ready");
  await waitFor(() => expect(workers[1].sent).toHaveLength(2));
  workers[1].reply("drawn");
  stageOf(second.container).dataset.cleared = "";
  workers[1].reply("failed");
  expectPlainText(second.container);
  expect(stageOf(second.container).hasAttribute("data-cleared")).toBe(false);
});

test("the light never starts with reduced motion or without canvas workers", () => {
  reducedMotion.matches = true;
  expectPlainText(renderStage().container);
  cleanup();

  reducedMotion.matches = false;
  delete canvas.transferControlToOffscreen;
  expectPlainText(renderStage().container);
  expect(workers).toHaveLength(0);
});
