import { act, cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, beforeEach, expect, test, vi } from "vitest";
import { DemoAppProvider } from "@/components/demo-app";
import { DesktopScene } from "@/components/desktop-scene";
import { FaqAccordion } from "@/components/faq-accordion";
import { activityItems, blockedSites, blockFor, durationText, earnedMinutes, lockHoursAt, timeLabel } from "@/lib/demo";

const stubMotion = (reduced: boolean) =>
  vi.stubGlobal(
    "matchMedia",
    vi.fn().mockReturnValue({
      matches: reduced,
      addEventListener: vi.fn(),
      removeEventListener: vi.fn(),
    }),
  );

const renderScene = () =>
  render(
    <DemoAppProvider>
      <DesktopScene />
    </DemoAppProvider>,
  );

const wait = (ms: number) => act(() => void vi.advanceTimersByTime(ms));
const reason = () => (screen.getByLabelText("Why do you need it?") as HTMLInputElement).value;

beforeEach(() => stubMotion(true));

afterEach(() => {
  cleanup();
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

test("earnedMinutes converts focused time at 5:1 and clamps non-positive values", () => {
  expect(earnedMinutes(0)).toBe(0);
  expect(earnedMinutes(-15)).toBe(0);
  expect(earnedMinutes(15)).toBe(3);
  expect(earnedMinutes(25)).toBe(5);
  expect(earnedMinutes(50)).toBe(10);
  expect(earnedMinutes(90)).toBe(18);
  expect(earnedMinutes(120)).toBe(24);
});

test("FaqAccordion expands and collapses questions", () => {
  render(
    <FaqAccordion
      items={[
        { q: "First question?", a: "First answer." },
        { q: "Second question?", a: "Second answer." },
      ]}
    />,
  );
  const first = screen.getByRole("button", { name: "First question?" });
  const second = screen.getByRole("button", { name: "Second question?" });
  expect(first.getAttribute("aria-expanded")).toBe("true");
  expect(second.getAttribute("aria-expanded")).toBe("false");

  fireEvent.click(second);
  expect(first.getAttribute("aria-expanded")).toBe("false");
  expect(second.getAttribute("aria-expanded")).toBe("true");

  fireEvent.click(second);
  expect(second.getAttribute("aria-expanded")).toBe("false");
});

test("DesktopScene lets visitors try the session and rules in one place", () => {
  renderScene();
  expect(screen.getByRole("region", { name: "Try Grindset" })).toBeTruthy();
  expect(screen.getByRole("timer").textContent).toBe("18:00");

  fireEvent.click(screen.getByRole("button", { name: "End session" }));
  expect(screen.getByText("Strict mode is on. This session can’t end early.")).toBeTruthy();

  fireEvent.click(screen.getByRole("tab", { name: "Rules" }));
  expect(screen.getByRole("img", { name: "Extension badge showing 3 earned minutes" })).toBeTruthy();
  fireEvent.click(screen.getByRole("switch", { name: "Strict mode" }));
  fireEvent.click(screen.getByRole("switch", { name: "Earned time" }));
  expect(screen.queryByLabelText(/Extension badge/)).toBeNull();
  fireEvent.click(screen.getByRole("tab", { name: "Focus" }));
  expect(screen.queryByText("Strict mode is on. This session can’t end early.")).toBeNull();
  fireEvent.click(screen.getByRole("button", { name: "End session" }));

  fireEvent.click(screen.getByRole("button", { name: "50 min" }));
  expect(screen.getByRole("timer").textContent).toBe("50:00");
  fireEvent.click(screen.getByRole("button", { name: "Lock in" }));
  expect(screen.getByRole("button", { name: "End session" })).toBeTruthy();
  expect(screen.getByText("50 min left", { exact: false })).toBeTruthy();
});

test("an urge is denied and a real need opens the door, then it shuts again", () => {
  vi.useFakeTimers();
  renderScene();
  fireEvent.click(screen.getByRole("tab", { name: "Reddit" }));
  expect(screen.getByText(/Not now,\s+Reddit\./)).toBeTruthy();
  expect(reason()).toBe("");

  fireEvent.click(screen.getByRole("button", { name: "One quick scroll" }));
  expect(reason()).toBe("One quick scroll, I’ll be fast");
  expect(screen.getByText("Denied.")).toBeTruthy();
  expect(screen.getByText("Denied. A quick scroll is how the hour goes. Stay with it.")).toBeTruthy();

  const need = () => fireEvent.click(screen.getByRole("button", { name: "Fix a Python error" }));
  need();
  expect(screen.getByText("Denied.")).toBeTruthy();
  wait(2300);
  need();
  expect(reason()).toBe("I need the thread that fixes my Python error");
  expect(screen.queryByText("Denied.")).toBeNull();
  expect(screen.getByText(/Open for\s+10 min\./)).toBeTruthy();
  expect(screen.getByText(/^Until .+\. Okay, 10 minutes for that thread\.$/)).toBeTruthy();
  wait(1350);
  expect(screen.getByText("09:59 left")).toBeTruthy();
  wait(4600 + 760);
  expect(screen.getByText(/Not now,\s+Reddit\./)).toBeTruthy();
  expect(reason()).toBe("");
});

test("the door plays by itself in view until a visitor takes over", () => {
  vi.useFakeTimers();
  stubMotion(false);
  let seen: (entries: { isIntersecting: boolean }[]) => void = () => {};
  vi.stubGlobal(
    "IntersectionObserver",
    class {
      constructor(callback: typeof seen) {
        seen = callback;
      }
      observe() {}
      disconnect() {}
    },
  );
  renderScene();
  wait(5000);
  expect(reason()).toBe("");

  act(() => seen([{ isIntersecting: true }]));
  wait(1500 + 28 * 7);
  expect(reason()).toBe("Just 10");
  wait(3500);
  expect(screen.getByText("Denied.")).toBeTruthy();
  expect(screen.getByText("Denied.").closest("[role='status']")).toBeNull();

  act(() => seen([{ isIntersecting: false }]));
  expect(reason()).toBe("");

  act(() => seen([{ isIntersecting: true }]));
  fireEvent.click(screen.getByRole("tab", { name: "X" }));
  wait(30_000);
  expect(reason()).toBe("");
  expect(screen.getByText(/Not now,\s+X\./)).toBeTruthy();
});

test("blocks are worded like the extension's block page", () => {
  const [youtube, x, reddit] = blockedSites;
  const now = new Date(2026, 11, 22, 10, 7);
  const end = new Date(2026, 11, 22, 10, 25);
  const session = { left: 18 * 60, done: 0.28, end };
  const limit = { label: "Daily limit reached", detail: "Opens again tomorrow", done: 1 };
  expect(blockFor(youtube, session, now)).toEqual({
    label: "Focus session",
    detail: `18 min left · ends ${timeLabel(end)}`,
    done: 0.28,
  });
  expect(blockFor(youtube, { ...session, end: null }, null).detail).toBe("18 min left");
  expect(blockFor(youtube, null, now)).toEqual(limit);
  expect(blockFor(x, session, now)).toEqual(limit);
  expect(blockFor(reddit, session, null)).toMatchObject({ label: "Lock hours", detail: "" });

  const noon = new Date(2026, 11, 22, 12, 0);
  expect(blockFor(reddit, session, now)).toEqual(lockHoursAt(now));
  expect(lockHoursAt(now).detail).toBe(`1 hr 53 min left · ends ${timeLabel(noon)}`);
  expect(lockHoursAt(now).done).toBeCloseTo(67 / 180);
  expect(lockHoursAt(noon).detail).toContain("2 hr left");
});

test("durationText and activityItems format and rank the activity list", () => {
  expect(durationText(0)).toBe("0 min");
  expect(durationText(45)).toBe("45 min");
  expect(durationText(60)).toBe("1 hr");
  expect(durationText(123)).toBe("2 hr 3 min");
  const today = activityItems("today");
  expect(today.map((item) => item.name)).toEqual(["Visual Studio Code", "YouTube", "Spotify", "Discord", "Reddit"]);
  const week = activityItems("week");
  expect(week.every((item, i) => i === 0 || week[i - 1].minutes >= item.minutes)).toBe(true);
  expect(week.find((item) => item.id === "youtube")!.minutes).toBeGreaterThan(today.find((item) => item.id === "youtube")!.minutes);
});

test("DesktopScene Activity tab switches range and Limit jumps to Rules", () => {
  renderScene();
  fireEvent.click(screen.getByRole("tab", { name: "Activity" }));
  expect(screen.getByText("2 hr 3 min")).toBeTruthy();
  expect(screen.getByText("Unlocked once today: a lecture video.")).toBeTruthy();
  fireEvent.click(screen.getByRole("button", { name: "This week" }));
  expect(screen.getByText("Unlocked 4 times this week.")).toBeTruthy();
  fireEvent.click(screen.getByRole("button", { name: "Limit YouTube" }));
  expect(screen.getByRole("switch", { name: "Strict mode" })).toBeTruthy();
});

test("DesktopScene Devices tab removes another device only after confirming", () => {
  renderScene();
  fireEvent.click(screen.getByRole("tab", { name: "Devices" }));
  expect(screen.getByText("Work laptop")).toBeTruthy();
  fireEvent.click(screen.getByRole("button", { name: "Remove Work laptop from account" }));
  fireEvent.click(screen.getByRole("button", { name: "Cancel" }));
  expect(screen.getByText("Work laptop")).toBeTruthy();
  fireEvent.click(screen.getByRole("button", { name: "Remove Work laptop from account" }));
  fireEvent.click(screen.getByRole("button", { name: "Remove" }));
  expect(screen.queryByText("Work laptop")).toBeNull();
  expect(screen.getByText("No other devices connected")).toBeTruthy();
});
