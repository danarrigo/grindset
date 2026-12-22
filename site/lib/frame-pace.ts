const sampleSize = 90;
const slowFactor = 1.6;
const fastestRefreshMs = 1000 / 60;

/** Tells when drawing can't keep up: most frames in a row take far longer than the screen's own refresh. */
export class FramePace {
  private frames = 0;
  private slow = 0;
  private readonly limit: number;

  /** `refreshMs` is measured before any drawing, so a 30 Hz screen isn't mistaken for a slow graphics chip. */
  constructor(refreshMs: number) {
    this.limit = Math.max(fastestRefreshMs, refreshMs) * slowFactor;
  }

  isSlow(frameMs: number): boolean {
    this.frames++;
    if (frameMs > this.limit) this.slow++;
    if (this.frames < sampleSize) return false;
    const slow = this.slow > this.frames / 2;
    this.restart();
    return slow;
  }

  restart() {
    this.frames = 0;
    this.slow = 0;
  }
}
