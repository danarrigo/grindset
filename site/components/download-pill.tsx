"use client";

import { useEffect, useState } from "react";
import { DownloadButton, GMark } from "@/components/chrome";
import { Bar } from "@/components/clock";
import { useDemoState } from "@/components/demo-app";
import { sessionDone } from "@/lib/demo-app";
import { clock } from "@/lib/timer";

// Reaches far above the screen, so jumping past a mark counts the same as scrolling past it.
const above = (line: string) => ({ rootMargin: `100000px 0px ${line}` });

/** Keeps the session and the download in reach between the demo and the download section. */
export function DownloadPill() {
  const demo = useDemoState();
  const [past, setPast] = useState(false);
  const [near, setNear] = useState(false);
  const shown = past && !near;

  useEffect(() => {
    const demoEnd = document.querySelector("[data-demo-end]");
    const download = document.getElementById("download");
    if (!demoEnd || !download) return;
    const passed = new IntersectionObserver(([entry]) => setPast(entry.isIntersecting), above("-90%"));
    const reached = new IntersectionObserver(([entry]) => setNear(entry.isIntersecting), above("-38%"));
    passed.observe(demoEnd);
    reached.observe(download);
    return () => {
      passed.disconnect();
      reached.disconnect();
    };
  }, []);

  return (
    <aside aria-label="Download Grindset" inert={!shown} data-shown={shown} className="download-pill">
      <GMark className="size-[22px]" />
      <span aria-hidden="true" className="download-pill-time">
        {clock(demo.seconds)}
      </span>
      <Bar done={sessionDone(demo)} />
      <DownloadButton />
    </aside>
  );
}
