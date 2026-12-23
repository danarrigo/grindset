import { readFileSync } from "node:fs";
import { renderToString } from "react-dom/server";
import { act, cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, beforeEach, expect, test, vi } from "vitest";
import { AppRecordings } from "@/components/app-recordings";
import { BudgetWall } from "@/components/budget-wall";
import { DemoAppProvider } from "@/components/demo-app";
import { DownloadPill } from "@/components/download-pill";
import { dailyBudget, fullBudget, nextBudget, strokeFill } from "@/lib/demo";
import { logoHref, socialServices, youtube } from "@/lib/services";

type Entry = { isIntersecting: boolean };

let observers: { callback: (entries: Entry[]) => void; target: Element | null }[] = [];

/** Tells every observer of `target` whether it is in the area it watches. */
const scrollTo = (target: Element, isIntersecting: boolean) =>
  act(() => {
    observers.filter((o) => o.target === target).forEach((o) => o.callback([{ isIntersecting }]));
  });

const play = vi.fn(async () => {});
const pause = vi.fn();

beforeEach(() => {
  observers = [];
  vi.stubGlobal("matchMedia", vi.fn().mockReturnValue({ matches: false, addEventListener: vi.fn(), removeEventListener: vi.fn() }));
  vi.stubGlobal(
    "IntersectionObserver",
    class {
      private entry: (typeof observers)[number];
      constructor(callback: (entries: Entry[]) => void) {
        this.entry = { callback, target: null };
        observers.push(this.entry);
      }
      observe(target: Element) {
        this.entry.target = target;
      }
      disconnect() {
        observers = observers.filter((o) => o !== this.entry);
      }
    },
  );
  play.mockClear();
  pause.mockClear();
  vi.useFakeTimers({ now: new Date(2026, 11, 23, 9, 30) });
  Object.defineProperty(HTMLMediaElement.prototype, "currentTime", {
    configurable: true,
    get(this: HTMLMediaElement & { at?: number }) {
      return this.at ?? 0;
    },
    set(this: HTMLMediaElement & { at?: number }, seconds: number) {
      this.at = seconds;
    },
  });
  HTMLMediaElement.prototype.play = play;
  HTMLMediaElement.prototype.pause = pause;
});

