"use client";

import { type FormEvent, useEffect, useRef, useState } from "react";
import {
  activityItems,
  type ActivityRange,
  blockedSitePreviews,
  durationText,
  earnedMinutes,
  otherDevices,
  revealScript,
  type ScriptedAsk,
  scriptedAsks,
} from "@/lib/demo";
import { clock } from "@/lib/timer";

const durations = [15, 25, 50, 90] as const;

function GMark({ className = "" }: { className?: string }) {
  return (
    <svg className={className} viewBox="0 0 32 32" aria-hidden="true">
      <rect width="32" height="32" rx="7.2" fill="#1c1c1e" />
      <g fill="#fff">
        <rect x="8" y="7" width="16" height="4" />
        <rect x="8" y="7" width="4" height="18" />
        <rect x="8" y="21" width="16" height="4" />
        <rect x="20" y="15" width="4" height="10" />
      </g>
      <rect x="15" y="15" width="9" height="4" fill="#30d158" />
    </svg>
  );
}

function WindowControls() {
  return (
    <span aria-hidden="true" className="flex items-center gap-[calc(var(--u)*4.5)] text-faint">
      <svg className="size-[calc(var(--u)*3)]" viewBox="0 0 12 12">
        <path d="M2 6h8" stroke="currentColor" strokeWidth="1.2" />
      </svg>
      <svg className="size-[calc(var(--u)*3)]" viewBox="0 0 12 12">
        <rect x="2.5" y="2.5" width="7" height="7" rx="1" fill="none" stroke="currentColor" strokeWidth="1.2" />
      </svg>
      <svg className="size-[calc(var(--u)*3)]" viewBox="0 0 12 12">
        <path d="m2.5 2.5 7 7m0-7-7 7" stroke="currentColor" strokeWidth="1.2" />
      </svg>
    </span>
  );
}

const tabIcons = {
  Focus: (
    <>
      <circle cx="12" cy="12" r="8.5" fill="none" stroke="currentColor" strokeWidth="1.8" />
      <path d="M12 3.5a8.5 8.5 0 0 1 0 17Z" fill="currentColor" />
    </>
  ),
  Activity: <path d="M6 19V11M12 19V6M18 19v-5" stroke="currentColor" strokeWidth="2.4" strokeLinecap="round" />,
  Rules: (
    <path
      d="M12 3.5 5.5 6v5c0 4.2 2.8 7.8 6.5 9 3.7-1.2 6.5-4.8 6.5-9V6L12 3.5Z"
      fill="none"
      stroke="currentColor"
      strokeWidth="1.8"
      strokeLinejoin="round"
    />
  ),
  Devices: (
    <>
      <rect x="3" y="5.5" width="13" height="9.5" rx="1.5" fill="none" stroke="currentColor" strokeWidth="1.8" />
      <path d="M1.5 18h13" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" />
      <rect x="17" y="9" width="5" height="9.5" rx="1.2" fill="none" stroke="currentColor" strokeWidth="1.8" />
    </>
  ),
  Settings: (
    <>
      <circle cx="12" cy="12" r="3.2" fill="none" stroke="currentColor" strokeWidth="1.8" />
      <path
        d="M12 3v2.5M12 18.5V21M3 12h2.5M18.5 12H21M5.6 5.6l1.8 1.8M16.6 16.6l1.8 1.8M5.6 18.4l1.8-1.8M16.6 7.4l1.8-1.8"
        stroke="currentColor"
        strokeWidth="1.8"
        strokeLinecap="round"
      />
    </>
  ),
} as const;

type Session = { minutes: number; startedAt: number } | null;

function useNow(running: boolean) {
  const [now, setNow] = useState(0);
  useEffect(() => {
    setNow(performance.now());
    if (!running) return;
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
    const id = window.setInterval(() => setNow(performance.now()), 250);
    return () => window.clearInterval(id);
  }, [running]);
  return now;
}

function Switch({ on, label, onChange }: { on: boolean; label: string; onChange: () => void }) {
  return (
    <button
      type="button"
      role="switch"
      aria-checked={on}
      aria-label={label}
      data-on={on ? "true" : "false"}
      onClick={onChange}
      className="switch-track shrink-0 cursor-pointer"
    >
      <span className="switch-thumb" />
    </button>
  );
}

