"use client";

import { Clock } from "@/components/clock";
import { useDemoState } from "@/components/demo-app";
import { sessionDone } from "@/lib/demo-app";
import { clock } from "@/lib/timer";

export function FocusTimer() {
  const demo = useDemoState();
  const { session, seconds } = demo;

  return (
    <div role="img" aria-label="Example focus session with 18 minutes left">
      <Clock slot="hero" text={clock(seconds)} done={sessionDone(demo)} />
      <div aria-hidden="true" className="clock-meta hero-fade">
        <span>
          <strong>{session ? "Focus session" : "Session ended"}</strong> · YouTube, X and Reddit stay shut
        </span>
        {session && <span>{Math.ceil(seconds / 60)} min left</span>}
      </div>
    </div>
  );
}
