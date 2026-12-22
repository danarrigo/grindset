"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import { GMark, LockIcon } from "@/components/chrome";
import { Bar } from "@/components/clock";
import { useDemoState, useSessionEnd } from "@/components/demo-app";
import { type BlockedSite, blockedSites, blockFor, type ScriptedAsk, scriptedAsks, timeLabel } from "@/lib/demo";
import { sessionDone } from "@/lib/demo-app";
import { clock } from "@/lib/timer";

type Phase = "shut" | "typing" | "asking" | "denied" | "refused" | "allowed" | "open" | "closing";

const doorLight: Record<Phase, "on" | "off" | "full"> = {
  shut: "on",
  typing: "on",
  asking: "on",
  denied: "off",
  refused: "on",
  allowed: "full",
  open: "full",
  closing: "on",
};

const typeMs = 28;
const readMs = 450;
const askMs = 1000;
const darkMs = 2300;
const unlockMs = 1350;
const openMs = 4600;
const closeMs = 760;

const reducedMotion = () => window.matchMedia("(prefers-reduced-motion: reduce)").matches;

function useWallClock(): Date | null {
  const [now, setNow] = useState<Date | null>(null);
  useEffect(() => {
    setNow(new Date());
    const id = window.setInterval(() => setNow(new Date()), 20_000);
    return () => window.clearInterval(id);
  }, []);
  return now;
}

function TimeLeft({ until }: { until: Date }) {
  const [left, setLeft] = useState(() => (until.getTime() - Date.now()) / 1000);
  useEffect(() => {
    const id = window.setInterval(() => setLeft((until.getTime() - Date.now()) / 1000), 250);
    return () => window.clearInterval(id);
  }, [until]);
  return <span className="site-pass">{clock(Math.ceil(left))} left</span>;
}

function SitePage({ site, until }: { site: BlockedSite; until: Date | null }) {
  const pass = until && <TimeLeft until={until} />;
  if (site.id === "youtube") {
    return (
      <div aria-hidden="true" className="site-page site-video">
        <div className="site-board">
          <svg viewBox="0 0 640 360" className="size-full">
            <g fill="none" strokeLinecap="round" strokeLinejoin="round" strokeWidth="4">
              <path
                d="M60 300h300M60 300V60M60 240h300M60 180h300M60 120h300M120 300V60M180 300V60M240 300V60M300 300V60"
                stroke="#fff"
                strokeOpacity="0.09"
                strokeWidth="1"
              />
              <path d="M60 300 324 168m0 0-17 1m17-1-10 14" stroke="#7ff0a4" />
              <path d="M60 300 180 240m0 0-15 1m15-1-9 12" stroke="#9adfff" />
              <path d="M60 300 108 132m0 0-11 13m11-13 5 16" stroke="#ffd98a" />
            </g>
            <text x="404" y="150" fontSize="44" fill="#fff" fontFamily="Georgia, serif">
              <tspan fontStyle="italic">A</tspan>
              <tspan fontWeight="700">v</tspan> = <tspan fontStyle="italic">λ</tspan>
              <tspan fontWeight="700">v</tspan>
            </text>
            <text x="404" y="196" fontSize="17" fill="#fff" fillOpacity="0.62">
              <tspan>Same direction,</tspan>
              <tspan x="404" dy="24">
                only the length changes.
              </tspan>
            </text>
          </svg>
          <span className="site-scrubber" />
        </div>
        <div className="site-aside">
          <p>Eigenvectors, visually</p>
          <i />
          <i />
          {pass}
        </div>
      </div>
    );
  }
  return (
    <div aria-hidden="true" className="site-page">
      <div className="site-post">
        {site.id === "x" ? (
          <>
            <p className="site-post-by">Team status</p>
            <p className="site-post-text">Login errors since 09:52. The fix is rolling out now.</p>
          </>
        ) : (
          <>
            <p className="site-post-by">Top answer</p>
            <p className="site-post-text">TypeError: ‘NoneType’ object is not subscriptable</p>
            <p className="site-post-reply">
              The lookup found nothing. Check it first: <code>if row is not None:</code>
            </p>
          </>
        )}
        <i />
        <i />
        {pass}
      </div>
    </div>
  );
}