function ActivityPage({ focusedToday, onLimit }: { focusedToday: number; onLimit: () => void }) {
  const [range, setRange] = useState<ActivityRange>("today");
  const items = activityItems(range);
  const screen = items.reduce((sum, item) => sum + item.minutes, 0);
  const focused = range === "today" ? focusedToday : focusedToday + 9 * 60 + 40;
  const longest = Math.max(...items.map((item) => item.minutes));

  return (
    <div className="pb-[calc(var(--u)*4)]">
      <div className="mt-[calc(var(--u)*3)] flex items-center justify-between gap-[calc(var(--u)*2)]">
        <p className="text-[calc(var(--u)*6)] font-bold tracking-[-0.03em] text-ink">Activity</p>
        <div className="flex gap-[calc(var(--u)*1)]" role="group" aria-label="Activity range">
          {(["today", "week"] as const).map((value) => (
            <button
              key={value}
              type="button"
              aria-pressed={range === value}
              onClick={() => setRange(value)}
              className={`pressable cursor-pointer rounded-full px-[calc(var(--u)*2.6)] py-[calc(var(--u)*1.2)] text-[calc(var(--u)*2.8)] font-semibold ${
                range === value ? "bg-ink text-ground" : "text-ink ring-1 ring-line-strong"
              }`}
            >
              {value === "today" ? "Today" : "This week"}
            </button>
          ))}
        </div>
      </div>
      <div className="mt-[calc(var(--u)*4)] grid grid-cols-2 gap-[calc(var(--u)*3)]">
        {[
          ["Screen time", screen],
          ["Focused", focused],
        ].map(([label, minutes]) => (
          <div key={label}>
            <p className="text-[calc(var(--u)*3)] text-muted">{label}</p>
            <p className="text-[calc(var(--u)*5.4)] font-bold tracking-[-0.03em] tabular-nums text-ink">
              {durationText(minutes as number)}
            </p>
          </div>
        ))}
      </div>
      <p className="mt-[calc(var(--u)*2.4)] text-[calc(var(--u)*3)] text-muted">
        {range === "today" ? "Unlocked once today: a lecture video." : "Unlocked 4 times this week."}
      </p>
      <ul className="mt-[calc(var(--u)*3)] space-y-[calc(var(--u)*2.6)]">
        {items.map((item) => (
          <li key={item.id} className="flex items-center gap-[calc(var(--u)*2.4)]">
            {item.logo ? (
              <img src={item.logo} alt="" className="size-[calc(var(--u)*6)] shrink-0 rounded-[calc(var(--u)*1.4)]" />
            ) : (
              <span className="flex size-[calc(var(--u)*6)] shrink-0 items-center justify-center rounded-[calc(var(--u)*1.4)] bg-[#1f6feb] text-white">
                <svg className="size-[calc(var(--u)*3.6)]" viewBox="0 0 20 20" fill="none" aria-hidden="true">
                  <path d="m7 6-4 4 4 4m6-8 4 4-4 4" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" />
                </svg>
              </span>
            )}
            <div className="min-w-0 flex-1">
              <div className="flex items-baseline justify-between gap-[calc(var(--u)*2)] text-[calc(var(--u)*3.2)]">
                <span className="truncate font-semibold text-ink">{item.name}</span>
                <span className="shrink-0 tabular-nums text-muted">{durationText(item.minutes)}</span>
              </div>
              <div className="mt-[calc(var(--u)*1)] h-[calc(var(--u)*1)] bg-well">
                <div
                  className="h-full w-full origin-left bg-ink/40"
                  style={{ transform: `scaleX(${item.minutes / longest})` }}
                />
              </div>
            </div>
            {item.limitable ? (
              <button
                type="button"
                onClick={onLimit}
                aria-label={`Limit ${item.name}`}
                className="shrink-0 cursor-pointer text-[calc(var(--u)*2.8)] font-semibold text-go hover:underline"
              >
                Limit
              </button>
            ) : (
              <span className="w-[calc(var(--u)*6)] shrink-0" />
            )}
          </li>
        ))}
      </ul>
    </div>
  );
}

