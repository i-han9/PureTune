// All times use the rAF timestamp, not the audio/lyric position.
class VisualTrack {
  private hz = 0;
  private origin = 0;
  private observed = NaN;
  private rendered = 0;
  private slot = 0;
  private draw: ((elapsedSeconds: number) => void) | null = null;

  setRate(hz: number) {
    if (this.hz === hz) return;
    this.hz = Number.isFinite(hz) && hz > 0 ? hz : 0;
    this.observed = NaN;
  }

  setRenderer(draw: VisualTrack['draw']) {
    this.draw = draw;
    this.observed = NaN;
  }

  step(now: number) {
    if (!this.draw || !this.hz) return;
    if (!Number.isFinite(now)) {
      this.observed = NaN;
      return;
    }
    if (now === this.observed) return;
    if (!(now > this.observed) || now - this.observed > 250) {
      // First callback, clock reversal or suspension. Never replay a backlog.
      this.origin = this.observed = this.rendered = now;
      this.slot = 0;
      return;
    }
    this.observed = now;
    // Absolute slots retain fractional frame credit at e.g. 90 Hz on 160 Hz.
    // WebView can quantize the two timestamps to 0.1 ms. Apply the tolerance
    // to the absolute boundary only, never add it to dt or to the next period.
    const slot = Math.floor((now - this.origin + 0.1) * this.hz / 1000 + 1e-7);
    if (slot <= this.slot) return;
    this.slot = slot;
    const dt = (now - this.rendered) / 1000;
    this.rendered = now;
    this.draw(dt);
  }
}

export class VisualScheduler {
  readonly rhythm = new VisualTrack();
  readonly flow = new VisualTrack();

  frame(now: number) {
    this.rhythm.step(now);
    this.flow.step(now);
  }
}