afterEach(() => {
  cleanup();
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

const recordingsAt = () => {
  const { container } = render(<AppRecordings />);
  const root = container.firstElementChild!;
  const videos = [...container.querySelectorAll("video")];
  return {
    root,
    videos,
    shown: () => videos.findIndex((video) => video.dataset.shown === "true"),
    shape: () => container.querySelector<HTMLElement>(".recordings-app")!.dataset.shape,
    time: () => container.querySelector(".recordings-clock > span")!.textContent,
    date: () => container.querySelector(".recordings-clock > span:last-child")!.textContent,
    played: (video: HTMLVideoElement) => play.mock.contexts.includes(video),
  };
};

/** Moves the clock forward, frame by frame. */
const wait = (ms: number) => act(() => void vi.advanceTimersByTime(ms));

/** Puts a recording at `seconds` and lets a frame draw it. */
const seek = (video: HTMLVideoElement, seconds: number) => {
  video.currentTime = seconds;
  wait(20);
};

test("recordings load only when they are near, then play one after another", () => {
  const { root, videos, shown, shape } = recordingsAt();
  expect(videos).toHaveLength(3);
  expect(videos.every((video) => !video.hasAttribute("src"))).toBe(true);

  scrollTo(root, true);
  expect(videos.map((video) => video.getAttribute("src"))).toEqual(["/videos/rules.mp4", "/videos/earned.mp4", "/videos/unlock.mp4"]);
  expect(shown()).toBe(0);
  expect(play).toHaveBeenCalledTimes(1);
  expect(videos.map((video) => video.getAttribute("aria-hidden"))).toEqual(["false", "true", "true"]);

  fireEvent.ended(videos[0]);
  expect(shown()).toBe(1);
  fireEvent.ended(videos[1]);
  expect(shape()).toBe("away");
  wait(1720);
  expect(shown()).toBe(2);
  fireEvent.ended(videos[2]);
  expect(shown()).toBe(0);
  expect(shape()).toBe("window");
});

test("visitors can pick a recording and pause it", () => {
  const { root, videos } = recordingsAt();
  scrollTo(root, true);
  const earned = screen.getByRole("button", { name: /Earn minutes/ });
  fireEvent.click(earned);
  expect(earned.getAttribute("aria-pressed")).toBe("true");
  expect(videos[1].dataset.shown).toBe("true");

  play.mockClear();
  pause.mockClear();
  fireEvent.click(screen.getByRole("button", { name: "Pause recording" }));
  expect(pause).toHaveBeenCalled();
  expect(play).not.toHaveBeenCalled();
  fireEvent.click(screen.getByRole("button", { name: "Play recording" }));
  expect(play).toHaveBeenCalledTimes(1);
});

test("Ask the AI opens Discord first, then the block covers the desktop", () => {
  const { root, videos, shown, shape, played } = recordingsAt();
  scrollTo(root, true);
  fireEvent.click(screen.getByRole("button", { name: /Ask the AI/ }));
  wait(1719);
  expect(played(videos[2])).toBe(false);
  expect(videos[2].dataset.shown).toBe("false");
  expect(shown()).toBe(0);
  expect(shape()).toBe("away");

  wait(1);
  expect(played(videos[2])).toBe(true);
  expect(shown()).toBe(2);
  expect(shape()).toBe("cover");
});

test("the block covers the desktop until the AI agrees, then becomes a small window", () => {
  const { root, videos, shape } = recordingsAt();
  scrollTo(root, true);
  fireEvent.click(screen.getByRole("button", { name: /Ask the AI/ }));
  wait(1720);
  seek(videos[2], 14.5);
  expect(shape()).toBe("cover");
  seek(videos[2], 14.55);
  expect(shape()).toBe("small");
});

test("picking Ask the AI again keeps the recording's own edge colour around it", () => {
  const { root, videos, shape } = recordingsAt();
  const view = root.querySelector<HTMLElement>(".recordings-view")!;
  scrollTo(root, true);
  fireEvent.click(screen.getByRole("button", { name: /Ask the AI/ }));
  wait(1720);
  seek(videos[2], 3);
  expect(view.style.backgroundColor).toBe("rgb(8, 8, 8)");
  fireEvent.click(screen.getByRole("button", { name: /Ask the AI/ }));
  expect(shape()).toBe("away");
  expect(videos[2].dataset.shown).toBe("true");
  expect(view.style.backgroundColor).toBe("rgb(17, 17, 19)");
  wait(1000);
  expect(view.style.backgroundColor).toBe("rgb(17, 17, 19)");
});

test("pausing or scrolling away during the intro runs it again from its start", () => {
  const { root, videos, shape, played } = recordingsAt();
  scrollTo(root, true);
  fireEvent.click(screen.getByRole("button", { name: /Ask the AI/ }));
  wait(1000);
  fireEvent.click(screen.getByRole("button", { name: "Pause recording" }));
  wait(2000);
  expect(shape()).toBe("away");
  fireEvent.click(screen.getByRole("button", { name: "Play recording" }));
  wait(1000);
  expect(shape()).toBe("away");
  wait(720);
  expect(shape()).toBe("cover");

  fireEvent.click(screen.getByRole("button", { name: /Ask the AI/ }));
  wait(1000);
  scrollTo(root, false);
  wait(2000);
  expect(shape()).toBe("away");
  play.mockClear();
  scrollTo(root, true);
  wait(1000);
  expect(played(videos[2])).toBe(false);
  wait(720);
  expect(shape()).toBe("cover");
  expect(played(videos[2])).toBe(true);
});

test("once the recording runs, pausing keeps its place", () => {
  const { root, videos, shape } = recordingsAt();
  scrollTo(root, true);
  fireEvent.click(screen.getByRole("button", { name: /Ask the AI/ }));
  wait(1720);
  seek(videos[2], 6);
  fireEvent.click(screen.getByRole("button", { name: "Pause recording" }));
  fireEvent.click(screen.getByRole("button", { name: "Play recording" }));
  expect(shape()).toBe("cover");
  expect(videos[2].currentTime).toBe(6);
});

test("picking an item while paused plays it from its beginning", () => {
  const { root, videos, played } = recordingsAt();
  scrollTo(root, true);
  seek(videos[0], 5);
  fireEvent.click(screen.getByRole("button", { name: "Pause recording" }));
  play.mockClear();
  fireEvent.click(screen.getByRole("button", { name: /Set a rule/ }));
  expect(videos[0].currentTime).toBe(0);
  expect(played(videos[0])).toBe(true);
  expect(screen.getByRole("button", { name: "Pause recording" })).toBeTruthy();
});

test("with reduced motion nothing plays by itself and there is no intro", () => {
  vi.stubGlobal("matchMedia", vi.fn().mockReturnValue({ matches: true, addEventListener: vi.fn(), removeEventListener: vi.fn() }));
  const { root, videos, shown, shape, played } = recordingsAt();
  scrollTo(root, true);
  wait(3000);
  expect(play).not.toHaveBeenCalled();
  expect(screen.getByRole("button", { name: "Play recording" })).toBeTruthy();

  fireEvent.click(screen.getByRole("button", { name: /Ask the AI/ }));
  expect(shape()).toBe("cover");
  expect(shown()).toBe(2);
  expect(played(videos[2])).toBe(true);
});

test("the taskbar clock follows the recordings and shows the visitor's date", () => {
  const { root, videos, time, date } = recordingsAt();
  scrollTo(root, true);
  expect(time()).toBe("9:40 AM");
  expect(date()).toBe("12/23/2026");
  fireEvent.click(screen.getByRole("button", { name: /Earn minutes/ }));
  expect(time()).toBe("9:41 AM");
  seek(videos[1], 20.5);
  expect(time()).toBe("10:06 AM");
  fireEvent.click(screen.getByRole("button", { name: /Ask the AI/ }));
  wait(1720);
  seek(videos[2], 8);
  expect(time()).toBe("10:06 AM");
  seek(videos[2], 14.55);
  expect(time()).toBe("10:07 AM");
});

test("the prerendered recordings carry no date", () => {
  const html = renderToString(<AppRecordings />);
  expect(html).toContain("9:40 AM");
  expect(html).not.toMatch(/\d+\/\d+\/\d{4}/);
});

test("one shared budget runs out, shuts every app and starts over", () => {
  let budget = fullBudget;
  const seen = [budget.left];
  while (budget.left > 0) {
    budget = nextBudget(budget);
    expect(budget.using).toBeLessThan(socialServices.length);
    seen.push(budget.left);
  }
  expect(seen[0]).toBe(dailyBudget);
  expect(seen).toEqual([...seen].sort((a, b) => b - a));
  budget = nextBudget(budget);
  expect(budget).toMatchObject({ left: 0, spent: true, using: null });
  expect(nextBudget(budget)).toEqual(fullBudget);
});

test("the budget only runs while visitors can see it", () => {
  vi.useFakeTimers();
  const { container } = render(<BudgetWall />);
  const wall = container.firstElementChild!;
  act(() => void vi.advanceTimersByTime(5000));
  expect(screen.getByText("30 min left today")).toBeTruthy();
  scrollTo(wall, true);
  act(() => void vi.advanceTimersByTime(900));
  expect(screen.getByText("26 min left today")).toBeTruthy();
  scrollTo(wall, false);
  act(() => void vi.advanceTimersByTime(5000));
  expect(screen.getByText("26 min left today")).toBeTruthy();
});

test("tally strokes are drawn one at a time", () => {
  expect(strokeFill(0, 0)).toBe(0);
  expect(strokeFill(-1, 0)).toBe(0);
  expect(strokeFill(0.5, 11)).toBe(1);
  expect(strokeFill(0.5, 12)).toBe(0.5);
  expect(strokeFill(0.5, 13)).toBe(0);
  expect(strokeFill(1, 24)).toBe(1);
});

test("the wall shows the app's 21 social media services, each with its logo", () => {
  expect(socialServices).toHaveLength(21);
  expect(new Set(socialServices.map(({ name }) => name)).size).toBe(21);
  const sprite = readFileSync("public/logos/services.svg", "utf8");
  for (const service of [youtube, ...socialServices]) {
    if (service.logo === false) continue;
    expect(sprite).toContain(`<symbol id="${logoHref(service).split("#")[1]}"`);
  }
});

test("the download pill shows only between the demo and the download section", () => {
  const { container } = render(
    <DemoAppProvider>
      <div data-demo-end="" />
      <section id="download" />
      <DownloadPill />
    </DemoAppProvider>,
  );
  const pill = container.querySelector<HTMLElement>(".download-pill")!;
  const demoEnd = container.querySelector("[data-demo-end]")!;
  const download = container.querySelector("#download")!;
  const shown = () => pill.dataset.shown === "true" && !pill.hasAttribute("inert");

  expect(shown()).toBe(false);
  scrollTo(demoEnd, true);
  expect(shown()).toBe(true);
  scrollTo(download, true);
  expect(shown()).toBe(false);
  scrollTo(download, false);
  expect(shown()).toBe(true);
  scrollTo(demoEnd, false);
  expect(shown()).toBe(false);
});