function DevicesPage() {
  const [devices, setDevices] = useState(otherDevices);
  const [confirming, setConfirming] = useState<string | null>(null);

  return (
    <div className="pb-[calc(var(--u)*4)]">
      <p className="mt-[calc(var(--u)*3)] text-[calc(var(--u)*6)] font-bold tracking-[-0.03em] text-ink">Devices</p>
      <p className="mt-[calc(var(--u)*1)] text-[calc(var(--u)*3)] text-muted">
        Confirmed usage only. Disconnected devices may have unsynced activity.
      </p>
      <div className="mt-[calc(var(--u)*4)] divide-y divide-line text-[calc(var(--u)*3.4)]">
        <div className="flex items-center justify-between gap-[calc(var(--u)*3)] py-[calc(var(--u)*3)]">
          <div>
            <p className="font-semibold text-ink">This device</p>
            <p className="text-[calc(var(--u)*3)] text-muted">Windows · Tracking on</p>
          </div>
          <span className="text-[calc(var(--u)*3)] font-semibold text-go">Now</span>
        </div>
        {devices.map((device) => (
          <div key={device.id} className="py-[calc(var(--u)*3)]">
            <div className="flex items-center justify-between gap-[calc(var(--u)*3)]">
              <div>
                <p className="font-semibold text-ink">{device.name}</p>
                <p className="text-[calc(var(--u)*3)] text-muted">{device.detail}</p>
                <p className="text-[calc(var(--u)*3)] text-muted">May have unsynced activity.</p>
              </div>
              <button
                type="button"
                aria-label={`Remove ${device.name} from account`}
                onClick={() => setConfirming(device.id)}
                className="shrink-0 cursor-pointer rounded-full px-[calc(var(--u)*2.4)] py-[calc(var(--u)*1.2)] text-[calc(var(--u)*2.8)] font-semibold text-ink ring-1 ring-line-strong hover:bg-well"
              >
                Remove
              </button>
            </div>
            {confirming === device.id && (
              <div role="alertdialog" aria-label={`Remove ${device.name}?`} className="mt-[calc(var(--u)*3)] rounded-[calc(var(--u)*2)] bg-well p-[calc(var(--u)*3)]">
                <p className="font-semibold text-ink">Remove {device.name}?</p>
                <p className="mt-[calc(var(--u)*0.8)] text-[calc(var(--u)*3)] text-muted">
                  It stops syncing. Usage it already sent stays.
                </p>
                <div className="mt-[calc(var(--u)*2.4)] flex justify-end gap-[calc(var(--u)*2)]">
                  <button
                    type="button"
                    onClick={() => setConfirming(null)}
                    className="cursor-pointer px-[calc(var(--u)*2)] text-[calc(var(--u)*3)] font-semibold text-muted hover:text-ink"
                  >
                    Cancel
                  </button>
                  <button
                    type="button"
                    onClick={() => {
                      setDevices((list) => list.filter((item) => item.id !== device.id));
                      setConfirming(null);
                    }}
                    className="pressable cursor-pointer rounded-full bg-stop px-[calc(var(--u)*3)] py-[calc(var(--u)*1.2)] text-[calc(var(--u)*3)] font-semibold text-white"
                  >
                    Remove
                  </button>
                </div>
              </div>
            )}
          </div>
        ))}
        {devices.length === 0 && (
          <div className="py-[calc(var(--u)*3)]">
            <p className="font-semibold text-ink">No other devices connected</p>
            <p className="text-[calc(var(--u)*3)] text-muted">Sign in and sync usage on your other device to see it here.</p>
          </div>
        )}
      </div>
    </div>
  );
}

