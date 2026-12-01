// Turns a stream of raw card reads into one answer per card for a question.
//
// Rules (from the design discussion):
// - Only reads after the question opens count.
// - An answer counts once the card has shown it steadily for STEADY_MS, so a
//   card passing through B on its way from A to C doesn't register B.
// - The last steady answer is kept after the card is lowered.
// - Locking freezes everything.

export const STEADY_MS = 500;
/** A gap longer than this restarts the steadiness clock. */
export const GAP_MS = 1000;

interface CardState {
  candidate: number;
  candidateSince: number;
  lastSeen: number;
  stable: number | null;
  /** When the first steady answer started being shown. */
  firstStableStart: number | null;
  changes: number;
}

export interface TrackedAnswer {
  answer: number;
  /** Milliseconds from opening the question until the student first held up a steady answer. */
  rtMs: number;
  /** How many times the steady answer changed after the first one. */
  changes: number;
}

export class AnswerTracker {
  private cards = new Map<number, CardState>();
  private locked = false;
  readonly openedAt: number;

  constructor(openedAt: number) {
    this.openedAt = openedAt;
  }

  /** Feed one camera frame's reads: [card, answer] pairs seen at time t (ms). */
  ingest(reads: ReadonlyArray<readonly [number, number]>, t: number): boolean {
    if (this.locked || t < this.openedAt) return false;
    let changed = false;
    for (const [card, answer] of reads) {
      let s = this.cards.get(card);
      if (!s) {
        s = { candidate: answer, candidateSince: t, lastSeen: t, stable: null, firstStableStart: null, changes: 0 };
        this.cards.set(card, s);
      }
      if (answer !== s.candidate || t - s.lastSeen > GAP_MS) {
        s.candidate = answer;
        s.candidateSince = t;
      }
      s.lastSeen = t;
      if (t - s.candidateSince >= STEADY_MS && s.stable !== s.candidate) {
        if (s.stable === null) s.firstStableStart = s.candidateSince;
        else s.changes++;
        s.stable = s.candidate;
        changed = true;
      }
    }
    return changed;
  }

  lock(): void {
    this.locked = true;
  }

  get isLocked(): boolean {
    return this.locked;
  }

  answers(): Map<number, TrackedAnswer> {
    const out = new Map<number, TrackedAnswer>();
    for (const [card, s] of this.cards) {
      if (s.stable === null) continue;
      out.set(card, {
        answer: s.stable,
        rtMs: Math.max(0, Math.round((s.firstStableStart ?? this.openedAt) - this.openedAt)),
        changes: s.changes,
      });
    }
    return out;
  }
}
