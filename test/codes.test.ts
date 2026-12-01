// The card codes the download page draws. The apps' reader has its own tests
// (apple/Packages/DashCardsCore); this checks the shared code list itself.
import { describe, expect, it } from 'vitest';
import { DEFAULT_FAMILY } from '../src/codes';
import { cardGrid } from '../src/family';
import { cardSvg } from '../src/card-layout';

const rotate = (g: ArrayLike<number | boolean>, n: number) => {
  const out: boolean[] = [];
  for (let r = 0; r < n; r++) for (let c = 0; c < n; c++) out.push(!!g[(n - 1 - c) * n + r]);
  return out;
};

describe('card codes', () => {
  it('every card differs from every other card in all four turns', () => {
    const n = DEFAULT_FAMILY.size;
    const grids = Array.from({ length: 64 }, (_, i) => Array.from(cardGrid(DEFAULT_FAMILY, i + 1), Boolean));
    const turns = grids.map((g) => [g, rotate(g, n), rotate(rotate(g, n), n), rotate(rotate(rotate(g, n), n), n)]);
    const key = (g: boolean[]) => g.map((b) => (b ? 1 : 0)).join('');
    const seen = new Map<string, number>();
    turns.forEach((ts, card) => ts.forEach((t) => {
      const k = key(t);
      expect(seen.has(k) && seen.get(k) !== card).toBe(false);
      seen.set(k, card);
    }));
  });

  it('draws a card as SVG with its four answer letters', () => {
    const svg = cardSvg(7, { label: 'Ada' });
    expect(svg).toContain('<svg');
    for (const L of ['A', 'B', 'C', 'D']) expect(svg).toContain(`>${L}</text>`);
  });
});
