import { CODES, PREFIX_DISTANCE } from './codes-data';

/** Cells per side of the data grid (the printed tag adds a 1-cell black border). */
export const GRID = 5;
/** Cells per side including the black border. */
export const TAG_CELLS = GRID + 2;
/** Highest card number available. Card n uses CODES[n - 1]. */
export const MAX_CARD = CODES.length;
export const ANSWER_LETTERS = ['A', 'B', 'C', 'D'] as const;

/** Rotate a 5x5 code 90 degrees clockwise: the top row becomes the right column. */
export function rot90(code: number): number {
  let out = 0;
  for (let r = 0; r < GRID; r++) {
    for (let c = 0; c < GRID; c++) {
      if ((code >>> (r * GRID + c)) & 1) out |= 1 << (c * GRID + (GRID - 1 - r));
    }
  }
  return out >>> 0;
}

export function popcount(x: number): number {
  x = x - ((x >>> 1) & 0x55555555);
  x = (x & 0x33333333) + ((x >>> 2) & 0x33333333);
  return (((x + (x >>> 4)) & 0x0f0f0f0f) * 0x01010101) >>> 24;
}

/** Cell value (true = black) for card n at data row r, column c, printed upright. */
export function cardCell(card: number, r: number, c: number): boolean {
  return ((CODES[card - 1] >>> (r * GRID + c)) & 1) === 1;
}

import { type CodeFamily, dataCells, fixedMask } from './family';

const CLASSIC_FIXED = fixedMask('classic', TAG_CELLS);
/** The card design: 5x5 data cells inside a black border (see DESIGN.md). */
export const DEFAULT_FAMILY: CodeFamily = {
  name: 'classic-7-calm',
  kind: 'classic',
  size: TAG_CELLS,
  fixed: CLASSIC_FIXED,
  data: dataCells(CLASSIC_FIXED),
  codes: CODES.slice(),
  prefixDist: PREFIX_DISTANCE.slice(),
};
