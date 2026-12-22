"use client";

import { useState } from "react";
import { BlockDemo } from "@/components/block-demo";
import { LockIcon } from "@/components/chrome";
import { Clock } from "@/components/clock";
import { useDemoApp, useDemoState, useSessionEnd } from "@/components/demo-app";
import { ServiceTile } from "@/components/service-tile";
import { activityItems, type ActivityRange, durationText, earnedMinutes, otherDevices, timeLabel } from "@/lib/demo";
import { focusedToday, sessionDone } from "@/lib/demo-app";
import { firefoxAddon, releasesPage } from "@/lib/release";
import { socialServices, youtube } from "@/lib/services";
import { clock } from "@/lib/timer";

const durations = [15, 25, 50, 90] as const;
const shutServices = [youtube, ...["X", "Reddit"].map((name) => socialServices.find((service) => service.name === name)!)];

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

function RulesPage({
  strict,
  earnedOn,
  onStrict,
  onEarned,
}: {
  strict: boolean;
  earnedOn: boolean;
  onStrict: () => void;
  onEarned: () => void;
}) {
  return (
    <div className="pb-[calc(var(--u)*5)]">
      <p className="mt-[calc(var(--u)*3)] text-[calc(var(--u)*6)] font-bold tracking-[-0.03em] text-ink">Rules</p>
      <div className="mt-[calc(var(--u)*4)] divide-y divide-line text-[calc(var(--u)*3.6)]">
        <div className="py-[calc(var(--u)*3.2)]">
          <div className="flex items-baseline justify-between gap-[calc(var(--u)*2)]">
            <span className="font-semibold text-ink">Social media</span>
            <span className="shrink-0 font-semibold tabular-nums text-go">18 min left</span>
          </div>
          <p className="text-[calc(var(--u)*3.2)] text-muted">21 services · 30 min a day</p>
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
  );
}

function FocusPage({ strict, earnedOn }: { strict: boolean; earnedOn: boolean }) {
  const app = useDemoApp();
  const demo = useDemoState();
  const ends = useSessionEnd();
  const [refused, setRefused] = useState(false);
  const { session, seconds, picked } = demo;
  const focused = focusedToday(demo);

  function endSession() {
    setRefused(strict);
    if (!strict) app.end();
  }

  return (
    <>
      <p role="timer" className="sr-only">
        {clock(seconds)}
      </p>
      <Clock slot="dock" text={clock(seconds)} done={sessionDone(demo)} />
      <div className="app-under">
        {session ? (
          <p className="clock-meta">
            <strong>Focus session</strong>
            <span>{ends && `ends ${timeLabel(ends)}`}</span>
          </p>
        ) : (
          <div role="group" aria-label="Session length" className="app-lengths">
            {durations.map((minutes) => (
              <button key={minutes} type="button" aria-pressed={picked === minutes} onClick={() => app.pick(minutes)} className="pressable">
                {minutes} min
              </button>
            ))}
          </div>
        )}
      </div>
      <div data-shut={session !== null} className="app-shut">
        <span className="flex gap-2">
          {shutServices.map((service) => (
            <ServiceTile key={service.name} service={service} className="app-tile" />
          ))}
        </span>
        <p>
          {session ? (
            <>
              <LockIcon />3 sites shut
            </>
          ) : (
            "Shut while you focus"
          )}
        </p>
      </div>
      <dl className="app-stats">
        <div className={earnedOn ? "" : "invisible"}>
          <dt>Earned</dt>
          <dd>
            <strong>{earnedMinutes(focused)} min</strong> · 1 for every 5 focused
          </dd>
        </div>
        <div>
          <dt>Today</dt>
          <dd>
            <strong>{focused} min focused</strong>
          </dd>
        </div>
      </dl>
      {session ? (
        <button type="button" onClick={endSession} className="pressable app-button">
          End session
        </button>
      ) : (
        <button
          type="button"
          onClick={() => {
            setRefused(false);
            app.start();
          }}
          className="pressable app-button app-button-strong"
        >
          Lock in
        </button>
      )}
      <p role="status" className="app-notice">
        {refused && strict && "Strict mode is on. This session can’t end early."}
      </p>
    </>
  );
}

function AppWindow({
  strict,
  earnedOn,
  onStrict,
  onEarned,
}: {
  strict: boolean;
  earnedOn: boolean;
  onStrict: () => void;
  onEarned: () => void;
}) {
  const app = useDemoApp();
  const demo = useDemoState();
  const { tab } = demo;
  const away = tab !== "Focus";

  return (
    <div className="window app-window @container [--u:1.2cqw]">
      <div className="app-chrome">
        Grindset
        <span aria-hidden="true" className="app-menu">
          <i />
          <i />
          <i />
        </span>
      </div>
      <div className="relative">
        <div inert={away} className={away ? "invisible" : ""}>
          <FocusPage strict={strict} earnedOn={earnedOn} />
        </div>
        {away && (
          <div className="absolute inset-0 overflow-y-auto">
            {tab === "Activity" && <ActivityPage focusedToday={focusedToday(demo)} onLimit={() => app.show("Rules")} />}
            {tab === "Rules" && <RulesPage strict={strict} earnedOn={earnedOn} onStrict={onStrict} onEarned={onEarned} />}
            {tab === "Devices" && <DevicesPage />}
          </div>
        )}
      </div>
      <div className="app-tabs" role="tablist" aria-label="Grindset pages">
        {(Object.keys(tabIcons) as (keyof typeof tabIcons)[]).map((name) => {
          const content = (
            <>
              <svg className="size-5" viewBox="0 0 24 24" aria-hidden="true">
                {tabIcons[name]}
              </svg>
              {name}
            </>
          );
          return name === "Settings" ? (
            <span key={name} aria-hidden="true">
              {content}
            </span>
          ) : (
            <button key={name} type="button" role="tab" aria-selected={tab === name} onClick={() => app.show(name)}>
              {content}
            </button>
          );
        })}
      </div>
    </div>
  );
}

export function DesktopScene() {
  const demo = useDemoState();
  const [strict, setStrict] = useState(true);
  const [earnedOn, setEarnedOn] = useState(true);

  return (
    <section id="try" aria-label="Try Grindset" className="scene">
      <div className="wrap scene-grid">
        <AppWindow
          strict={strict}
          earnedOn={earnedOn}
          onStrict={() => setStrict((on) => !on)}
          onEarned={() => setEarnedOn((on) => !on)}
        />
        <div className="try">
          <div className="try-head">
            <h2 className="display">Go on, try to open YouTube.</h2>
            <p>There’s no override button. Urges stay shut. Real work gets just enough minutes.</p>
          </div>
          <BlockDemo earned={earnedMinutes(focusedToday(demo))} earnedOn={earnedOn} />
        </div>
      </div>
      <div data-demo-end="" />
      <p className="wrap scene-note">
        Websites are blocked by the <a href={firefoxAddon}>Firefox and Zen add-on</a> or the{" "}
        <a href={releasesPage}>Chrome, Edge, Brave and Opera extension</a>, paired with the Windows app.
      </p>
    </section>
  );
}
