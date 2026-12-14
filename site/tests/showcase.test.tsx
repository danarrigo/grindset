import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, beforeEach, expect, test, vi } from "vitest";
import { AiGateStage } from "@/components/ai-gate-stage";
import { BrowserStage } from "@/components/browser-stage";
import { DesktopScene } from "@/components/desktop-scene";
import { EarnedTimeStage } from "@/components/earned-time-stage";
import { FaqAccordion } from "@/components/faq-accordion";
import { RulesStage } from "@/components/rules-stage";
import { activityItems, durationText, earnedMinutes, evaluateUnlockPreview, revealScript } from "@/lib/demo";

beforeEach(() => {
  vi.stubGlobal(
    "matchMedia",
    vi.fn().mockReturnValue({
      matches: true,
      addEventListener: vi.fn(),
      removeEventListener: vi.fn(),
    }),
  );
});

afterEach(() => {
  cleanup();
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

test("evaluateUnlockPreview denies empty, short, and urge reasons while allowing concrete needs", () => {
  expect(evaluateUnlockPreview("   ").allow).toBe(false);
  expect(evaluateUnlockPreview("please").allow).toBe(false);
  expect(evaluateUnlockPreview("Just 5 minutes of YouTube, I deserve it.").allow).toBe(false);
  expect(evaluateUnlockPreview("I'm bored and want a quick scroll of memes").allow).toBe(false);

  const lecture = evaluateUnlockPreview("I need the lecture video for today's problem set.");
  expect(lecture.allow).toBe(true);
  expect(lecture.verdict).toBe("Allowed · 25 min");

  const customWork = evaluateUnlockPreview("Need to check the API documentation for my pull request");
  expect(customWork.allow).toBe(true);
  expect(customWork.verdict).toBe("Allowed · 15 min");

  const quickCheck = evaluateUnlockPreview("Need my 2FA verification code for the bank login");
  expect(quickCheck.allow).toBe(true);
  expect(quickCheck.verdict).toBe("Allowed · 5 min");
});

test("AiGateStage switches presets and evaluates custom excuses", () => {
  render(<AiGateStage />);
  expect(screen.getByText("Denied")).toBeTruthy();

  fireEvent.click(screen.getByRole("tab", { name: "Lecture" }));
  expect(screen.getByText("Allowed · 25 min")).toBeTruthy();

  const input = screen.getByLabelText("Explain why you need to unlock");
  fireEvent.change(input, { target: { value: "Just want to scroll funny shorts for a break" } });
  fireEvent.click(screen.getByRole("button", { name: "Ask AI" }));
  expect(screen.getByText("Denied")).toBeTruthy();

  fireEvent.change(input, { target: { value: "I need to watch the class lecture for tomorrow's exam" } });
  fireEvent.click(screen.getByRole("button", { name: "Ask AI" }));
  expect(screen.getByText("Allowed · 15 min")).toBeTruthy();
});

test("EarnedTimeStage updates focused readout and tray badge when duration changes", () => {
  render(<EarnedTimeStage />);
  expect(screen.getByText("50 min")).toBeTruthy();
  expect(screen.getByText("+10 min")).toBeTruthy();

  fireEvent.click(screen.getByRole("tab", { name: "90m" }));
  expect(screen.getByText("90 min")).toBeTruthy();
  expect(screen.getByText("+18 min")).toBeTruthy();
  expect(screen.getByLabelText("Tray and extension badge showing 18 minutes left")).toBeTruthy();
});

test("RulesStage toggles Strict mode and Earned time switches", () => {
  render(<RulesStage />);
  const strict = screen.getByRole("switch", { name: "Strict mode" });
  expect(strict.getAttribute("aria-checked")).toBe("true");

  fireEvent.click(strict);
  expect(strict.getAttribute("aria-checked")).toBe("false");
  expect(screen.getByText("Sessions can still be ended early.")).toBeTruthy();

  const earned = screen.getByRole("switch", { name: "Earned time" });
  expect(earned.getAttribute("aria-checked")).toBe("true");
  fireEvent.click(earned);
  expect(earned.getAttribute("aria-checked")).toBe("false");
});

test("BrowserStage switches blocked domain preview", () => {
  render(<BrowserStage />);
  expect(screen.getByText("youtube.com stays shut.")).toBeTruthy();

  fireEvent.click(screen.getByRole("tab", { name: "Reddit" }));
  expect(screen.getByText("reddit.com stays shut.")).toBeTruthy();
  expect(screen.getByText("Opens at 12:00 PM")).toBeTruthy();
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
  render(<DesktopScene />);
  expect(screen.getByRole("region", { name: "Try Grindset" })).toBeTruthy();
  expect(screen.getByText("18:00")).toBeTruthy();

  fireEvent.click(screen.getByRole("button", { name: "End session" }));
  expect(screen.getByText("Strict mode is on. This session can’t end early.").className).toContain("opacity-100");

  fireEvent.click(screen.getByRole("tab", { name: "Rules" }));
  fireEvent.click(screen.getByRole("switch", { name: "Strict mode" }));
  fireEvent.click(screen.getByRole("switch", { name: "Earned time" }));
  expect(screen.queryByLabelText(/Extension badge/)).toBeNull();
  fireEvent.click(screen.getByRole("tab", { name: "Focus" }));
  fireEvent.click(screen.getByRole("button", { name: "End session" }));
  expect(screen.getByRole("button", { name: "Lock in" })).toBeTruthy();
});

test("the scene's AI ask fills in a scripted excuse whatever the visitor types, then answers", () => {
  render(<DesktopScene />);
  fireEvent.click(screen.getByRole("tab", { name: "Reddit" }));
  expect(screen.getByText("reddit.com stays shut.")).toBeTruthy();
  fireEvent.click(screen.getByRole("button", { name: "Ask AI for a few minutes" }));

  const input = () => screen.getByLabelText("Explain why you need to unlock") as HTMLInputElement;
  const askButton = () => screen.getByRole("button", { name: "Ask AI" }) as HTMLButtonElement;
  fireEvent.change(input(), { target: { value: "qwe" } });
  expect(input().value).toBe("One");
  expect(askButton().disabled).toBe(true);

  fireEvent.change(input(), { target: { value: "x".repeat(200) } });
  expect(input().value).toBe("One quick scroll, I’ll be fast");
  fireEvent.click(askButton());
  expect(screen.getByText("Denied.")).toBeTruthy();
  expect(screen.getByText("A quick scroll is how the hour goes. Stay with it.")).toBeTruthy();

  fireEvent.click(screen.getByRole("button", { name: "Try again" }));
  expect(input().value).toBe("");
  fireEvent.change(input(), { target: { value: "x".repeat(200) } });
  expect(input().value).toBe("I need the thread that fixes my Python error");
  fireEvent.click(askButton());
  expect(screen.getByText("Allowed · 10 min.")).toBeTruthy();
  expect(screen.getByText("Okay, 10 minutes for that thread.")).toBeTruthy();

  fireEvent.click(screen.getByRole("tab", { name: "YouTube" }));
  fireEvent.click(screen.getByRole("button", { name: "Ask AI for a few minutes" }));
  expect(input().value).toBe("");
  fireEvent.change(input(), { target: { value: "abcd" } });
  expect(input().value).toBe("Just");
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
  render(<DesktopScene />);
  fireEvent.click(screen.getByRole("tab", { name: "Activity" }));
  expect(screen.getByText("2 hr 3 min")).toBeTruthy();
  expect(screen.getByText("Unlocked once today: a lecture video.")).toBeTruthy();
  fireEvent.click(screen.getByRole("button", { name: "This week" }));
  expect(screen.getByText("Unlocked 4 times this week.")).toBeTruthy();
  fireEvent.click(screen.getByRole("button", { name: "Limit YouTube" }));
  expect(screen.getByRole("switch", { name: "Strict mode" })).toBeTruthy();
});

test("DesktopScene Devices tab removes another device only after confirming", () => {
  render(<DesktopScene />);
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

test("revealScript shows only as much of the script as was typed", () => {
  expect(revealScript("Hello", 0)).toBe("");
  expect(revealScript("Hello", 3)).toBe("Hel");
  expect(revealScript("Hello", 99)).toBe("Hello");
  expect(revealScript("Hello", -2)).toBe("");
});
