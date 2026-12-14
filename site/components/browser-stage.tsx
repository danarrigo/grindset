"use client";

import { useState } from "react";
import { blockedSitePreviews } from "@/lib/demo";

export function BrowserStage() {
  const [selectedIndex, setSelectedIndex] = useState(0);
  const current = blockedSitePreviews[selectedIndex];

  return (
    <div className="apple-tile overflow-hidden rounded-[28px] bg-surface">
      <div className="flex items-end gap-1 bg-surface-alt px-3 pt-3 sm:px-4" role="tablist" aria-label="Blocked website examples">
        {blockedSitePreviews.map((site, index) => {
          const active = selectedIndex === index;
          return (
            <button
              key={site.id}
              type="button"
              role="tab"
              aria-selected={active}
              onClick={() => setSelectedIndex(index)}
              className={`pressable min-w-0 flex-1 cursor-pointer truncate rounded-t-[12px] px-3 py-2.5 text-left text-[14px] font-semibold sm:max-w-[200px] sm:px-4 ${
                active ? "bg-surface text-ink" : "text-muted hover:text-ink"
              }`}
            >
              {site.label}
            </button>
          );
        })}
      </div>

      <div className="border-b border-line px-4 py-3 sm:px-5">
        <div className="flex items-center gap-2.5 rounded-full bg-surface-alt px-4 py-2 text-[14px] text-muted">
          <svg width="14" height="14" viewBox="0 0 20 20" fill="none" aria-hidden="true">
            <rect x="4" y="9" width="12" height="8.5" rx="2" stroke="currentColor" strokeWidth="1.7" />
            <path d="M7 9V6.5a3 3 0 0 1 6 0V9" stroke="currentColor" strokeWidth="1.7" />
          </svg>
          <span className="truncate">{current.domain}</span>
          <span className="ml-auto shrink-0 text-[13px] font-semibold text-go">Grindset</span>
        </div>
      </div>

      <div className="px-6 py-16 text-center sm:py-24">
        <svg width="44" height="44" viewBox="0 0 32 32" className="mx-auto" aria-hidden="true">
          <rect width="32" height="32" rx="7.2" fill="#1c1c1e" />
          <g fill="#fff">
            <rect x="8" y="7" width="16" height="4" />
            <rect x="8" y="7" width="4" height="18" />
            <rect x="8" y="21" width="16" height="4" />
            <rect x="20" y="15" width="4" height="10" />
          </g>
          <rect x="15" y="15" width="9" height="4" fill="#30d158" />
        </svg>
        <p className="mt-6 text-[clamp(26px,4vw,36px)] font-bold tracking-[-0.035em] text-ink">
          {current.domain} stays shut.
        </p>
        <p className="mt-3 text-[16px] text-muted">{current.rule}</p>
        <p className="mt-1 text-[16px] font-semibold tabular-nums text-ink">{current.remaining}</p>
        <div className="mt-8 flex justify-center">
          <a
            href="#ai-gate"
            className="pressable inline-flex items-center rounded-full bg-surface-alt px-5 py-2.5 text-[15px] font-semibold text-ink no-underline ring-1 ring-line-strong hover:bg-well"
          >
            Ask AI for a few minutes
          </a>
        </div>
      </div>
    </div>
  );
}
