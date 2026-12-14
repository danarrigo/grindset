"use client";

import { useEffect, useState } from "react";
import { clock, remainingAt, sessionSeconds } from "@/lib/timer";

const start = 18 * 60;

export function useDemoSession() {
  const [remaining, setRemaining] = useState(start);

  useEffect(() => {
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
    const began = performance.now();
    const id = window.setInterval(() => {
      setRemaining(remainingAt(start, (performance.now() - began) / 1000));
    }, 250);
    return () => window.clearInterval(id);
  }, []);

  return {
    remaining,
    done: Math.min(1, Math.max(0, (sessionSeconds - remaining) / sessionSeconds)),
    minutes: Math.ceil(remaining / 60),
  };
}

export function FocusTimer() {
  const { remaining, done, minutes } = useDemoSession();

  return (
    <div role="img" aria-label="Example focus session with 18 minutes left" className="@container">
      <p
        aria-hidden="true"
        className="hero-clock select-none font-bold leading-[0.8] tracking-[-0.055em] tabular-nums text-ink"
      >
        {clock(remaining)}
      </p>
      <div aria-hidden="true" className="hero-bar mt-[clamp(14px,2.6svh,28px)] h-3 w-full bg-well sm:h-3.5">
        <div className="hero-bar-fill h-full w-full origin-left bg-go" style={{ transform: `scaleX(${done})` }} />
      </div>
      <div
        aria-hidden="true"
        className="mt-3 flex flex-wrap items-baseline justify-between gap-x-6 gap-y-1 text-[15px] text-muted sm:text-[17px]"
      >
        <span>
          <span className="font-semibold text-ink">Focus session</span> · YouTube, X and Reddit stay shut
        </span>
        <span className="tabular-nums">{minutes} min left</span>
      </div>
    </div>
  );
}
