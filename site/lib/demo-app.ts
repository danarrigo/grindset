export type DemoTab = "Focus" | "Activity" | "Rules" | "Devices";
export type DemoSession = { minutes: number; startedAt: number };

export type DemoState = {
  session: DemoSession | null;
  picked: number;
  focusedBefore: number;
  tab: DemoTab;
  /** Whole seconds on the clock: time left in a session, or the picked length. */
  seconds: number;
};

export type DemoApp = ReturnType<typeof createDemoApp>;

const startMinutes = 25;
const startElapsed = 7;

const sessionSeconds = ({ session, seconds }: DemoState) => (session ? Math.max(0, session.minutes * 60 - seconds) : 0);

/** How far through the session the clock is, from 0 to 1. */
export const sessionDone = (state: DemoState) => (state.session ? sessionSeconds(state) / (state.session.minutes * 60) : 0);

export const focusedToday = (state: DemoState) => state.focusedBefore + Math.floor(sessionSeconds(state) / 60);

/** The example Grindset the homepage runs. The hero, the app window and the download pill all show this one session. */
export function createDemoApp(now: () => number = () => performance.now()) {
  const initial: DemoState = {
    session: { minutes: startMinutes, startedAt: now() - startElapsed * 60_000 },
    picked: startMinutes,
    focusedBefore: 8,
    tab: "Focus",
    seconds: (startMinutes - startElapsed) * 60,
  };
  let state = initial;
  const listeners = new Set<() => void>();
  let ticking: ReturnType<typeof setInterval> | undefined;

  const elapsed = (session: DemoSession) => Math.max(0, (now() - session.startedAt) / 1000);

  function read(source = state) {
    const { session, picked } = source;
    const total = (session?.minutes ?? picked) * 60;
    const left = session ? Math.max(0, total - elapsed(session)) : total;
    return { left, done: Math.min(1, Math.max(0, (total - left) / total)), running: session !== null };
  }

  function update(patch: Partial<DemoState>) {
    const next = { ...state, ...patch };
    next.seconds = Math.floor(read(next).left);
    state = next;
    listeners.forEach((listener) => listener());
  }

  function tick() {
    const { session } = state;
    const { left } = read();
    if (session && left === 0) {
      update({ session: { ...session, startedAt: now() }, focusedBefore: state.focusedBefore + session.minutes });
    } else if (Math.floor(left) !== state.seconds) {
      update({});
    }
  }

  return {
    get: () => state,
    getInitial: () => initial,
    read,
    subscribe(listener: () => void) {
      listeners.add(listener);
      if (!ticking && !window.matchMedia("(prefers-reduced-motion: reduce)").matches) ticking = setInterval(tick, 250);
      return () => {
        listeners.delete(listener);
        if (listeners.size > 0) return;
        clearInterval(ticking);
        ticking = undefined;
      };
    },
    show: (tab: DemoTab) => {
      if (tab !== state.tab) update({ tab });
    },
    pick: (picked: number) => update({ picked }),
    start: () => update({ session: { minutes: state.picked, startedAt: now() } }),
    end: () => update({ session: null, focusedBefore: focusedToday(state) }),
  };
}
