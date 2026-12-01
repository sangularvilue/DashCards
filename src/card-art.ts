// Draws a printable card as SVG for any code family and drawing style.
import { ANSWER_LETTERS } from './codes';
import { type CodeFamily, cardGrid } from './family';

export type CardStyle = 'square' | 'rounded' | 'dots';

export interface CardArtOptions {
  style?: CardStyle;
  /** Blank margin around the code, in cells. */
  marginCells?: number;
  /** Printed size, e.g. "5.5in". */
  size?: string;
  label?: string;
  /** Corner radius for the rounded style, as a fraction of a cell. */
  radius?: number;
}

function cornerPath(kx: number, ky: number, qx: number, qy: number, R: number): string {
  // Fillet: the region between corner K and a quarter circle of radius R tucked
  // inside it. Its straight sides reach a sliver (E) into the neighbouring black
  // cells, and every piece is drawn clockwise like the cells, so the pieces
  // merge cleanly instead of leaving hairline seams in PDFs and prints.
  const E = 0.04;
  const k: [number, number] = [kx + qx * E, ky + qy * E];
  const a1: [number, number] = [kx - qx * R, ky + qy * E];
  const a: [number, number] = [kx - qx * R, ky];
  const b: [number, number] = [kx, ky - qy * R];
  const b1: [number, number] = [kx + qx * E, ky - qy * R];
  if (qx * qy > 0) {
    return `M${k[0]} ${k[1]}L${a1[0]} ${a1[1]}L${a[0]} ${a[1]}A${R} ${R} 0 0 0 ${b[0]} ${b[1]}L${b1[0]} ${b1[1]}Z`;
  }
  // Mirrored corners: walk the same outline the other way round.
  return `M${k[0]} ${k[1]}L${b1[0]} ${b1[1]}L${b[0]} ${b[1]}A${R} ${R} 0 0 0 ${a[0]} ${a[1]}L${a1[0]} ${a1[1]}Z`;
}

/** One black cell, with its outward-facing corners rounded. Drawn clockwise. */
function cellPath(x: number, y: number, tl: number, tr: number, br: number, bl: number): string {
  let d = `M${x + tl} ${y}H${x + 1 - tr}`;
  if (tr) d += `A${tr} ${tr} 0 0 1 ${x + 1} ${y + tr}`;
  d += `V${y + 1 - br}`;
  if (br) d += `A${br} ${br} 0 0 1 ${x + 1 - br} ${y + 1}`;
  d += `H${x + bl}`;
  if (bl) d += `A${bl} ${bl} 0 0 1 ${x} ${y + 1 - bl}`;
  d += `V${y + tl}`;
  if (tl) d += `A${tl} ${tl} 0 0 1 ${x + tl} ${y}`;
  return d + 'Z';
}

/** All ink as a single path (one outline, so no hairline seams between cells). */
export function codeInk(grid: Uint8Array, size: number, ox: number, oy: number, style: CardStyle, R: number): string {
  const at = (r: number, c: number) => (r < 0 || c < 0 || r >= size || c >= size ? 0 : grid[r * size + c]);
  let d = '';
  for (let r = 0; r < size; r++) {
    for (let c = 0; c < size; c++) {
      const v = at(r, c);
      const x = ox + c;
      const y = oy + r;
      const border = r === 0 || c === 0 || r === size - 1 || c === size - 1;
      if (style === 'dots' && !border) {
        if (v) d += `M${x + 0.5} ${y + 0.06}A0.44 0.44 0 1 1 ${x + 0.5} ${y + 0.94}A0.44 0.44 0 1 1 ${x + 0.5} ${y + 0.06}Z`;
        continue;
      }
      if (style === 'square') {
        if (v) d += `M${x} ${y}h1v1h-1Z`;
        continue;
      }
      const convex = (qx: number, qy: number) => (v && !at(r, c + qx) && !at(r + qy, c) ? R : 0);
      if (v) d += cellPath(x, y, convex(-1, -1), convex(1, -1), convex(1, 1), convex(-1, 1));
      else {
        for (const qx of [-1, 1]) {
          for (const qy of [-1, 1]) {
            if (at(r, c + qx) && at(r + qy, c) && at(r + qy, c + qx)) {
              d += cornerPath(x + (qx > 0 ? 1 : 0), y + (qy > 0 ? 1 : 0), qx, qy, R);
            }
          }
        }
      }
    }
  }
  return d;
}

export function cardArt(f: CodeFamily, card: number, o: CardArtOptions = {}): string {
  const style = o.style ?? 'rounded';
  const m = o.marginCells ?? 2;
  const S = f.size + 2 * m;
  const R = o.radius ?? 0.38;
  const ink = codeInk(cardGrid(f, card), f.size, m, m, style, R);
  const mid = S / 2;
  const edge = m / 2;
  const letter = (L: string, x: number, y: number, rot: number) =>
    `<text transform="translate(${x} ${y}) rotate(${rot})" text-anchor="middle" dominant-baseline="central">${L}</text>`;
  const letters = [
    letter(ANSWER_LETTERS[0], mid, edge, 0),
    letter(ANSWER_LETTERS[1], S - edge, mid, 90),
    letter(ANSWER_LETTERS[2], mid, S - edge, 180),
    letter(ANSWER_LETTERS[3], edge, mid, 270),
  ].join('');
  const label = (o.label ?? String(card)).replace(/[<>&"']/g, '');
  const size = o.size ?? '100%';
  return (
    `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${S} ${S}" width="${size}" height="${size}">` +
    `<rect width="${S}" height="${S}" rx="${0.35}" fill="#fff"/>` +
    `<path d="${ink}" fill="#111"/>` +
    `<g fill="#b9b9b9" font-family="'Avenir Next', 'Segoe UI', Helvetica, Arial, sans-serif" font-weight="600" font-size="${Math.min(0.75, m * 0.36)}">${letters}</g>` +
    `<text x="${0.45}" y="${0.62}" fill="#a2a2a2" font-family="'Avenir Next', 'Segoe UI', Helvetica, Arial, sans-serif" font-size="0.36">${label}</text>` +
    `</svg>`
  );
}
