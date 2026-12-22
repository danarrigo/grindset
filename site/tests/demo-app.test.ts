import { afterEach, beforeEach, expect, test, vi } from "vitest";
import { createDemoApp, focusedToday, sessionDone } from "@/lib/demo-app";

let time = 0;
const advance = (seconds: number) => {
  time += seconds * 1000;
  vi.advanceTimersByTime(seconds * 1000);
};
const stubMotion = (reduced: boolean) => vi.stubGlobal("matchMedia", vi.fn().mockReturnValue({ matches: reduced }));

beforeEach(() => {
  time = 10_000_000;
  vi.useFakeTimers();
  stubMotion(false);
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

const createApp = () => createDemoApp(() => time);

test("the demo starts mid-session and counts down only while something shows it", () => {
  const app = createApp();
  expect(app.get()).toBe(app.getInitial());
  expect(app.get()).toMatchObject({ seconds: 18 * 60, tab: "Focus" });
  expect(sessionDone(app.get())).toBeCloseTo(0.28);
  expect(focusedToday(app.get())).toBe(15);

  const listener = vi.fn();
  const stop = app.subscribe(listener);
  advance(61);
  expect(app.get().seconds).toBe(17 * 60 - 1);
  expect(focusedToday(app.get())).toBe(16);
  expect(listener).toHaveBeenCalled();

  stop();
  listener.mockClear();
  advance(5);
  expect(listener).not.toHaveBeenCalled();
  expect(vi.getTimerCount()).toBe(0);
});

test("a finished session starts over instead of stopping at zero", () => {
  const app = createApp();
  app.subscribe(() => {});
  advance(18 * 60 + 2);
  expect(app.get().session).not.toBeNull();
  expect(app.get().seconds).toBeGreaterThan(24 * 60);
  expect(focusedToday(app.get())).toBe(8 + 25);
});

test("ending a session keeps its focused minutes, and a new one runs for the picked length", () => {
  const app = createApp();
  app.end();
  expect(app.get()).toMatchObject({ session: null, focusedBefore: 15, seconds: 25 * 60 });
  expect(sessionDone(app.get())).toBe(0);
  expect(app.read()).toEqual({ left: 25 * 60, done: 0, running: false });

  app.pick(50);
  expect(app.get().seconds).toBe(50 * 60);
  app.start();
  time += 5 * 60_000;
  expect(app.read()).toEqual({ left: 45 * 60, done: 0.1, running: true });
});

test("the clock holds still with reduced motion", () => {
  stubMotion(true);
  const app = createApp();
  app.subscribe(() => {});
  advance(90);
  expect(app.get().seconds).toBe(18 * 60);
});
