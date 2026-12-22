import { capHeight, DigitTrack } from "@/lib/clock-digits";
import { type ClockPose, clamp, easeInOut, flightPose, smooth } from "@/lib/clock-flight";
import type { LightFrame, LightPalette } from "@/lib/clock-light";
import type { LightReply, LightRequest } from "@/lib/clock-light.worker";
import type { DemoApp } from "@/lib/demo-app";
import { FramePace } from "@/lib/frame-pace";
import { clock } from "@/lib/timer";

const palettes: Record<"night" | "day", LightPalette> = {
  night: { ink: [0.961, 0.961, 0.969], ghost: [0.115, 0.12, 0.12], track: [0.149, 0.153, 0.165], go: [0.188, 0.82, 0.345] },
  day: { ink: [0.114, 0.114, 0.122], ghost: [0.8, 0.81, 0.805], track: [0.824, 0.835, 0.827], go: [0.094, 0.455, 0.184] },
};

const introMs = 1900;
const qualitySteps = [1, 0.66, 0.5];

type Mode = "hero" | "docked" | "end";
type Size = { width: number; height: number };
type Layout = {
  /** How far a hero taller than the screen scrolls before it holds still. */
  pin: number;
  /** Scroll position where the clock lands in the app window. */
  land: number;
  hero: ClockPose;
  dock: ClockPose;
  heroSize: Size;
  end: ClockPose;
  endTop: number;
  endSize: Size;
};

function poseOf(element: HTMLElement, originY: number): ClockPose {
  const digits = element.querySelector<HTMLElement>(".clock-digits")!;
  const bar = element.querySelector(".bar")!.getBoundingClientRect();
  const em = Number.parseFloat(getComputedStyle(digits).fontSize);
  return {
    baseline: digits.getBoundingClientRect().top - originY + em * capHeight,
    em,
    bar: { x: bar.left, y: bar.top - originY, width: bar.width, height: bar.height },
  };
}

/**
 * Lights the homepage's clocks and carries the hero clock into the app window on scroll. The page is complete
 * without it: with reduced motion or no graphics chip the clocks stay plain text and `data-phase` is "static".
 */