function AppWindow({
  session,
  now,
  strict,
  earnedOn,
  focusedBefore,
  onStrict,
  onEarned,
  onStart,
  onEnd,
}: {
  session: Session;
  now: number;
  strict: boolean;
  earnedOn: boolean;
  focusedBefore: number;
  onStrict: () => void;
  onEarned: () => void;
  onStart: (minutes: number) => void;
  onEnd: () => void;
}) {
  const [tab, setTab] = useState<"Focus" | "Activity" | "Rules" | "Devices">("Focus");
  const [picked, setPicked] = useState<number>(25);
  const [refused, setRefused] = useState(false);

  const elapsed = session ? Math.max(0, (now - session.startedAt) / 1000) : 0;
  const total = session ? session.minutes * 60 : picked * 60;
  const remaining = session ? Math.max(0, total - elapsed) : total;
  const done = session ? Math.min(1, elapsed / total) : 0;
  const focused = focusedBefore + Math.floor(elapsed / 60);
  const earned = earnedMinutes(focused);

  function endSession() {
    if (strict) {
      setRefused(true);
      return;
    }
    setRefused(false);
    onEnd();
  }

  return (
    <div className="scene-window @container overflow-hidden rounded-[calc(var(--u)*2.4)] bg-[var(--app-ground)] [--u:1cqw]">
      <div className="flex items-center justify-between px-[calc(var(--u)*4)] py-[calc(var(--u)*2.6)] text-[calc(var(--u)*3)] text-muted">
        <span className="flex items-center gap-[calc(var(--u)*2)]">
          <GMark className="size-[calc(var(--u)*4)]" />
          Grindset
        </span>
        <WindowControls />
      </div>

      <div className="min-h-[calc(var(--u)*104)] px-[calc(var(--u)*6)] pt-[calc(var(--u)*3)]">
        {tab === "Focus" ? (
          <>
            <p className="mt-[calc(var(--u)*4)] text-[calc(var(--u)*24)] font-bold leading-[0.85] tracking-[-0.05em] tabular-nums text-ink">
              {clock(remaining)}
            </p>
            {session ? (
              <>
                <div className="mt-[calc(var(--u)*6)] h-[calc(var(--u)*2.4)] bg-well">
                  <div className="h-full w-full origin-left bg-go" style={{ transform: `scaleX(${done})` }} />
                </div>
                <div className="mt-[calc(var(--u)*3.5)] flex justify-between text-[calc(var(--u)*3.8)]">
                  <span className="font-semibold text-ink">Focus session</span>
                  <span className="text-muted">{Math.ceil(remaining / 60)} min left</span>
                </div>
              </>
            ) : (
              <div className="mt-[calc(var(--u)*6)] flex gap-[calc(var(--u)*2)]" role="group" aria-label="Session length">
                {durations.map((minutes) => (
                  <button
                    key={minutes}
                    type="button"
                    aria-pressed={picked === minutes}
                    onClick={() => setPicked(minutes)}
                    className={`pressable cursor-pointer rounded-full px-[calc(var(--u)*3.4)] py-[calc(var(--u)*2)] text-[calc(var(--u)*3.4)] font-semibold ${
                      picked === minutes ? "bg-ink text-ground" : "text-ink ring-1 ring-line-strong"
                    }`}
                  >
                    {minutes} min
                  </button>
                ))}
              </div>
            )}

            <div className="mt-[calc(var(--u)*9)] space-y-[calc(var(--u)*1.6)] text-[calc(var(--u)*3.6)] text-muted">
              {earnedOn && (
                <p>
                  <span className="font-semibold text-ink">Earned</span>{" "}
                  <span className="tabular-nums">
                    {earned} min · 1 for every 5 focused
                  </span>
                </p>
              )}
              <p>
                <span className="font-semibold text-ink">Today</span>{" "}
                <span className="tabular-nums">{focused} min focused</span>
              </p>
            </div>

            <div className="mt-[calc(var(--u)*6)] pb-[calc(var(--u)*5)] text-center">
              {session ? (
                <button
                  type="button"
                  onClick={endSession}
                  className="cursor-pointer text-[calc(var(--u)*3.8)] font-medium text-muted hover:text-ink"
                >
                  End session
                </button>
              ) : (
                <button
                  type="button"
                  onClick={() => {
                    setRefused(false);
                    onStart(picked);
                  }}
                  className="pressable w-full cursor-pointer rounded-[calc(var(--u)*2.4)] bg-ink py-[calc(var(--u)*3)] text-[calc(var(--u)*3.8)] font-semibold text-ground"
                >
                  Lock in
                </button>
              )}
              <p
                role="status"
                className={`mt-[calc(var(--u)*2)] min-h-[calc(var(--u)*5)] text-[calc(var(--u)*3.2)] font-medium text-stop ${
                  refused ? "opacity-100" : "opacity-0"
                }`}
              >
                Strict mode is on. This session can’t end early.
              </p>
            </div>
          </>
        ) : tab === "Activity" ? (
          <ActivityPage focusedToday={focused} onLimit={() => setTab("Rules")} />
        ) : tab === "Devices" ? (
          <DevicesPage />
        ) : (
          <div className="pb-[calc(var(--u)*5)]">
            <p className="mt-[calc(var(--u)*3)] text-[calc(var(--u)*6)] font-bold tracking-[-0.03em] text-ink">Rules</p>
            <div className="mt-[calc(var(--u)*4)] divide-y divide-line text-[calc(var(--u)*3.6)]">
              <div className="py-[calc(var(--u)*3.2)]">
                <div className="flex items-baseline justify-between gap-[calc(var(--u)*2)]">
                  <span className="font-semibold text-ink">Social media</span>
                  <span className="shrink-0 font-semibold tabular-nums text-go">18 min left</span>
                </div>
                <p className="text-[calc(var(--u)*3.2)] text-muted">17 services · 30 min a day</p>
                <div className="mt-[calc(var(--u)*2)] h-[calc(var(--u)*1.4)] bg-well">
                  <div className="h-full w-full origin-left bg-go" style={{ transform: "scaleX(0.4)" }} />
                </div>
              </div>
              <div className="flex items-center justify-between gap-[calc(var(--u)*3)] py-[calc(var(--u)*3.2)]">
                <div>
                  <p className="font-semibold text-ink">Strict mode</p>
                  <p className="text-[calc(var(--u)*3.2)] text-muted">
                    {strict ? "No ending sessions early." : "Sessions can be ended early."}
                  </p>
                </div>
                <Switch on={strict} label="Strict mode" onChange={onStrict} />
              </div>
              <div className="flex items-center justify-between gap-[calc(var(--u)*3)] py-[calc(var(--u)*3.2)]">
                <div>
                  <p className="font-semibold text-ink">Earned time</p>
                  <p className="text-[calc(var(--u)*3.2)] text-muted">
                    {earnedOn ? "Blocked apps open on earned minutes." : "Budgets open without focusing first."}
                  </p>
                </div>
                <Switch on={earnedOn} label="Earned time" onChange={onEarned} />
              </div>
            </div>
          </div>
        )}
      </div>

      <div className="grid grid-cols-5 border-t border-line py-[calc(var(--u)*2.2)]" role="tablist" aria-label="Grindset pages">
        {(Object.keys(tabIcons) as (keyof typeof tabIcons)[]).map((name) => {
          const usable = name !== "Settings";
          const active = tab === name;
          const content = (
            <>
              <svg className="size-[calc(var(--u)*5)]" viewBox="0 0 24 24" aria-hidden="true">
                {tabIcons[name]}
              </svg>
              {name}
            </>
          );
          const style = `flex flex-col items-center gap-[calc(var(--u)*1)] text-[calc(var(--u)*2.6)] font-medium ${
            active ? "text-ink" : "text-muted"
          }`;
          return usable ? (
            <button
              key={name}
              type="button"
              role="tab"
              aria-selected={active}
              onClick={() => setTab(name)}
              className={`${style} cursor-pointer hover:text-ink`}
            >
              {content}
            </button>
          ) : (
            <span key={name} aria-hidden="true" className={`${style} opacity-60`}>
              {content}
            </span>
          );
        })}
      </div>
    </div>
  );
}

