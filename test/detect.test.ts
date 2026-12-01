import { describe, it, expect } from 'vitest';
import { detect } from '../src/detector/detect';
import { CODES } from '../src/codes-data';
import { rot90, popcount, DEFAULT_FAMILY } from '../src/codes';
import { makeMatcher, matchValues } from '../src/family';
import { renderScene, type CardPlacement } from './render';

describe('code family', () => {
  it('keeps every code, in every rotation, at least 8 cells from every other', () => {
    const all: { card: number; code: number }[] = [];
    for (let i = 0; i < CODES.length; i++) {
      let c = CODES[i];
      for (let q = 0; q < 4; q++) {
        all.push({ card: i + 1, code: c });
        c = rot90(c);
      }
    }
    let min = 99;
    for (let a = 0; a < all.length; a++)
      for (let b = a + 1; b < all.length; b++) min = Math.min(min, popcount(all[a].code ^ all[b].code));
    expect(min).toBeGreaterThanOrEqual(8);
  });

  it('puts the most distinct codes first', () => {
    expect(DEFAULT_FAMILY.prefixDist[23]).toBeGreaterThanOrEqual(9);
    expect(DEFAULT_FAMILY.prefixDist[11]).toBeGreaterThanOrEqual(10);
  });

  it('finds the nearest code from sampled cells', () => {
    const m = makeMatcher(DEFAULT_FAMILY);
    const vals = new Float32Array(49).fill(1);
    const code = (CODES[3] ^ 0b11) >>> 0; // two cells flipped
    DEFAULT_FAMILY.data.forEach((cell, j) => (vals[cell] = (code >>> j) & 1 ? 0 : 1));
    const r = matchValues(vals, m)!;
    expect([r.card, r.errors]).toEqual([4, 2]);
  });
});

describe('detector', () => {
  it('reads every answer orientation with some tilt', () => {
    for (let answer = 0; answer < 4; answer++) {
      for (const tilt of [-20, 0, 17]) {
        const cards: CardPlacement[] = [{ card: 12, answer, cx: 320, cy: 240, size: 160, tilt }];
        const img = renderScene(640, 480, cards, { seed: answer * 10 + tilt + 50, blur: true });
        const d = detect(img, 640, 480);
        expect(d.map((x) => [x.card, x.answer]), `answer ${answer} tilt ${tilt}`).toEqual([[12, answer]]);
      }
    }
  });

  it('reads a full classroom of 30 small cards', () => {
    const cards: CardPlacement[] = [];
    let n = 0;
    for (let row = 0; row < 5; row++) {
      for (let col = 0; col < 6; col++) {
        n++;
        cards.push({
          card: n,
          answer: (n * 7) % 4,
          cx: 110 + col * 210,
          cy: 80 + row * 140,
          size: 70 - row * 6, // back rows are smaller
          tilt: ((n * 37) % 30) - 15,
          keystone: ((n * 13) % 10) / 100,
        });
      }
    }
    const img = renderScene(1280, 720, cards, { seed: 3, blur: true, gradient: 0.35 });
    const t0 = performance.now();
    const d = detect(img, 1280, 720);
    const ms = performance.now() - t0;
    const got = new Map(d.map((x) => [x.card, x.answer]));
    for (const c of cards) expect(got.get(c.card), `card ${c.card}`).toBe(c.answer);
    expect(d.length).toBe(30);
    console.log(`30 cards in 1280x720: ${ms.toFixed(1)} ms`);
  });

  it('reads tiny cards (code about 21px across)', () => {
    const cards: CardPlacement[] = [];
    for (let i = 0; i < 12; i++) {
      cards.push({ card: 40 + i, answer: i % 4, cx: 60 + (i % 6) * 100, cy: 80 + Math.floor(i / 6) * 120, size: 33, tilt: (i % 3) * 6 - 6 });
    }
    const img = renderScene(640, 300, cards, { seed: 11, blur: true });
    const d = detect(img, 640, 300);
    const correct = d.filter((x) => cards.find((c) => c.card === x.card)?.answer === x.answer).length;
    expect(correct).toBeGreaterThanOrEqual(10);
    expect(d.length).toBe(correct); // never a wrong answer
  });

  it('only reports allowed cards when given a roster', () => {
    const cards: CardPlacement[] = [
      { card: 1, answer: 0, cx: 150, cy: 150, size: 120 },
      { card: 2, answer: 1, cx: 450, cy: 150, size: 120 },
    ];
    const img = renderScene(640, 320, cards, { seed: 5 });
    const d = detect(img, 640, 320, { allowed: new Set([2]) });
    expect(d.map((x) => x.card)).toEqual([2]);
  });

  it('finds nothing in frames without cards', () => {
    let false_ = 0;
    for (let seed = 1; seed <= 15; seed++) {
      const img = renderScene(640, 480, [], { seed, noise: 25, bg: [0, 255] });
      false_ += detect(img, 640, 480).length;
    }
    expect(false_).toBe(0);
  });
});