export function startClockStage(stage: HTMLElement, end: HTMLElement, demo: DemoApp): () => void {
  const find = (root: HTMLElement, selector: string) => root.querySelector<HTMLElement>(selector)!;
  const heroBox = find(stage, ".hero");
  const heroInner = find(stage, ".hero-inner");
  const heroClock = find(stage, "[data-clock='hero']");
  const dockClock = find(stage, "[data-clock='dock']");
  const heroHost = find(stage, ".light-host");
  const endHost = find(end, ".light-host");
  const endClock = find(end, "[data-clock='end']");
  const endSwitch = find(end, "a[href]");

  const dark = window.matchMedia("(prefers-color-scheme: dark)");
  const touch = window.matchMedia("(hover: none)");
  const cleanups: (() => void)[] = [];
  const canvas = document.createElement("canvas");
  let worker: Worker | null = null;
  let stopped = false;
  let busy = false;

  function stop() {
    if (stopped) return;
    stopped = true;
    cleanups.forEach((cleanup) => cleanup());
    worker?.terminate();
    canvas.remove();
    for (const state of ["lit", "awake", "cleared", "measuring"]) stage.removeAttribute(`data-${state}`);
    end.removeAttribute("data-lit");
    stage.dataset.phase = "static";
  }

  function on<T extends EventTarget>(target: T, type: string, listener: (event: Event) => void) {
    target.addEventListener(type, listener, { passive: true });
    cleanups.push(() => target.removeEventListener(type, listener));
  }

  function begin(send: (request: LightRequest) => void, refreshMs: number) {
    const live = new DigitTrack(clock(demo.read().left));
    const parked = new DigitTrack(clock(25 * 60));
    const startedAt = performance.now();
    const swing = { x: 0, y: 0, toX: 0, toY: 0 };
    const pace = new FramePace(refreshMs);
    let layout: Layout;
    let mode: Mode | "" = "";
    let phase = "";
    let request = 0;
    let lastFrame = 0;
    let lastDraw = 0;
    let lastScroll = -1;
    let day = dark.matches ? 0 : 1;
    let running = 1;
    let shown = 0;
    let endLit = 0;
    let endOn = false;
    let quality = 0;

    function measure() {
      stage.dataset.measuring = "";
      const scroll = window.scrollY;
      const screen = Number.parseFloat(getComputedStyle(heroInner).minHeight) || window.innerHeight;
      const pin = Math.max(0, heroBox.offsetHeight - window.innerHeight);
      const dock = poseOf(dockClock, -scroll);
      const endTop = end.getBoundingClientRect().top + scroll;
      layout = {
        pin,
        land: Math.max(pin + 200, dock.bar.y - screen * 0.4),
        hero: poseOf(heroClock, heroBox.getBoundingClientRect().top),
        dock,
        heroSize: { width: heroHost.clientWidth, height: heroHost.clientHeight },
        end: poseOf(endClock, endTop - scroll),
        endTop,
        endSize: { width: endHost.clientWidth, height: endHost.clientHeight },
      };
      stage.style.setProperty("--pin", `${pin}px`);
      stage.removeAttribute("data-measuring");
      lastScroll = -1;
    }

    const queue = () => {
      if (!request) request = requestAnimationFrame(frame);
    };

    function setMode(next: Mode) {
      if (mode === next) return;
      mode = next;
      pace.restart();
      (next === "end" ? endHost : heroHost).append(canvas);
      end.toggleAttribute("data-lit", next === "end");
    }

    function setScroll(progress: number) {
      const next = progress <= 0 ? "hero" : progress < 1 ? "flight" : "docked";
      if (next === "flight" && phase === "docked") demo.show("Focus");
      if (next !== phase) stage.dataset.phase = phase = next;
      const cleared = smooth(0.03, 0.27, progress);
      stage.toggleAttribute("data-cleared", cleared >= 1);
      stage.toggleAttribute("data-awake", progress > 0.94);
      stage.style.setProperty("--cleared", cleared.toFixed(3));
      stage.style.setProperty("--arrive", easeInOut(clamp(progress * 1.02)).toFixed(4));
      stage.style.setProperty("--title", smooth(0.42, 0.72, progress).toFixed(3));
      stage.style.setProperty("--chrome", smooth(0.93, 1, progress).toFixed(3));
    }

    function render(size: Size, lead: number, frame: Omit<LightFrame, "x" | "day" | "swing" | "palette">) {
      const scale = Math.min(window.devicePixelRatio || 1, 2) * qualitySteps[quality];
      busy = true;
      send({
        ...size,
        scale,
        frame: {
          ...frame,
          x: frame.bar.x - lead * frame.em,
          day,
          swing: [swing.x, swing.y],
          palette: palettes[dark.matches ? "night" : "day"],
        },
      });
    }

    function drawHero(now: number, scroll: number, progress: number, dt: number) {
      const session = demo.read();
      live.set(clock(session.left), now);
      running += ((session.running ? 1 : 0) - running) * (1 - Math.exp(-dt / 220));
      shown += (session.done - shown) * (1 - Math.exp(-dt / 160));
      const intro = clamp((now - startedAt) / introMs);
      const wake = intro >= 1 ? 1 : 1 - 2 ** (-10 * intro);
      const flicker = intro < 0.2 ? 0.45 + 0.55 * Math.abs(Math.sin(intro * 70)) : 1;
      const held = Math.min(scroll, layout.pin);
      const from = { ...layout.hero, baseline: layout.hero.baseline - held, bar: { ...layout.hero.bar, y: layout.hero.bar.y - held } };
      const to = { ...layout.dock, baseline: layout.dock.baseline - layout.land, bar: { ...layout.dock.bar, y: layout.dock.bar.y - layout.land } };
      render(layout.heroSize, live.leftBearing(now), {
        ...flightPose(from, to, progress),
        digits: live.at(now),
        lit: shown * wake,
        power: wake * flicker * (1 - smooth(0.2, 0.92, progress)),
        flat: smooth(0.5, 0.98, progress),
        ghost: Math.max(1 - smooth(0, 0.55, intro), (1 - running) * 0.55),
        time: (now - startedAt) / 1000,
      });
    }

    function drawEnd(now: number, scroll: number, dt: number) {
      const seen = scroll + window.innerHeight * 0.75 > layout.endTop + layout.endSize.height * 0.5;
      const full = endOn || (touch.matches && seen);
      const target = full ? 1 : seen ? 0.115 + 0.012 * Math.sin(now / 900) : 0;
      endLit += (target - endLit) * (1 - Math.exp(-dt / (full ? 230 : 480)));
      if (full && endLit > 0.99) endLit = 1;
      render(layout.endSize, parked.leftBearing(now), {
        ...layout.end,
        digits: parked.at(now),
        lit: endLit,
        power: clamp(endLit * 6) * 0.95,
        flat: 0,
        ghost: 1 - smooth(0.05, 0.9, endLit),
        time: (now - startedAt) / 1000,
      });
    }

    function frame(now: number) {
      request = 0;
      const scroll = window.scrollY;
      const gap = now - lastFrame;
      const moved = scroll !== lastScroll;
      if (!moved && gap < 12) return queue();
      const dt = Math.min(64, gap);
      const settled = !moved && now - startedAt > introMs;
      lastFrame = now;
      day += ((dark.matches ? 0 : 1) - day) * (1 - Math.exp(-dt / 90));
      swing.x += (swing.toX - swing.x) * (1 - Math.exp(-dt / 260));
      swing.y += (swing.toY - swing.y) * (1 - Math.exp(-dt / 260));

      const progress = clamp((scroll - layout.pin) / (layout.land - layout.pin));
      if (moved) setScroll(progress);
      lastScroll = scroll;
      setMode(scroll + window.innerHeight > layout.endTop + 40 ? "end" : progress < 1 ? "hero" : "docked");
      if (mode === "docked") return;
      if (busy) return queue();
      if (mode === "hero") drawHero(now, scroll, progress, dt);
      else drawEnd(now, scroll, dt);
      if (settled && pace.isSlow(now - lastDraw) && ++quality === qualitySteps.length) return stop();
      lastDraw = now;
      queue();
    }

    let measuring = 0;
    const remeasure = () => {
      cancelAnimationFrame(measuring);
      measuring = requestAnimationFrame(() => {
        measure();
        queue();
      });
    };
    const observer = new ResizeObserver(remeasure);
    cleanups.push(() => {
      cancelAnimationFrame(request);
      cancelAnimationFrame(measuring);
      observer.disconnect();
    });

    measure();
    [stage, end, document.body].forEach((element) => observer.observe(element));
    on(window, "scroll", queue);
    on(window, "resize", remeasure);
    on(dark, "change", queue);
    on(window, "pointermove", (event) => {
      const { clientX, clientY } = event as PointerEvent;
      swing.toX = (clientX / window.innerWidth - 0.5) * 0.3;
      swing.toY = (clientY / window.innerHeight - 0.5) * 0.05;
    });
    for (const [type, lit] of [["pointerenter", true], ["focus", true], ["pointerleave", false], ["blur", false]] as const) {
      on(endSwitch, type, () => (endOn = lit));
    }
    queue();
  }

  if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) {
    stage.dataset.phase = "static";
    return () => {};
  }

  if (!canvas.transferControlToOffscreen || !window.Worker) {
    stop();
    return () => {};
  }

  const size = Number.parseFloat(getComputedStyle(find(heroClock, ".clock-digits")).fontSize);
  const detail = clamp(Math.round(size * Math.min(window.devicePixelRatio || 1, 2)), 260, 520);
  const refreshes: number[] = [];
  let lastSample = 0;
  let sampling = requestAnimationFrame(function sample(now) {
    if (lastSample) refreshes.push(now - lastSample);
    lastSample = now;
    sampling = requestAnimationFrame(sample);
  });
  cleanups.push(() => cancelAnimationFrame(sampling));

  const offscreen = canvas.transferControlToOffscreen();
  const drawer = new Worker(new URL("./clock-light.worker.ts", import.meta.url), { type: "module" });
  worker = drawer;
  drawer.onmessage = ({ data }: MessageEvent<LightReply>) => {
    if (stopped) return;
    if (data === "failed") return stop();
    if (data === "ready") {
      cancelAnimationFrame(sampling);
      refreshes.sort((a, b) => a - b);
      return begin((request) => drawer.postMessage(request), refreshes[refreshes.length >> 1] ?? Infinity);
    }
    busy = false;
    stage.dataset.lit = "";
  };
  drawer.onerror = stop;
  drawer.postMessage({ canvas: offscreen, detail } satisfies LightRequest, [offscreen]);
  return stop;
}
