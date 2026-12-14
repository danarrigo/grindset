"use client";

import { useState } from "react";
import { earnedMinutes, focusDurations } from "@/lib/demo";

export function EarnedTimeStage() {
  const [selectedIndex, setSelectedIndex] = useState(2);
  const focused = focusDurations[selectedIndex];
  const earned = earnedMinutes(focused);
  const segmentWidth = 100 / focusDurations.length;
  const clipRight = (100 - (selectedIndex + 1) * segmentWidth).toFixed(2);
  const clipLeft = (selectedIndex * segmentWidth).toFixed(2);
  const ratioFill = Math.min(1, focused / focusDurations[focusDurations.length - 1]);

  return (
    <div className="apple-tile rounded-[28px] bg-surface p-6 sm:p-10">
      <div className="flex justify-center">
        <div className="seg-track" role="tablist" aria-label="Focused minutes">
          {focusDurations.map((minutes, index) => (
            <button
              key={minutes}
              type="button"
              role="tab"
              aria-selected={selectedIndex === index}
              onClick={() => setSelectedIndex(index)}
              className="pressable relative z-10 cursor-pointer rounded-full px-4 py-2 text-[14px] font-semibold tabular-nums text-muted hover:text-ink"
            >
              {minutes}m
            </button>
          ))}
          <div
            aria-hidden="true"
            className="seg-overlay bg-surface"
            style={{
              clipPath: `inset(0 ${clipRight}% 0 ${clipLeft}% round 999px)`,
              boxShadow: "var(--shadow-control)",
            }}
          >
            {focusDurations.map((minutes) => (
              <span
                key={minutes}
                className="flex items-center justify-center text-[14px] font-semibold tabular-nums text-ink"
              >
                {minutes}m
              </span>
            ))}
          </div>
        </div>
      </div>

      <div className="@container mt-10 grid grid-cols-2 gap-4 tabular-nums sm:mt-12">
        <div>
          <p className="earned-figure font-bold leading-[0.9] tracking-[-0.045em] text-ink">
            {focused} min
          </p>
          <p className="mt-3 text-[15px] text-muted">Focused</p>
        </div>
        <div className="text-right">
          <p className="earned-figure font-bold leading-[0.9] tracking-[-0.045em] text-go">
            +{earned} min
          </p>
          <p className="mt-3 text-[15px] text-muted">Earned</p>
        </div>
      </div>

      <div aria-hidden="true" className="mt-8 h-3 w-full overflow-hidden bg-well">
        <div
          className="h-full w-full origin-left bg-go transition-transform duration-300"
          style={{ transform: `scaleX(${ratioFill})`, transitionTimingFunction: "var(--ease-out)" }}
        />
      </div>

      <div className="mt-8 flex justify-center">
        <div
          aria-label={`Tray and extension badge showing ${earned} minutes left`}
          className="inline-flex items-center gap-2.5 rounded-full bg-surface-alt py-1.5 pl-2 pr-2 text-[14px] font-medium text-muted ring-1 ring-line"
        >
          <svg width="22" height="22" viewBox="0 0 32 32" aria-hidden="true">
            <rect width="32" height="32" rx="7.2" fill="#1c1c1e" />
            <g fill="#fff">
              <rect x="8" y="7" width="16" height="4" />
              <rect x="8" y="7" width="4" height="18" />
              <rect x="8" y="21" width="16" height="4" />
              <rect x="20" y="15" width="4" height="10" />
            </g>
            <rect x="15" y="15" width="9" height="4" fill="#30d158" />
          </svg>
          <span>Shown in the tray and the extension badge</span>
          <span className="rounded-full bg-go px-2.5 py-0.5 text-[13px] font-semibold tabular-nums text-on-go">
            {earned}m
          </span>
        </div>
      </div>
    </div>
  );
}
