export type UnlockPreset = {
  id: string;
  label: string;
  target: string;
  ask: string;
  allow: boolean;
  verdict: string;
  reply: string;
};

export const unlockPresets: readonly UnlockPreset[] = [
  {
    id: "urge",
    label: "Urge",
    target: "youtube.com",
    ask: "Just 5 minutes of YouTube, I deserve it.",
    allow: false,
    verdict: "Denied",
    reply: "A video can wait until your focus session ends.",
  },
  {
    id: "lecture",
    label: "Lecture",
    target: "youtube.com",
    ask: "I need the lecture video for today's problem set.",
    allow: true,
    verdict: "Allowed · 25 min",
    reply: "Okay, 25 minutes for that lecture.",
  },
  {
    id: "message",
    label: "Message",
    target: "linkedin.com",
    ask: "Checking one LinkedIn message from a recruiter.",
    allow: true,
    verdict: "Allowed · 2 min",
    reply: "Okay, 2 minutes for that message.",
  },
];

export type UnlockVerdict = {
  allow: boolean;
  verdict: string;
  reply: string;
};

const realNeedPattern =
  /\b(lecture|assignment|problem set|homework|docs|documentation|tutorial|client|recruiter|invoice|exam|study|class|meeting|bank|2fa|verification|code|deploy|ticket|pull request|pr|boss|manager|professor|email|doctor|flight|order|receipt)\b/i;

const urgePattern =
  /\b(bored|deserve|break|quick scroll|scroll|meme|memes|shorts|reels|tiktok|funny|relax|procrastinat|nothing to do|just 5|just five|background noise|music video|chill)\b/i;

export function evaluateUnlockPreview(rawReason: string): UnlockVerdict {
  const reason = rawReason.trim();
  if (!reason) {
    return {
      allow: false,
      verdict: "Denied",
      reply: "Give a real reason. Empty requests stay shut.",
    };
  }

  const matchedPreset = unlockPresets.find((preset) => preset.ask.toLowerCase() === reason.toLowerCase());
  if (matchedPreset) {
    return {
      allow: matchedPreset.allow,
      verdict: matchedPreset.verdict,
      reply: matchedPreset.reply,
    };
  }

  if (reason.length < 10) {
    return {
      allow: false,
      verdict: "Denied",
      reply: "Say specifically what you need to do before loosening the block.",
    };
  }

  if (realNeedPattern.test(reason) && !urgePattern.test(reason)) {
    const quickCheck = /\b(2fa|verification|recruiter|message|invoice|receipt|bank)\b/i.test(reason);
    return quickCheck
      ? {
          allow: true,
          verdict: "Allowed · 5 min",
          reply: "Okay, 5 minutes for that check. The block returns automatically.",
        }
      : {
          allow: true,
          verdict: "Allowed · 15 min",
          reply: "Sounds like a real task. 15 minutes, then the block returns.",
        };
  }

  return {
    allow: false,
    verdict: "Denied",
    reply: "That reads like an urge. Finish your focus session first.",
  };
}

export const focusDurations = [15, 25, 50, 90, 120] as const;

export function earnedMinutes(focusedMinutes: number, ratio = 5): number {
  if (focusedMinutes <= 0 || ratio <= 0) return 0;
  return Math.floor(focusedMinutes / ratio);
}

export type BlockedSitePreview = {
  id: string;
  label: string;
  domain: string;
  rule: string;
  remaining: string;
};

export const blockedSitePreviews: readonly BlockedSitePreview[] = [
  {
    id: "youtube",
    label: "YouTube",
    domain: "youtube.com",
    rule: "Blocked during focus session",
    remaining: "18 min left in session",
  },
  {
    id: "x",
    label: "X",
    domain: "x.com",
    rule: "All social media · daily budget reached",
    remaining: "0 min left today",
  },
  {
    id: "reddit",
    label: "Reddit",
    domain: "reddit.com",
    rule: "Locked during Lock hours",
    remaining: "Opens at 12:00 PM",
  },
];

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

export type ScriptedAsk = { ask: string; allow: boolean; verdict: string; reply: string };

export const scriptedAsks: Record<string, readonly [ScriptedAsk, ScriptedAsk]> = {
  youtube: [
    {
      ask: "Just 10 minutes of YouTube, I’m bored",
      allow: false,
      verdict: "Denied",
      reply: "That sounds like boredom, not a need. Back to work.",
    },
    {
      ask: "I need the lecture video for today’s problem set",
      allow: true,
      verdict: "Allowed · 25 min",
      reply: "Okay, 25 minutes for that lecture.",
    },
  ],
  x: [
    {
      ask: "Just want to see what’s trending real quick",
      allow: false,
      verdict: "Denied",
      reply: "Trending can wait until your session ends.",
    },
    {
      ask: "Our team posts the outage status on X, I need it now",
      allow: true,
      verdict: "Allowed · 5 min",
      reply: "Okay, 5 minutes to check the status.",
    },
  ],
  reddit: [
    {
      ask: "One quick scroll, I’ll be fast",
      allow: false,
      verdict: "Denied",
      reply: "A quick scroll is how the hour goes. Stay with it.",
    },
    {
      ask: "I need the thread that fixes my Python error",
      allow: true,
      verdict: "Allowed · 10 min",
      reply: "Okay, 10 minutes for that thread.",
    },
  ],
};

export function revealScript(script: string, typed: number): string {
  return script.slice(0, Math.min(Math.max(0, typed), script.length));
}
