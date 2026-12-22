"use client";

import { useEffect, useRef } from "react";
import { useDemoApp } from "@/components/demo-app";
import { startClockStage } from "@/lib/clock-stage";

/** Holds the hero and the demo, so the hero's clock can fly from one into the other. */
export function ClockStage({ children }: { children: React.ReactNode }) {
  const demo = useDemoApp();
  const stage = useRef<HTMLDivElement>(null);

  useEffect(() => {
    const end = document.querySelector<HTMLElement>("[data-light-end]");
    if (!stage.current || !end) return;
    return startClockStage(stage.current, end, demo);
  }, [demo]);

  return (
    <div ref={stage} className="stage">
      <div aria-hidden="true" className="light-host" />
      {children}
    </div>
  );
}
