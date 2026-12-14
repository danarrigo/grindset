"use client";

import { useState } from "react";

export type FaqItem = {
  q: string;
  a: string;
};

export function FaqAccordion({ items }: { items: readonly FaqItem[] }) {
  const [openIndex, setOpenIndex] = useState<number | null>(0);

  return (
    <div className="mt-14 border-b border-line">
      {items.map((item, index) => {
        const isOpen = openIndex === index;
        const panelId = `faq-panel-${index}`;
        return (
          <div key={item.q} className="border-t border-line py-6">
            <button
              type="button"
              aria-expanded={isOpen}
              aria-controls={panelId}
              onClick={() => setOpenIndex(isOpen ? null : index)}
              className="flex w-full cursor-pointer items-center justify-between gap-6 text-left text-[20px] font-semibold sm:text-[22px] tracking-[-0.015em] text-ink"
            >
              <span>{item.q}</span>
              <svg
                className="shrink-0 text-faint transition-transform duration-200"
                style={{
                  transform: isOpen ? "rotate(45deg)" : "rotate(0deg)",
                  transitionTimingFunction: "var(--ease-out)",
                }}
                width="18"
                height="18"
                viewBox="0 0 20 20"
                aria-hidden="true"
              >
                <path d="M10 4v12M4 10h12" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" />
              </svg>
            </button>
            <div id={panelId} className="faq-panel" data-open={isOpen ? "true" : "false"}>
              <div>
                <p className="max-w-[60ch] pt-3.5 text-[17px] leading-[1.65] text-muted">{item.a}</p>
              </div>
            </div>
          </div>
        );
      })}
    </div>
  );
}