type AskPhase = "typing" | "asking" | "answering" | "answered";

function AskPanel({ siteId, domain, onBack }: { siteId: string; domain: string; onBack: () => void }) {
  const scripts = scriptedAsks[siteId] ?? scriptedAsks.youtube;
  const [round, setRound] = useState(0);
  const [typed, setTyped] = useState(0);
  const [phase, setPhase] = useState<AskPhase>("typing");
  const [words, setWords] = useState(0);
  const [past, setPast] = useState<ScriptedAsk | null>(null);
  const timers = useRef<number[]>([]);

  const script = scripts[round];
  const text = revealScript(script.ask, typed);
  const complete = typed >= script.ask.length;
  const replyWords = script.reply.split(" ");

  useEffect(() => () => timers.current.forEach((id) => window.clearTimeout(id)), []);

  function later(ms: number, run: () => void) {
    timers.current.push(window.setTimeout(run, ms));
  }

  function ask(event?: FormEvent) {
    event?.preventDefault();
    if (!complete || phase !== "typing") return;
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) {
      setWords(replyWords.length);
      setPhase("answered");
      return;
    }
    setPhase("asking");
    later(1000, () => {
      setPhase("answering");
      replyWords.forEach((_, index) => {
        later(index * 70, () => {
          setWords(index + 1);
          if (index === replyWords.length - 1) setPhase("answered");
        });
      });
    });
  }

  function tryAgain() {
    setPast(script);
    setRound(1);
    setTyped(0);
    setWords(0);
    setPhase("typing");
  }

  const shown = phase === "answering" || phase === "answered";

  return (
    <form onSubmit={ask} className="mx-auto max-w-[calc(var(--u)*72)] text-left">
      <p className="text-[calc(var(--u)*3.4)] font-bold tracking-[-0.02em] text-ink">Why do you need {domain}?</p>
      {past && (
        <p className="mt-[calc(var(--u)*1.4)] text-[calc(var(--u)*2)] text-muted">
          <span className="line-through">{past.ask}</span> · <span className="font-semibold text-stop">{past.verdict}</span>
        </p>
      )}
      <label htmlFor="scene-reason" className="sr-only">
        Explain why you need to unlock
      </label>
      <div className="mt-[calc(var(--u)*2)] flex items-center gap-[calc(var(--u)*1.4)] rounded-[calc(var(--u)*1.6)] bg-surface-alt p-[calc(var(--u)*1)] pl-[calc(var(--u)*2)] ring-1 ring-line focus-within:ring-go">
        <input
          id="scene-reason"
          value={text}
          autoComplete="off"
          spellCheck={false}
          readOnly={phase !== "typing"}
          onChange={(event) => setTyped(Math.min(event.target.value.length, script.ask.length))}
          placeholder={round === 0 ? "Type your reason…" : "Try a real reason…"}
          className="min-w-0 flex-1 bg-transparent text-[calc(var(--u)*2.3)] text-ink placeholder:text-faint focus:outline-none"
        />
        <button
          type="submit"
          disabled={!complete || phase !== "typing"}
          className="pressable shrink-0 cursor-pointer rounded-full bg-go px-[calc(var(--u)*2.4)] py-[calc(var(--u)*1)] text-[calc(var(--u)*2)] font-semibold text-on-go disabled:cursor-default disabled:opacity-40"
        >
          {phase === "asking" ? "Asking AI…" : "Ask AI"}
        </button>
      </div>
      <div role="status" aria-live="polite" className="min-h-[calc(var(--u)*9)] pt-[calc(var(--u)*2)]">
        {phase === "asking" && <p className="text-[calc(var(--u)*2.2)] text-muted">Asking AI…</p>}
        {shown && (
          <p className="text-[calc(var(--u)*2.2)] leading-[1.45]">
            <span className={`font-semibold ${script.allow ? "text-go" : "text-stop"}`}>{script.verdict}.</span>{" "}
            <span className="text-ink">{replyWords.slice(0, words).join(" ")}</span>
          </p>
        )}
      </div>
      <div className="flex items-center gap-[calc(var(--u)*3)]">
        {phase === "answered" && !script.allow && round === 0 && (
          <button
            type="button"
            onClick={tryAgain}
            className="pressable cursor-pointer rounded-full bg-surface-alt px-[calc(var(--u)*2.4)] py-[calc(var(--u)*1)] text-[calc(var(--u)*2)] font-semibold text-ink ring-1 ring-line-strong hover:bg-well"
          >
            Try again
          </button>
        )}
        <button
          type="button"
          onClick={onBack}
          className="cursor-pointer text-[calc(var(--u)*2)] font-medium text-muted hover:text-ink"
        >
          Back to work
        </button>
      </div>
    </form>
  );
}

