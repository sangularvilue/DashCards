import { describe, it, expect } from 'vitest';
import { AnswerTracker } from '../src/tracker';

function feed(t: AnswerTracker, card: number, answer: number, from: number, to: number, step = 100) {
  for (let ms = from; ms <= to; ms += step) t.ingest([[card, answer]], ms);
}

describe('AnswerTracker', () => {
  it('counts an answer only after it is held steady', () => {
    const t = new AnswerTracker(0);
    feed(t, 5, 0, 1000, 1400);
    expect(t.answers().size).toBe(0);
    feed(t, 5, 0, 1500, 1500);
    expect(t.answers().get(5)).toEqual({ answer: 0, rtMs: 1000, changes: 0 });
  });

  it('ignores letters passed through while turning the card', () => {
    const t = new AnswerTracker(0);
    feed(t, 3, 0, 0, 800); // A steady
    feed(t, 3, 1, 900, 1100); // B for 200ms while rotating
    feed(t, 3, 2, 1200, 1800); // C steady
    const a = t.answers().get(3)!;
    expect(a.answer).toBe(2);
    expect(a.changes).toBe(1);
  });

  it('keeps the last steady answer after the card goes down', () => {
    const t = new AnswerTracker(0);
    feed(t, 9, 3, 0, 700);
    t.ingest([], 5000);
    expect(t.answers().get(9)?.answer).toBe(3);
  });

  it('ignores reads from before the question opened', () => {
    const t = new AnswerTracker(10000);
    feed(t, 2, 1, 9000, 9900);
    feed(t, 2, 1, 10000, 10300);
    expect(t.answers().size).toBe(0);
  });

  it('needs a fresh steady period after a long gap', () => {
    const t = new AnswerTracker(0);
    feed(t, 4, 2, 0, 300);
    feed(t, 4, 2, 2000, 2300); // 300ms visible again after a gap: not steady yet
    expect(t.answers().size).toBe(0);
  });

  it('freezes answers when locked', () => {
    const t = new AnswerTracker(0);
    feed(t, 1, 0, 0, 600);
    t.lock();
    feed(t, 1, 3, 700, 2000);
    expect(t.answers().get(1)?.answer).toBe(0);
  });
});
