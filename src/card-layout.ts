import { TAG_CELLS, cardCell, DEFAULT_FAMILY } from './codes';
import { cardArt } from './card-art';

/** Blank paper around the code, in cells. The answer letters sit in this margin. */
export const MARGIN_CELLS = 2;
/** Side of the printed card square, in cells. */
export const CARD_CELLS = TAG_CELLS + MARGIN_CELLS * 2;

/** Is the point (u, v), in card cells from the top-left, inked black? */
export function cardInkAt(card: number, u: number, v: number): boolean {
  const tu = u - MARGIN_CELLS;
  const tv = v - MARGIN_CELLS;
  if (tu < 0 || tv < 0 || tu >= TAG_CELLS || tv >= TAG_CELLS) return false;
  const cx = Math.floor(tu);
  const cy = Math.floor(tv);
  if (cx === 0 || cy === 0 || cx === TAG_CELLS - 1 || cy === TAG_CELLS - 1) return true;
  return cardCell(card, cy - 1, cx - 1);
}

/**
 * Margin (in cells) for a printed card of the given side length. The margin must
 * be at least ~2.5cm so a thumb holding the edge doesn't touch the code, and at
 * least one cell so the camera sees blank paper around it.
 */
export function marginCellsFor(cardCm: number): number {
  const THUMB_CM = 2.5;
  const cellCm = (cardCm - 2 * THUMB_CM) / TAG_CELLS;
  return Math.max(1, THUMB_CM / cellCm);
}

export interface CardSvgOptions {
  /** Printed side length in centimetres (sets the margin). */
  cardCm?: number;
  label?: string;
  size?: string;
}

export const CARD_SIZES = {
  /** Two per US Letter page (0.25in printer margins). */
  standard: { inches: 5.25, cm: 13.335, perPage: 2, label: 'Standard (2 per page)' },
  /** One per page, reads about 1.8x farther. */
  large: { inches: 8, cm: 20.32, perPage: 1, label: 'Large (1 per page)' },
} as const;
export type CardSize = keyof typeof CARD_SIZES;

/** The printable card in the chosen style (calm patterns, rounded). */
export function cardSvg(card: number, opts: CardSvgOptions = {}): string {
  return cardArt(DEFAULT_FAMILY, card, {
    style: 'rounded',
    marginCells: marginCellsFor(opts.cardCm ?? 14),
    label: opts.label,
    size: opts.size,
  });
}
