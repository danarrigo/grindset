export function earnedMinutes(focusedMinutes: number, ratio = 5): number {
  if (focusedMinutes <= 0 || ratio <= 0) return 0;
  return Math.floor(focusedMinutes / ratio);
}

export type BlockedSite = { id: "youtube" | "x" | "reddit"; name: string; domain: string };

export const blockedSites: readonly BlockedSite[] = [
  { id: "youtube", name: "YouTube", domain: "youtube.com" },
  { id: "x", name: "X", domain: "x.com" },
  { id: "reddit", name: "Reddit", domain: "reddit.com" },
];

export const timeLabel = (date: Date) => date.toLocaleTimeString([], { hour: "numeric", minute: "2-digit" });

export type Block = { label: string; detail: string; done: number };

const lockHoursLength = 3 * 60;

/** Lock hours that always end on a full hour, one to two hours from now. */
export function lockHoursAt(now: Date): Block {
  const end = new Date(now);
  end.setHours(end.getHours() + 2, 0, 0, 0);
  const left = Math.floor((end.getTime() - now.getTime()) / 60_000);
  return {
    label: "Lock hours",
    detail: `${durationText(left)} left · ends ${timeLabel(end)}`,
    done: 1 - left / lockHoursLength,
  };
}

/** Why a site is blocked, worded like the extension's block page. `now` is null until the page knows the time. */
export function blockFor(
  site: BlockedSite,
  session: { left: number; done: number; end: Date | null } | null,
  now: Date | null,
): Block {
  if (site.id === "youtube" && session) {
    const { left, done, end } = session;
    return { label: "Focus session", detail: `${Math.ceil(left / 60)} min left${end ? ` · ends ${timeLabel(end)}` : ""}`, done };
  }
  if (site.id === "reddit") return now ? lockHoursAt(now) : { label: "Lock hours", detail: "", done: 0.5 };
  return { label: "Daily limit reached", detail: "Opens again tomorrow", done: 1 };
}

export type ActivityRange = "today" | "week";

export type ActivityItem = {
  id: string;
  name: string;
  kind: string;
  logo?: string;
  minutes: number;
  limitable: boolean;
};

const todayItems: readonly ActivityItem[] = [
  { id: "code", name: "Visual Studio Code", kind: "Windows app", minutes: 72, limitable: false },
  { id: "youtube", name: "YouTube", kind: "youtube.com", logo: "/logos/youtube.png", minutes: 18, limitable: true },
  { id: "spotify", name: "Spotify", kind: "Windows app", logo: "/logos/spotify.png", minutes: 15, limitable: false },
  { id: "discord", name: "Discord", kind: "Windows app", logo: "/logos/discord.png", minutes: 12, limitable: true },
  { id: "reddit", name: "Reddit", kind: "reddit.com", logo: "/logos/reddit.png", minutes: 6, limitable: true },
];

const weekScale: Record<string, number> = { code: 5.4, youtube: 6.2, spotify: 4.8, discord: 5.1, reddit: 4.5 };

export function activityItems(range: ActivityRange): ActivityItem[] {
  if (range === "today") return [...todayItems];
  return todayItems
    .map((item) => ({ ...item, minutes: Math.round(item.minutes * weekScale[item.id]) }))
    .sort((a, b) => b.minutes - a.minutes);
}

export function durationText(minutes: number): string {
  const total = Math.max(0, Math.round(minutes));
  const hours = Math.floor(total / 60);
  const rest = total % 60;
  if (hours === 0) return `${rest} min`;
  return rest === 0 ? `${hours} hr` : `${hours} hr ${rest} min`;
}

export type DemoDevice = { id: string; name: string; detail: string };

export const otherDevices: readonly DemoDevice[] = [
  { id: "laptop", name: "Work laptop", detail: "Windows · Last contacted 2 hr ago" },
];

export type ScriptedAsk = { chip: string; ask: string; reply: string; minutes: number | null };

export const scriptedAsks: Record<BlockedSite["id"], readonly [ScriptedAsk, ScriptedAsk]> = {
  youtube: [
    {
      chip: "I’m bored",
      ask: "Just 10 minutes of YouTube, I’m bored",
      reply: "That sounds like boredom, not a need. Back to work.",
      minutes: null,
    },
    {
      chip: "Lecture for class",
      ask: "I need the lecture video for today’s problem set",
      reply: "Okay, 25 minutes for that lecture.",
      minutes: 25,
    },
  ],
  x: [
    {
      chip: "What’s trending",
      ask: "Just want to see what’s trending real quick",
      reply: "Trending can wait until your session ends.",
      minutes: null,
    },
    {
      chip: "Outage status",
      ask: "Our team posts the outage status on X, I need it now",
      reply: "Okay, 5 minutes to check the status.",
      minutes: 5,
    },
  ],
  reddit: [
    {
      chip: "One quick scroll",
      ask: "One quick scroll, I’ll be fast",
      reply: "A quick scroll is how the hour goes. Stay with it.",
      minutes: null,
    },
    {
      chip: "Fix a Python error",
      ask: "I need the thread that fixes my Python error",
      reply: "Okay, 10 minutes for that thread.",
      minutes: 10,
    },
  ],
};

export type Budget = { left: number; spent: boolean; using: number | null; step: number };

export const dailyBudget = 30;
export const fullBudget: Budget = { left: dailyBudget, spent: false, using: null, step: 0 };

const budgetApps = [0, 9, 2, 17, 5, 12, 1, 8, 19, 3, 14, 7];
const budgetMinutes = [4, 3, 5, 2, 4, 3, 5, 4];

/** One shared limit: each step another app uses some of it, then all of them shut, then the day starts over. */
export function nextBudget({ left, spent, step }: Budget): Budget {
  if (spent) return fullBudget;
  if (left === 0) return { left, spent: true, using: null, step };
  return {
    left: Math.max(0, left - budgetMinutes[step % budgetMinutes.length]),
    spent: false,
    using: budgetApps[step % budgetApps.length],
    step: step + 1,
  };
}

export const tallyGroups = 5;
export const tallyStrokes = 5;

/** How much of one tally stroke is drawn when `progress` of all of them are, from 0 to 1. */
export function strokeFill(progress: number, index: number): number {
  return Math.min(1, Math.max(0, progress * tallyGroups * tallyStrokes - index));
}
