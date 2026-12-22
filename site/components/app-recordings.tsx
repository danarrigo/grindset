"use client";

import { useEffect, useLayoutEffect, useRef, useState } from "react";
import { GMark } from "@/components/chrome";
import { Bar } from "@/components/clock";
import { Caption, DiscordWindow, Pointer, Taskbar, type TaskState } from "@/components/recordings-desktop";

const minutes = (hour: number, minute: number) => hour * 60 + minute;
const between = (value: number, low: number, high: number) => Math.min(high, Math.max(low, value));

type Recording = {
  file: string;
  title: string;
  note: string;
  label: string;
  width: number;
  height: number;
  /** What time it is in the recording, in minutes after midnight, so the taskbar agrees with it. */
  clock: (seconds: number) => number;
  /** The block covers the whole desktop until the AI agrees, at `lifts` seconds. */
  lifts?: number;
  /** The colour at the recording's own edge, from each second on, so the cover has no seam. */
  edges?: readonly (readonly [number, string])[];
};

const recordings: readonly Recording[] = [
  {
    file: "rules",
    title: "Set a rule",
    note: "One daily limit for all social media.",
    label: "Recording of Grindset: adding one shared daily limit for social media",
    width: 1720,
    height: 1120,
    clock: () => minutes(9, 40),
  },
  {
    file: "earned",
    title: "Earn minutes",
    note: "A 25 minute session, sped up.",
    label: "Recording of Grindset: a 25 minute focus session, sped up, earning 5 minutes for blocked apps",
    width: 1720,
    height: 1120,
    clock: (t) => minutes(9, 41) + between((t - 5.5) / 15, 0, 1) * 25,
  },
  {
    file: "unlock",
    title: "Ask the AI",
    note: "Refused once, then let through for a team call.",
    label: "Recording of Grindset: asking the AI to open Discord during a focus session, first refused, then allowed for a team call",
    width: 1240,
    height: 1000,
    clock: (t) => (t < 14.55 ? minutes(10, 6) : minutes(10, 7)),
    lifts: 14.55,
    edges: [
      [0, "#111113"],
      [2.6, "#0e0e0e"],
      [2.633, "#0a0a0a"],
      [2.667, "#080808"],
      [14.55, "#717171"],
    ],
  },
];

/** When each step of the intro starts, in ms: Grindset minimizes, the pointer clicks Discord, Discord opens. */
const intro = [0, 120, 620, 820, 960, 1080];
const coverAt = 1720;
/** Steps after the intro: the block covers the desktop, then shrinks to a small window. */
const COVER = intro.length;
const SMALL = COVER + 1;

type Scene = {
  current: number;
  /** For a recording that blocks: a step of the intro, COVER or SMALL. */
  step: number;
  /** The recording in the window, which stays the previous one while the intro runs. */
  shown: number;
  /** Counts picks, so picking the current item again starts it over. */
  run: number;
};

const blocks = (index: number) => recordings[index].lifts !== undefined;

function clockText(total: number) {
  const hour = Math.floor(total / 60);
  return `${hour > 12 ? hour - 12 : hour}:${String(total % 60).padStart(2, "0")} ${hour < 12 ? "AM" : "PM"}`;
}

function edgeAt(index: number, seconds: number) {
  return recordings[index].edges?.findLast(([from]) => seconds >= from)?.[1] ?? "";
}

