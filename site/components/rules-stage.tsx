"use client";

import { useState } from "react";

export function RulesStage() {
  const [strictMode, setStrictMode] = useState(true);
  const [earnedTime, setEarnedTime] = useState(true);

  return (
    <div className="apple-tile rounded-[28px] bg-surface px-6 py-2 sm:px-10 sm:py-4">
      <div className="divide-y divide-line">
        <div className="py-5">
          <div className="flex items-baseline justify-between gap-4">
            <div>
              <p className="text-[18px] font-semibold tracking-[-0.01em] text-ink">All social media</p>
              <p className="mt-0.5 text-[15px] text-muted">17 services · shared daily budget</p>
            </div>
            <span className="shrink-0 whitespace-nowrap text-[14px] font-semibold tabular-nums text-go">18 min left</span>
          </div>
          <div aria-hidden="true" className="mt-3 h-2 w-full overflow-hidden bg-well">
            <div className="h-full w-full origin-left bg-go" style={{ transform: "scaleX(0.4)" }} />
          </div>
        </div>

        <div className="py-5">
          <div className="flex items-baseline justify-between gap-4">
            <div>
              <p className="text-[18px] font-semibold tracking-[-0.01em] text-ink">Discord</p>
              <p className="mt-0.5 text-[15px] text-muted">Blocked while you focus · Lock hours 9–12</p>
            </div>
            <span className="shrink-0 whitespace-nowrap text-[14px] font-medium tabular-nums text-faint">30 min left</span>
          </div>
          <div aria-hidden="true" className="mt-3 h-2 w-full overflow-hidden bg-well">
            <div className="h-full w-full origin-left bg-ink/35" style={{ transform: "scaleX(0.08)" }} />
          </div>
        </div>

        <div className="flex items-center justify-between gap-4 py-4">
          <div>
            <p className="text-[18px] font-semibold tracking-[-0.01em] text-ink">Strict mode</p>
            <p className="mt-0.5 text-[15px] text-muted">
              {strictMode
                ? "No ending early or loosening rules mid-session."
                : "Sessions can still be ended early."}
            </p>
          </div>
          <button
            type="button"
            role="switch"
            aria-checked={strictMode}
            aria-label="Strict mode"
            data-on={strictMode ? "true" : "false"}
            onClick={() => setStrictMode((on) => !on)}
            className="switch-track shrink-0 cursor-pointer"
          >
            <span className="switch-thumb" />
          </button>
        </div>

        <div className="flex items-center justify-between gap-4 py-5">
          <div>
            <p className="text-[18px] font-semibold tracking-[-0.01em] text-ink">Earned time</p>
            <p className="mt-0.5 text-[15px] text-muted">
              {earnedTime
                ? "Blocked apps open only on earned minutes (5:1)."
                : "Daily budgets open without focusing first."}
            </p>
          </div>
          <button
            type="button"
            role="switch"
            aria-checked={earnedTime}
            aria-label="Earned time"
            data-on={earnedTime ? "true" : "false"}
            onClick={() => setEarnedTime((on) => !on)}
            className="switch-track shrink-0 cursor-pointer"
          >
            <span className="switch-thumb" />
          </button>
        </div>
      </div>
    </div>
  );
}
