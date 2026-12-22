import { readFileSync } from "node:fs";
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
  HTMLMediaElement.prototype.play = play;
  HTMLMediaElement.prototype.pause = pause;
});

afterEach(() => {
  cleanup();
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

test("recordings load only when they are near, then play one after another", () => {
  const { container } = render(<AppRecordings />);
  const root = container.firstElementChild!;
  const videos = [...container.querySelectorAll("video")];
  const shown = () => videos.findIndex((video) => video.dataset.shown === "true");
  expect(videos).toHaveLength(3);
  expect(videos.every((video) => !video.hasAttribute("src"))).toBe(true);

  scrollTo(root, true);
  expect(videos.map((video) => video.getAttribute("src"))).toEqual(["/videos/unlock.mp4", "/videos/earned.mp4", "/videos/rules.mp4"]);
  expect(shown()).toBe(0);
  expect(play).toHaveBeenCalledTimes(1);

  fireEvent.ended(videos[0]);
  expect(shown()).toBe(1);
  fireEvent.ended(videos[1]);
  fireEvent.ended(videos[2]);
  expect(shown()).toBe(0);
});

test("visitors can pick a recording and pause it", () => {
  const { container } = render(<AppRecordings />);
  scrollTo(container.firstElementChild!, true);
  const rule = screen.getByRole("button", { name: /Set a rule/ });
  fireEvent.click(rule);
  expect(rule.getAttribute("aria-pressed")).toBe("true");
  expect(container.querySelector<HTMLVideoElement>("video[data-shown='true']")!.getAttribute("src")).toBe("/videos/rules.mp4");

  play.mockClear();
  pause.mockClear();
  fireEvent.click(screen.getByRole("button", { name: "Pause recording" }));
  expect(pause).toHaveBeenCalled();
  expect(play).not.toHaveBeenCalled();
  fireEvent.click(screen.getByRole("button", { name: "Play recording" }));
  expect(play).toHaveBeenCalledTimes(1);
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