/** A blocked site as the extension shows it. Visitors pick a reason and get the answer the AI would give. */
export function BlockDemo({ earned, earnedOn }: { earned: number; earnedOn: boolean }) {
  const demo = useDemoState();
  const now = useWallClock();
  const end = useSessionEnd();
  const [siteIndex, setSiteIndex] = useState(0);
  const [phase, setPhase] = useState<Phase>("shut");
  const [chosen, setChosen] = useState<ScriptedAsk | null>(null);
  const [typed, setTyped] = useState(0);
  const [until, setUntil] = useState<Date | null>(null);
  const [taken, setTaken] = useState(false);
  const timers = useRef<number[]>([]);
  const frame = useRef<HTMLDivElement>(null);

  const site = blockedSites[siteIndex];
  const asks = scriptedAsks[site.id];
  const block = blockFor(site, demo.session && { left: demo.seconds, done: sessionDone(demo), end }, now);
  const answered = phase === "denied" || phase === "refused";
  const passed = phase === "allowed" || phase === "open";
  const ready = phase === "shut" || phase === "refused";

  const reset = useCallback(() => {
    timers.current.forEach((id) => window.clearTimeout(id));
    timers.current = [];
    setPhase("shut");
    setChosen(null);
    setTyped(0);
    setUntil(null);
  }, []);

  const ask = useCallback(
    (entry: ScriptedAsk, after?: () => void) => {
      reset();
      const later = (ms: number, run: () => void) => timers.current.push(window.setTimeout(run, ms));
      const finish = () => {
        reset();
        after?.();
      };
      const answer = () => {
        if (entry.minutes === null) {
          setPhase("denied");
          later(darkMs, () => setPhase("refused"));
          if (after) later(darkMs + 900, finish);
          return;
        }
        setUntil(new Date(Date.now() + entry.minutes * 60_000));
        setPhase("allowed");
        later(unlockMs, () => setPhase("open"));
        later(unlockMs + openMs, () => setPhase("closing"));
        later(unlockMs + openMs + closeMs, finish);
      };
      setChosen(entry);
      if (reducedMotion()) {
        setTyped(entry.ask.length);
        answer();
        return;
      }
      const typing = entry.ask.length * typeMs;
      setPhase("typing");
      for (let i = 1; i <= entry.ask.length; i++) later(i * typeMs, () => setTyped(i));
      later(typing + readMs, () => setPhase("asking"));
      later(typing + readMs + askMs, answer);
    },
    [reset],
  );

  useEffect(() => () => timers.current.forEach((id) => window.clearTimeout(id)), []);

  // Plays by itself until a visitor picks a tab or a reason.
  useEffect(() => {
    if (taken || !frame.current || reducedMotion()) return;
    let step = 0;
    const next = () => {
      const wait = step === 0 ? 1500 : 1100;
      timers.current.push(window.setTimeout(() => ask(scriptedAsks.youtube[step++ % 2], next), wait));
    };
    const observer = new IntersectionObserver(
      ([entry]) => {
        reset();
        if (entry.isIntersecting) next();
      },
      { threshold: 0.6 },
    );
    observer.observe(frame.current);
    return () => observer.disconnect();
  }, [taken, ask, reset]);

  const result = passed && chosen && until ? `Until ${timeLabel(until)}. ${chosen.reply}` : "";

  return (
    <div data-light={doorLight[phase]} data-phase={phase} className="block-demo">
      <div ref={frame} className="window browser-window">
        <div className="browser-chrome">
          <div className="browser-tabs" role="tablist" aria-label="Browser tabs">
            {blockedSites.map((item, index) => (
              <button
                key={item.id}
                type="button"
                role="tab"
                aria-selected={index === siteIndex}
                onClick={() => {
                  setTaken(true);
                  reset();
                  setSiteIndex(index);
                }}
              >
                <GMark className="size-[15px] shrink-0" />
                {item.name}
              </button>
            ))}
          </div>
          <div className="browser-address">
            <LockIcon />
            {site.domain}
            {earnedOn && (
              <span role="img" aria-label={`Extension badge showing ${earned} earned minutes`} className="browser-badge">
                {earned}m
              </span>
            )}
          </div>
        </div>
        <div className="browser-view">
          <SitePage site={site} until={phase === "open" ? until : null} />
          <div aria-hidden="true" className="door-flood" />
          <div className="door" inert={phase === "open"}>
            <div className="door-page">
              <p className="door-title">
                {passed && chosen ? `Open for\n${chosen.minutes} min.` : `Not now,\n${site.name}.`}
              </p>
              <p className="door-result">{result}</p>
              <div className="door-block">
                <Bar done={block.done} />
                <p className="clock-meta">
                  <strong>{block.label}</strong>
                  <span>{block.detail}</span>
                </p>
              </div>
              <div className="door-ask">
                <label htmlFor="block-reason">Why do you need it?</label>
                <div className="door-field">
                  <input
                    id="block-reason"
                    readOnly
                    autoComplete="off"
                    value={chosen ? chosen.ask.slice(0, typed) : ""}
                    placeholder="Pick a reason below"
                  />
                  <span aria-hidden="true" data-ready={phase === "typing" && typed === chosen?.ask.length} className="door-send">
                    {phase === "asking" ? "Asking…" : "Ask AI"}
                  </span>
                </div>
                <p className="door-verdict">
                  {answered && chosen && (
                    <>
                      <strong>Denied.</strong> {chosen.reply}
                    </>
                  )}
                </p>
                <div role="group" aria-label="Reasons" data-hidden={!ready} className="door-reasons">
                  {asks.map((entry) => (
                    <button
                      key={entry.chip}
                      type="button"
                      aria-disabled={!ready}
                      onClick={() => {
                        if (!ready) return;
                        setTaken(true);
                        ask(entry);
                      }}
                    >
                      {entry.chip}
                    </button>
                  ))}
                </div>
              </div>
            </div>
          </div>
        </div>
        <span aria-hidden="true" className="door-sill" />
      </div>
      <div aria-hidden="true" className="door-pool" />
      <p role="status" className="sr-only">
        {taken && answered && chosen ? `Denied. ${chosen.reply}` : ""}
        {taken && passed && chosen ? `Allowed for ${chosen.minutes} minutes. ${chosen.reply}` : ""}
      </p>
    </div>
  );
}