function BrowserWindow({ earned, earnedOn, focusing }: { earned: number; earnedOn: boolean; focusing: boolean }) {
  const [siteIndex, setSiteIndex] = useState(0);
  const [asking, setAsking] = useState(false);
  const site = blockedSitePreviews[siteIndex];
  const rule = siteIndex === 0 && !focusing ? "Daily budget used up" : site.rule;

  return (
    <div className="scene-window @container overflow-hidden rounded-[calc(var(--u)*1.6)] bg-surface [--u:1.75cqw] sm:[--u:1cqw]">
      <div className="flex items-end justify-between bg-surface-alt pl-[calc(var(--u)*2)] pr-[calc(var(--u)*2.6)] pt-[calc(var(--u)*1.4)]">
        <div className="flex min-w-0 items-end gap-[calc(var(--u)*0.6)]" role="tablist" aria-label="Browser tabs">
          {blockedSitePreviews.map((preview, index) => {
            const active = index === siteIndex;
            return (
              <button
                key={preview.id}
                type="button"
                role="tab"
                aria-selected={active}
                onClick={() => {
                  setSiteIndex(index);
                  setAsking(false);
                }}
                className={`flex min-w-0 cursor-pointer items-center gap-[calc(var(--u)*1.2)] rounded-t-[calc(var(--u)*1.2)] px-[calc(var(--u)*2.2)] py-[calc(var(--u)*1.4)] text-[calc(var(--u)*1.9)] font-medium ${
                  active ? "bg-surface text-ink" : "text-muted hover:text-ink"
                }`}
              >
                <GMark className="size-[calc(var(--u)*2.2)] shrink-0" />
                <span className="truncate">{preview.label}</span>
              </button>
            );
          })}
        </div>
        <span className="hidden pb-[calc(var(--u)*1.6)] sm:block">
          <WindowControls />
        </span>
      </div>
      <div className="border-b border-line px-[calc(var(--u)*2)] py-[calc(var(--u)*1.3)]">
        <div className="flex items-center gap-[calc(var(--u)*1.4)] rounded-full bg-surface-alt px-[calc(var(--u)*2.2)] py-[calc(var(--u)*1.1)] text-[calc(var(--u)*1.9)] text-muted">
          <svg className="size-[calc(var(--u)*2)]" viewBox="0 0 20 20" fill="none" aria-hidden="true">
            <rect x="4" y="9" width="12" height="8.5" rx="2" stroke="currentColor" strokeWidth="1.7" />
            <path d="M7 9V6.5a3 3 0 0 1 6 0V9" stroke="currentColor" strokeWidth="1.7" />
          </svg>
          {site.domain}
          {earnedOn && (
            <span
              aria-label={`Extension badge showing ${earned} earned minutes`}
              className="ml-auto rounded-full bg-go px-[calc(var(--u)*1.4)] py-[calc(var(--u)*0.3)] text-[calc(var(--u)*1.6)] font-semibold tabular-nums text-on-go"
            >
              {earned}m
            </span>
          )}
        </div>
      </div>

      <div className="px-[calc(var(--u)*6)] pb-[calc(var(--u)*6)] pt-[calc(var(--u)*5.5)] text-center">
        {!asking ? (
          <>
            <GMark className="mx-auto size-[calc(var(--u)*6.5)]" />
            <p className="mt-[calc(var(--u)*3)] text-[calc(var(--u)*4.6)] font-bold tracking-[-0.035em] text-ink">
              {site.domain} stays shut.
            </p>
            <p className="mt-[calc(var(--u)*1.4)] text-[calc(var(--u)*2.3)] text-muted">{rule}</p>
            <button
              type="button"
              onClick={() => setAsking(true)}
              className="pressable mt-[calc(var(--u)*3.5)] cursor-pointer rounded-full bg-surface-alt px-[calc(var(--u)*3)] py-[calc(var(--u)*1.4)] text-[calc(var(--u)*2.2)] font-semibold text-ink ring-1 ring-line-strong hover:bg-well"
            >
              Ask AI for a few minutes
            </button>
          </>
        ) : (
          <AskPanel key={site.id} siteId={site.id} domain={site.domain} onBack={() => setAsking(false)} />
        )}
      </div>
    </div>
  );
}

