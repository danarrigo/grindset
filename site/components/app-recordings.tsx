"use client";

import { useEffect, useRef, useState } from "react";
import { GMark } from "@/components/chrome";
import { Bar } from "@/components/clock";

const recordings = [
  {
    file: "unlock",
    title: "Ask the AI",
    note: "Refused once, then let through for a team call.",
    label: "Recording of Grindset: asking the AI to open Discord during a focus session, first refused, then allowed for a team call",
    width: 1240,
    height: 1000,
    dark: true,
  },
  {
    file: "earned",
    title: "Earn minutes",
    note: "A 25 minute session, sped up.",
    label: "Recording of Grindset: a 25 minute focus session, sped up, earning 5 minutes for blocked apps",
    width: 1720,
    height: 1120,
    dark: false,
  },
  {
    file: "rules",
    title: "Set a rule",
    note: "One daily limit for all social media.",
    label: "Recording of Grindset: adding one shared daily limit for social media",
    width: 1720,
    height: 1120,
    dark: false,
  },
] as const;

/** The app's recordings in one large window. They play one after another, each filling its own bar. */
export function AppRecordings() {
  const root = useRef<HTMLDivElement>(null);
  const videos = useRef<(HTMLVideoElement | null)[]>([]);
  const buttons = useRef<(HTMLButtonElement | null)[]>([]);
  const [current, setCurrent] = useState(0);
  const [near, setNear] = useState(false);
  const [seen, setSeen] = useState(false);
  const [paused, setPaused] = useState(false);
  const playing = near && seen && !paused;

  useEffect(() => {
    if (!root.current) return;
    setPaused(window.matchMedia("(prefers-reduced-motion: reduce)").matches);
    const loader = new IntersectionObserver(([entry]) => entry.isIntersecting && setNear(true), { rootMargin: "800px" });
    const player = new IntersectionObserver(([entry]) => setSeen(entry.isIntersecting), { threshold: 0.35 });
    loader.observe(root.current);
    player.observe(root.current);
    return () => {
      loader.disconnect();
      player.disconnect();
    };
  }, []);

  useEffect(() => {
    const video = videos.current[current];
    const button = buttons.current[current];
    if (!playing || !video || !button) return;
    let request = 0;
    const draw = () => {
      button.style.setProperty("--played", `${video.duration ? (video.currentTime / video.duration) * 100 : 0}%`);
      request = requestAnimationFrame(draw);
    };
    void video.play().catch(() => {});
    draw();
    return () => {
      cancelAnimationFrame(request);
      video.pause();
    };
  }, [playing, current]);

  function show(index: number) {
    buttons.current[current]?.style.removeProperty("--played");
    const video = videos.current[index];
    if (video) video.currentTime = 0;
    setCurrent(index);
  }

  return (
    <div ref={root} className="recordings">
      <div className="window recordings-window">
        <div className="recordings-chrome">
          <GMark className="size-[17px]" />
          <span aria-hidden="true">Grindset</span>
          <button type="button" aria-label={paused ? "Play recording" : "Pause recording"} onClick={() => setPaused((on) => !on)}>
            <svg viewBox="0 0 20 20" fill="currentColor" aria-hidden="true">
              {paused ? <path d="M6 4v12l10-6Z" /> : <path d="M5 4h3.6v12H5zM11.4 4H15v12h-3.6z" />}
            </svg>
          </button>
        </div>
        <div data-dark={recordings[current].dark} className="recordings-view">
          {recordings.map(({ file, label, width, height }, index) => (
            <video
              key={file}
              ref={(element) => {
                videos.current[index] = element;
              }}
              data-shown={index === current}
              aria-hidden={index !== current}
              aria-label={label}
              width={width}
              height={height}
              src={near ? `/videos/${file}.mp4` : undefined}
              poster={near ? `/videos/${file}.jpg` : undefined}
              preload={index === current ? "auto" : "metadata"}
              muted
              playsInline
              onEnded={() => show((index + 1) % recordings.length)}
            />
          ))}
        </div>
      </div>
      <div role="group" aria-label="App recordings" className="recordings-list">
        {recordings.map(({ file, title, note }, index) => (
          <button
            key={file}
            ref={(element) => {
              buttons.current[index] = element;
            }}
            type="button"
            aria-pressed={index === current}
            onClick={() => {
              setPaused(false);
              show(index);
            }}
          >
            <Bar done={0} className="recordings-bar" />
            <strong>{title}</strong>
            <span>{note}</span>
          </button>
        ))}
      </div>
    </div>
  );
}