/** The app's recordings on a drawn Windows desktop. They play one after another, each filling its own bar. */
export function AppRecordings() {
  const root = useRef<HTMLDivElement>(null);
  const view = useRef<HTMLDivElement>(null);
  const videos = useRef<(HTMLVideoElement | null)[]>([]);
  const buttons = useRef<(HTMLButtonElement | null)[]>([]);
  const reduced = useRef(false);
  const [scene, setScene] = useState<Scene>({ current: 0, step: COVER, shown: 0, run: 0 });
  const [clock, setClock] = useState(recordings[0].clock(0));
  const [date, setDate] = useState("");
  const [near, setNear] = useState(false);
  const [seen, setSeen] = useState(false);
  const [paused, setPaused] = useState(false);
  const { current, step, run } = scene;
  const playing = near && seen && !paused;
  const inIntro = blocks(current) && step < COVER;

  useEffect(() => {
    if (!root.current) return;
    reduced.current = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    setPaused(reduced.current);
    setDate(new Date().toLocaleDateString("en-US"));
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
    if (!playing) return;
    if (inIntro) {
      setScene((scene) => ({ ...scene, step: 0 }));
      setClock(recordings[current].clock(0));
      const timers = [
        ...intro.slice(1).map((at, index) => setTimeout(() => setScene((scene) => ({ ...scene, step: index + 1 })), at)),
        setTimeout(() => setScene((scene) => ({ ...scene, step: COVER, shown: scene.current })), coverAt),
      ];
      return () => timers.forEach(clearTimeout);
    }
    const video = videos.current[current];
    const button = buttons.current[current];
    if (!video || !button) return;
    const { clock, lifts } = recordings[current];
    let request = 0;
    let lifted = false;
    const draw = () => {
      const seconds = video.currentTime;
      button.style.setProperty("--played", `${video.duration ? (seconds / video.duration) * 100 : 0}%`);
      setClock(Math.floor(clock(seconds)));
      if (view.current) view.current.style.backgroundColor = edgeAt(current, seconds);
      if (lifts !== undefined && seconds >= lifts && !lifted) {
        lifted = true;
        setScene((scene) => (scene.step === COVER ? { ...scene, step: SMALL } : scene));
      }
      request = requestAnimationFrame(draw);
    };
    void video.play().catch(() => {});
    draw();
    return () => {
      cancelAnimationFrame(request);
      video.pause();
    };
  }, [playing, current, inIntro, run]);

  useLayoutEffect(() => {
    if (!view.current) return;
    const revealed = !blocks(current) || step >= COVER;
    view.current.style.backgroundColor = revealed ? edgeAt(current, videos.current[current]?.currentTime ?? 0) : "";
  }, [current, step]);

  function show(index: number) {
    buttons.current.forEach((button) => button?.style.removeProperty("--played"));
    const video = videos.current[index];
    if (video) video.currentTime = 0;
    const skipIntro = !blocks(index) || reduced.current;
    setScene((scene) => ({
      current: index,
      step: skipIntro ? COVER : 0,
      shown: skipIntro ? index : scene.shown,
      run: scene.run + 1,
    }));
    setClock(recordings[index].clock(0));
  }

  const shape = !blocks(current) ? "window" : step < COVER ? "away" : step === COVER ? "cover" : "small";
  const discord: TaskState = !blocks(current) || step < 4 ? "" : step < COVER ? "active" : "running";
  const pointer = !blocks(current) || step >= COVER ? undefined : step === 0 ? "start" : step < 5 ? "icon" : "cover";

  return (
    <div ref={root} className="recordings">
      <div className="window recordings-desktop" data-discord={discord === "active" ? "open" : "shut"}>
        <DiscordWindow />
        <div className="recordings-window recordings-app" data-shape={shape}>
          <div className="recordings-title" aria-hidden="true">
            <GMark />
            Grindset
            <Caption />
          </div>
          <div ref={view} className="recordings-view">
            {recordings.map(({ file, label, width, height }, index) => (
              <video
                key={file}
                ref={(element) => {
                  videos.current[index] = element;
                }}
                data-shown={index === scene.shown}
                aria-hidden={index !== scene.shown}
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
        <Taskbar
          grindset={shape === "away" ? "running" : "active"}
          discord={discord}
          hover={blocks(current) && (step === 2 || step === 3)}
          pressed={blocks(current) && step === 3}
          time={clockText(clock)}
          date={date}
        />
        <Pointer at={pointer} />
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
        <button
          type="button"
          className="recordings-pause"
          aria-label={paused ? "Play recording" : "Pause recording"}
          onClick={() => setPaused((on) => !on)}
        >
          <svg viewBox="0 0 20 20" fill="currentColor" aria-hidden="true">
            {paused ? <path d="M6 4v12l10-6Z" /> : <path d="M5 4h3.6v12H5zM11.4 4H15v12h-3.6z" />}
          </svg>
        </button>
      </div>
    </div>
  );
}