export function DesktopScene() {
  const [session, setSession] = useState<Session>({ minutes: 25, startedAt: -7 * 60 * 1000 });
  const [strict, setStrict] = useState(true);
  const [earnedOn, setEarnedOn] = useState(true);
  const [focusedBefore, setFocusedBefore] = useState(8);
  const now = useNow(session !== null);

  useEffect(() => {
    setSession({ minutes: 25, startedAt: performance.now() - 7 * 60 * 1000 });
  }, []);

  const elapsed = session ? Math.max(0, (now - session.startedAt) / 1000) : 0;
  const focusedNow = focusedBefore + Math.floor(elapsed / 60);

  return (
    <section
      aria-label="Try Grindset"
      className="desktop-scene @container relative mx-auto flex w-full flex-col gap-4 overflow-hidden rounded-[24px] p-4 sm:block sm:aspect-[16/10] sm:rounded-[28px] sm:p-0"
    >
      <div aria-hidden="true" className="scene-wallpaper absolute inset-0" />

      <div className="scene-win-a relative z-10 sm:absolute sm:left-[7%] sm:top-[6%] sm:w-[31%]">
        <AppWindow
          session={session}
          now={now}
          strict={strict}
          earnedOn={earnedOn}
          focusedBefore={focusedBefore}
          onStrict={() => setStrict((on) => !on)}
          onEarned={() => setEarnedOn((on) => !on)}
          onStart={(minutes) => setSession({ minutes, startedAt: performance.now() })}
          onEnd={() => {
            setFocusedBefore(focusedNow);
            setSession(null);
          }}
        />
      </div>

      <div className="scene-win-b relative z-0 sm:absolute sm:left-[36%] sm:top-[12%] sm:w-[57%]">
        <BrowserWindow earned={earnedMinutes(focusedNow)} earnedOn={earnedOn} focusing={session !== null} />
      </div>

      <div
        aria-hidden="true"
        className="scene-taskbar absolute inset-x-0 bottom-0 z-30 hidden h-[6.5%] items-center justify-center sm:flex"
      >
        <div className="flex h-full items-center gap-[1.2%] text-ink/75">
          <svg className="h-[44%] w-auto" viewBox="0 0 24 24" fill="none">
            <circle cx="10.5" cy="10.5" r="6" stroke="currentColor" strokeWidth="1.8" />
            <path d="m15 15 5 5" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" />
          </svg>
          <svg className="h-[48%] w-auto" viewBox="0 0 24 24" fill="none">
            <path
              d="M3 7.5A1.5 1.5 0 0 1 4.5 6h5l2 2h8A1.5 1.5 0 0 1 21 9.5v8a1.5 1.5 0 0 1-1.5 1.5h-15A1.5 1.5 0 0 1 3 17.5Z"
              stroke="currentColor"
              strokeWidth="1.7"
              strokeLinejoin="round"
            />
          </svg>
          <svg className="h-[48%] w-auto" viewBox="0 0 24 24" fill="none">
            <circle cx="12" cy="12" r="8.5" stroke="currentColor" strokeWidth="1.7" />
            <path
              d="M3.5 12h17M12 3.5c2.4 2.4 3.5 5.2 3.5 8.5s-1.1 6.1-3.5 8.5c-2.4-2.4-3.5-5.2-3.5-8.5S9.6 5.9 12 3.5Z"
              stroke="currentColor"
              strokeWidth="1.7"
            />
          </svg>
          <span className="flex h-[70%] items-center rounded-[22%] bg-[var(--taskbar-active)] p-[0.5%]">
            <GMark className="h-full w-auto" />
          </span>
        </div>
        <span className="absolute right-[2.5%] text-[clamp(9px,1.05cqw,13px)] font-medium tabular-nums text-ink/80">
          10:07 AM
        </span>
      </div>
    </section>
  );
}
