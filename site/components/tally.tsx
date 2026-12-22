"use client";

import { type CSSProperties, useEffect, useRef } from "react";
import { strokeFill, tallyGroups, tallyStrokes } from "@/lib/demo";

const strokes = [
  { x1: 22, y1: 200, x2: 22, y2: 0 },
  { x1: 60, y1: 200, x2: 60, y2: 0 },
  { x1: 98, y1: 200, x2: 98, y2: 0 },
  { x1: 136, y1: 200, x2: 136, y2: 0 },
  { x1: -8, y1: 158, x2: 166, y2: 42 },
];

/** Five focused minutes make one tally group, and one earned minute. Scrolling draws them. */
export function Tally() {
  const root = useRef<HTMLDivElement>(null);

  useEffect(() => {
    const element = root.current;
    if (!element || window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
    const groups = [...element.children] as HTMLElement[];
    let request = 0;
    const draw = () => {
      request = 0;
      const progress = (window.innerHeight * 0.9 - element.getBoundingClientRect().top) / (window.innerHeight * 0.52);
      groups.forEach((group, g) => {
        strokes.forEach((_, s) => group.style.setProperty(`--stroke-${s}`, strokeFill(progress, g * tallyStrokes + s).toFixed(3)));
        group.toggleAttribute("data-done", strokeFill(progress, (g + 1) * tallyStrokes - 1) === 1);
      });
    };
    const queue = () => {
      request ||= requestAnimationFrame(draw);
    };
    draw();
    window.addEventListener("scroll", queue, { passive: true });
    window.addEventListener("resize", queue);
    return () => {
      cancelAnimationFrame(request);
      window.removeEventListener("scroll", queue);
      window.removeEventListener("resize", queue);
    };
  }, []);

  return (
    <div ref={root} role="img" aria-label="Five groups of five tally marks. Each finished group earns one minute." className="tally">
      {Array.from({ length: tallyGroups }, (_, group) => (
        <div key={group} data-done="" className="tally-group">
          <svg viewBox="0 0 158 200">
            {strokes.map((line, s) => {
              const fill = { "--fill": `var(--stroke-${s}, 1)` } as CSSProperties;
              const slash = s === tallyStrokes - 1;
              return (
                <g key={s} style={fill}>
                  <line {...line} pathLength={1} />
                  {slash && <line {...line} pathLength={1} className="tally-glow" />}
                  <line {...line} pathLength={1} className={slash ? "tally-slash" : "tally-stroke"} />
                </g>
              );
            })}
          </svg>
          <p>+1 min</p>
        </div>
      ))}
    </div>
  );
}
