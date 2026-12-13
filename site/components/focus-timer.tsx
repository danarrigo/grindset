"use client";

import { useEffect, useState } from "react";
import { clock, remainingAt, sessionSeconds } from "@/lib/timer";

const start = 18 * 60;

export function FocusTimer() {
  const [remaining, setRemaining] = useState(start);

  useEffect(() => {
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
    const began = performance.now();
    const id = window.setInterval(() => {
      setRemaining(remainingAt(start, (performance.now() - began) / 1000));
    }, 250);
    return () => window.clearInterval(id);
  }, []);

  const done = (sessionSeconds - remaining) / sessionSeconds;
  const minutes = Math.ceil(remaining / 60);

  return (
    <div role="img" aria-label="Example focus session with 18 minutes left">
      <p
        aria-hidden="true"
        className="select-none text-[clamp(96px,21vw,250px)] font-bold leading-[0.82] tracking-[-0.055em] tabular-nums"
      >
        {clock(remaining)}
      </p>
      <div aria-hidden="true" className="mt-5 h-3 w-full bg-track sm:mt-7 sm:h-3.5">
        <div className="h-full bg-go transition-[width] duration-300 ease-linear" style={{ width: `${done * 100}%` }} />
      </div>
      <div aria-hidden="true" className="mt-3 flex flex-wrap items-baseline justify-between gap-x-6 gap-y-1 text-[15px] text-muted sm:text-[18px]">
        <span>
          <span className="font-semibold text-ink">Focus session</span> · YouTube, X and Reddit stay shut
        </span>
        <span className="tabular-nums">{minutes} min left</span>
      </div>
    </div>
  );
}
