import type { CSSProperties } from "react";
import { digitOutlines, unitsPerEm } from "@/lib/clock-digits";

export function Bar({ done, className = "" }: { done: number; className?: string }) {
  return (
    <span aria-hidden="true" className={`bar ${className}`} style={{ "--done": `${(done * 100).toFixed(2)}%` } as CSSProperties}>
      <i />
      <b />
    </span>
  );
}

/** The app's timer over its bar. `slot` lets the clock light find it. */
export function Clock({ slot, text, done }: { slot: "hero" | "dock" | "end"; text: string; done: number }) {
  const [minutes, seconds] = text.split(":");
  const left = digitOutlines[text[0]].left / unitsPerEm;
  return (
    <span data-clock={slot} aria-hidden="true" className={`clock clock-${slot}`}>
      <span className="clock-digits">
        <span style={{ "--left": `${-left}em` } as CSSProperties}>
          {minutes}
          <span className="clock-colon">:</span>
          {seconds}
        </span>
      </span>
      <Bar done={done} />
    </span>
  );
}
