export type Box = { x: number; y: number; width: number; height: number };
export type ClockPose = { baseline: number; em: number; bar: Box };

export const clamp = (value: number, low = 0, high = 1) => Math.min(high, Math.max(low, value));

export const lerp = (from: number, to: number, t: number) => from + (to - from) * t;

export function smooth(from: number, to: number, value: number): number {
  const t = clamp((value - from) / (to - from));
  return t * t * (3 - 2 * t);
}

export const easeInOut = (t: number) => (t < 0.5 ? 4 * t ** 3 : 1 - (2 - 2 * t) ** 3 / 2);

/** Where the clock is between the hero and the app window. It shrinks early, so it is small by the time it lands. */
export function flightPose(from: ClockPose, to: ClockPose, progress: number): ClockPose {
  const travel = easeInOut(clamp(progress));
  const shrink = easeInOut(clamp(progress * 1.36));
  const baseline = lerp(from.baseline, to.baseline, travel);
  const gap = lerp(from.bar.y - from.baseline, to.bar.y - to.baseline, shrink);
  return {
    baseline,
    em: from.em * (to.em / from.em) ** shrink,
    bar: {
      x: lerp(from.bar.x, to.bar.x, travel),
      y: baseline + gap,
      width: lerp(from.bar.width, to.bar.width, shrink),
      height: lerp(from.bar.height, to.bar.height, shrink),
    },
  };
}
