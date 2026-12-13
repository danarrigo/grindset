export const sessionSeconds = 25 * 60;

export function clock(remaining: number): string {
  const s = Math.max(0, Math.floor(remaining));
  return `${String(Math.floor(s / 60)).padStart(2, "0")}:${String(s % 60).padStart(2, "0")}`;
}

// The demo session restarts once it runs out, so the page never shows 00:00 for long.
export function remainingAt(startRemaining: number, elapsedSeconds: number): number {
  const left = startRemaining - elapsedSeconds;
  return left > 0 ? left : sessionSeconds - ((-left) % sessionSeconds);
}
