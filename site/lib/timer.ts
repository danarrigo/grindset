export function clock(remaining: number): string {
  const s = Math.max(0, Math.floor(remaining));
  return `${String(Math.floor(s / 60)).padStart(2, "0")}:${String(s % 60).padStart(2, "0")}`;
}
