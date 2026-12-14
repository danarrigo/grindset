"use client";

import { type FormEvent, type KeyboardEvent, useEffect, useRef, useState } from "react";
import { evaluateUnlockPreview, unlockPresets, type UnlockVerdict } from "@/lib/demo";

export function AiGateStage() {
  const [selectedIndex, setSelectedIndex] = useState(0);
  const [reason, setReason] = useState(unlockPresets[0].ask);
  const [verdict, setVerdict] = useState<UnlockVerdict>({
    allow: unlockPresets[0].allow,
    verdict: unlockPresets[0].verdict,
    reply: unlockPresets[0].reply,
  });
  const [morphing, setMorphing] = useState(false);
  const timerRef = useRef<number | null>(null);

  useEffect(() => {
    return () => {
      if (timerRef.current !== null) window.clearTimeout(timerRef.current);
    };
  }, []);

  function commitVerdict(next: UnlockVerdict) {
    if (timerRef.current !== null) window.clearTimeout(timerRef.current);
    if (typeof window !== "undefined" && window.matchMedia("(prefers-reduced-motion: reduce)").matches) {
      setVerdict(next);
      return;
    }
    setMorphing(true);
    timerRef.current = window.setTimeout(() => {
      setVerdict(next);
      setMorphing(false);
      timerRef.current = null;
    }, 115);
  }

  function pickPreset(index: number) {
    const preset = unlockPresets[index];
    setSelectedIndex(index);
    setReason(preset.ask);
    commitVerdict({ allow: preset.allow, verdict: preset.verdict, reply: preset.reply });
  }

  function submitReason(event?: FormEvent) {
    event?.preventDefault();
    commitVerdict(evaluateUnlockPreview(reason));
  }

  function onKeyDown(event: KeyboardEvent<HTMLTextAreaElement>) {
    if (event.key === "Enter" && !event.shiftKey) {
      event.preventDefault();
      submitReason();
    }
  }

  const segmentWidth = 100 / unlockPresets.length;
  const clipRight = (100 - (selectedIndex + 1) * segmentWidth).toFixed(2);
  const clipLeft = (selectedIndex * segmentWidth).toFixed(2);

  return (
    <div>
        <div className="rounded-[28px] bg-[#1c1c1e] p-5 ring-1 ring-white/10 sm:p-8">
          <div className="flex flex-wrap items-center justify-between gap-3">
            <span className="text-[14px] font-semibold text-[#f5f5f7]">Ask AI for a few minutes</span>
            <div className="seg-track-dark" role="tablist" aria-label="Example unlock requests">
              {unlockPresets.map((preset, index) => (
                <button
                  key={preset.id}
                  type="button"
                  role="tab"
                  aria-selected={selectedIndex === index}
                  onClick={() => pickPreset(index)}
                  className="pressable relative z-10 cursor-pointer rounded-full px-3.5 py-1.5 text-[13px] font-semibold text-[#a1a1a6] hover:text-[#f5f5f7]"
                >
                  {preset.label}
                </button>
              ))}
              <div
                aria-hidden="true"
                className="seg-overlay bg-[#f5f5f7]"
                style={{ clipPath: `inset(0 ${clipRight}% 0 ${clipLeft}% round 999px)` }}
              >
                {unlockPresets.map((preset) => (
                  <span
                    key={preset.id}
                    className="flex items-center justify-center text-[13px] font-semibold text-[#111113]"
                  >
                    {preset.label}
                  </span>
                ))}
              </div>
            </div>
          </div>

          <form onSubmit={submitReason} className="mt-5">
            <label htmlFor="unlock-preview-input" className="sr-only">
              Explain why you need to unlock
            </label>
            <div className="rounded-[20px] bg-[#111113] p-5 ring-1 ring-white/10 focus-within:ring-[#30d158]">
              <textarea
                id="unlock-preview-input"
                rows={2}
                value={reason}
                onChange={(event) => setReason(event.target.value)}
                onKeyDown={onKeyDown}
                placeholder="Type your own reason for opening YouTube or Reddit…"
                className="block w-full resize-none bg-transparent text-[18px] leading-[1.5] sm:text-[21px] text-[#f5f5f7] placeholder:text-[#6e6e73] focus:outline-none"
              />
              <div className="mt-3 flex items-center justify-between gap-3 border-t border-white/[0.08] pt-3">
                <span className="text-[13px] text-[#86868b]">Try typing your own excuse</span>
                <button
                  type="submit"
                  className="pressable shrink-0 cursor-pointer whitespace-nowrap rounded-full bg-[#30d158] px-4 py-1.5 text-[13px] font-semibold text-[#04210b]"
                >
                  Ask AI
                </button>
              </div>
            </div>
          </form>

          <div
            role="status"
            aria-live="polite"
            data-morphing={morphing ? "true" : "false"}
            className={`verdict-morph mt-4 rounded-[20px] p-5 sm:p-6 ${
              verdict.allow ? "bg-[#30d158]/[0.12] ring-1 ring-[#30d158]/30" : "bg-[#ff6961]/[0.12] ring-1 ring-[#ff6961]/30"
            }`}
          >
            <div className="flex items-center gap-2.5 text-[16px] font-semibold">
              <span
                aria-hidden="true"
                className={`size-2.5 rounded-full ${verdict.allow ? "bg-[#30d158]" : "bg-[#ff6961]"}`}
              />
              <span className={verdict.allow ? "text-[#30d158]" : "text-[#ff6961]"}>{verdict.verdict}</span>
            </div>
            <p className="mt-2 text-[18px] leading-[1.5] text-[#f5f5f7] sm:text-[20px]">{verdict.reply}</p>
          </div>
        </div>
      <p className="mx-auto mt-8 max-w-[56ch] text-center text-[14px] leading-[1.6] text-[#a1a1a6]">
        This preview runs in your browser. In Grindset, the AI sees only your reason, the app’s name, why it’s blocked,
        your local time and today’s unlock count.
      </p>
    </div>
  );
}
