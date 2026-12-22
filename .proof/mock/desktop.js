const root = document.querySelector(".recordings");
const desktop = root.querySelector(".desktop");
const app = root.querySelector(".desk-app");
const view = root.querySelector(".desk-view");
const videos = [...view.querySelectorAll("video")];
const buttons = [...root.querySelectorAll(".recordings-list > button:not(.recordings-pause)")];
const pause = root.querySelector(".recordings-pause");
const time = root.querySelector("[data-time]");
const taskDiscord = root.querySelector('[data-app="discord"]');
const taskGrindset = root.querySelector('[data-app="grindset"]');
const reduced = matchMedia("(prefers-reduced-motion: reduce)").matches;

const minutes = (h, m) => h * 60 + m;
const between = (value, low, high) => Math.min(high, Math.max(low, value));

// Each recording says what time it is, so the taskbar agrees with it.
const recordings = [
  { clock: () => minutes(9, 40) },
  { clock: (t) => minutes(9, 41) + between((t - 5.5) / 15, 0, 1) * 25 },
  {
    clock: (t) => (t < 14.55 ? minutes(10, 6) : minutes(10, 7)),
    blocks: true,
    lifts: 14.55,
    // The colour at the recording's own edge, frame by frame, so the cover has no seam.
    edges: [
      [0, "#111113"],
      [2.6, "#0e0e0e"],
      [2.633, "#0a0a0a"],
      [2.667, "#080808"],
      [14.55, "#717171"],
    ],
  },
];

let current = 0;
let paused = reduced;
let seen = true;
let timers = [];
let request = 0;

const later = (ms, run) => timers.push(setTimeout(run, ms));

function setClock(total) {
  const whole = Math.floor(total);
  const hour = Math.floor(whole / 60);
  const text = `${hour > 12 ? hour - 12 : hour}:${String(whole % 60).padStart(2, "0")} ${hour < 12 ? "AM" : "PM"}`;
  if (time.textContent !== text) time.textContent = text;
}

function shape(name) {
  app.dataset.shape = name;
  taskGrindset.dataset.state = name === "away" ? "running" : "active";
}

function discord(state) {
  desktop.dataset.discord = state === "open" ? "open" : "shut";
  taskDiscord.dataset.hover = state === "hover" || state === "pressed";
  taskDiscord.dataset.pressed = state === "pressed";
  taskDiscord.dataset.state = state === "open" ? "active" : state === "running" ? "running" : "";
  if (state === "open") taskGrindset.dataset.state = "running";
}

function pointer(at) {
  if (at) desktop.dataset.pointer = at;
  else delete desktop.dataset.pointer;
}

function reveal(index) {
  videos.forEach((video, i) => (video.dataset.shown = i === index));
  edge(0, index);
}

function edge(at, index = current) {
  const colour = recordings[index].edges?.findLast(([from]) => at >= from)[1] ?? "";
  if (view.dataset.edge !== colour) {
    view.dataset.edge = colour;
    view.style.backgroundColor = colour;
  }
}

function draw() {
  const video = videos[current];
  buttons[current].style.setProperty("--played", `${video.duration ? (video.currentTime / video.duration) * 100 : 0}%`);
  setClock(recordings[current].clock(video.currentTime));
  edge(video.currentTime);
  const { lifts } = recordings[current];
  if (lifts && video.currentTime >= lifts && app.dataset.shape === "cover") {
    shape("small");
    discord("running");
  }
  request = requestAnimationFrame(draw);
}

function start() {
  cancelAnimationFrame(request);
  videos[current].play().catch(() => {});
  draw();
}

function stop() {
  timers.forEach(clearTimeout);
  timers = [];
  cancelAnimationFrame(request);
  videos.forEach((video) => video.pause());
}

function cover() {
  pointer(null);
  reveal(current);
  shape("cover");
  discord("running");
}

function takeOver() {
  setClock(recordings[current].clock(0));
  discord("shut");
  pointer("start");
  shape("away");
  later(120, () => pointer("icon"));
  later(620, () => discord("hover"));
  later(820, () => discord("pressed"));
  later(960, () => discord("open"));
  later(1080, () => pointer("cover"));
  later(1720, () => {
    cover();
    start();
  });
}

function resume() {
  if (paused || !seen) return;
  const { blocks } = recordings[current];
  if (blocks && videos[current].currentTime === 0 && !reduced) takeOver();
  else start();
}

function show(index) {
  stop();
  buttons.forEach((button, i) => {
    button.style.removeProperty("--played");
    button.setAttribute("aria-pressed", i === index);
  });
  current = index;
  videos[index].currentTime = 0;
  pointer(null);
  if (recordings[index].blocks) {
    if (reduced || paused) cover();
  } else {
    discord("shut");
    shape("window");
    reveal(index);
  }
  setClock(recordings[index].clock(0));
  resume();
}

function setPaused(on) {
  const same = paused === on;
  paused = on;
  pause.setAttribute("aria-label", on ? "Play recording" : "Pause recording");
  pause.querySelector("path").setAttribute("d", on ? "M6 4v12l10-6Z" : "M5 4h3.6v12H5zM11.4 4H15v12h-3.6z");
  if (on) stop();
  else if (!same) resume();
}

videos.forEach((video, index) => video.addEventListener("ended", () => show((index + 1) % recordings.length)));
buttons.forEach((button, index) =>
  button.addEventListener("click", () => {
    if (paused) {
      stop();
      paused = false;
      setPaused(false);
    }
    show(index);
  }),
);
pause.addEventListener("click", () => setPaused(!paused));

root.querySelector("[data-date]").textContent = new Date().toLocaleDateString("en-US");

new IntersectionObserver(
  ([entry]) => {
    if (entry.isIntersecting === seen) return;
    seen = entry.isIntersecting;
    if (seen) resume();
    else stop();
  },
  { threshold: 0.35 },
).observe(root);

show(0);
setPaused(reduced);
