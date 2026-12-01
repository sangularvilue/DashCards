// A "code family" describes the printed pattern: a square grid of cells, some
// always black (they help the camera find the card), the rest carrying the
// card's identity. Turning the card changes the answer, so every code must be
// distinguishable from every other code in all four rotations.

export type LayoutKind = 'classic' | 'notched';

export interface CodeFamily {
  name: string;
  kind: LayoutKind;
  /** Cells across the printed code (border included, quiet zone excluded). */
  size: number;
  /** size*size, 1 = always black. */
  fixed: Uint8Array;
  /** Indices (row*size+col) of the cells that carry data, in packing order. */
  data: number[];
  /** Packed data bits per card (bit j = data cell j is black). Card n = codes[n-1]. */
  codes: number[];
  /** prefixDist[k-1] = smallest distance among cards 1..k, rotations included. */
  prefixDist: number[];
}

export function fixedMask(kind: LayoutKind, size: number): Uint8Array {
  const m = new Uint8Array(size * size);
  for (let r = 0; r < size; r++) {
    for (let c = 0; c < size; c++) {
      const edge = r === 0 || c === 0 || r === size - 1 || c === size - 1;
      const corner = (r === 0 || r === size - 1) && (c === 0 || c === size - 1);
      if (kind === 'classic' ? edge : corner) m[r * size + c] = 1;
    }
  }
  return m;
}

export function dataCells(fixed: Uint8Array): number[] {
  const out: number[] = [];
  for (let i = 0; i < fixed.length; i++) if (!fixed[i]) out.push(i);
  return out;
}

/** Where cell i goes after one clockwise quarter turn. */
export function rotIndex(i: number, size: number): number {
  const r = Math.floor(i / size);
  const c = i % size;
  return c * size + (size - 1 - r);
}

/** perm[j] = data slot that data slot j moves to after one clockwise turn. */
export function rotationPerm(size: number, data: number[]): number[] {
  const slot = new Map(data.map((cell, j) => [cell, j]));
  return data.map((cell) => slot.get(rotIndex(cell, size))!);
}

export function rotatePacked(code: number, perm: number[]): number {
  let out = 0;
  for (let j = 0; j < perm.length; j++) if ((code >>> j) & 1) out |= 1 << perm[j];
  return out >>> 0;
}

export function popcount(x: number): number {
  x = x - ((x >>> 1) & 0x55555555);
  x = (x & 0x33333333) + ((x >>> 2) & 0x33333333);
  return (((x + (x >>> 4)) & 0x0f0f0f0f) * 0x01010101) >>> 24;
}

/** Full grid for a card (1 = black), printed upright. */
export function cardGrid(f: CodeFamily, card: number): Uint8Array {
  const g = f.fixed.slice();
  const code = f.codes[card - 1];
  f.data.forEach((cell, j) => {
    if ((code >>> j) & 1) g[cell] = 1;
  });
  return g;
}

export interface Matcher {
  family: CodeFamily;
  /** rot[card-1][turns] = packed code after that many clockwise turns. */
  rot: number[][];
}

export function makeMatcher(f: CodeFamily): Matcher {
  const perm = rotationPerm(f.size, f.data);
  const rot = f.codes.map((c) => {
    const r = [c];
    for (let q = 0; q < 3; q++) r.push(rotatePacked(r[q], perm));
    return r;
  });
  return { family: f, rot };
}

export interface Match {
  card: number;
  turns: number;
  /** Cells on the wrong side of the black/white midpoint. */
  errors: number;
  /** Soft cost: sum over data cells of how far each sample is from its expected colour (0..1 each). */
  cost: number;
  /** Cost gap to the next-best different reading (other card, or same card in another rotation). */
  margin: number;
}

/**
 * Compare sampled cells against every code. values[cell] is 0 for black ink,
 * 1 for white paper (normalised from the sampled brightness).
 */
export function matchValues(values: Float32Array, m: Matcher, allowed?: Set<number> | null): Match | null {
  const data = m.family.data;
  let observed = 0;
  for (let j = 0; j < data.length; j++) if (values[data[j]] < 0.5) observed |= 1 << j;
  observed >>>= 0;
  let best: Match | null = null;
  let second = Infinity;
  for (let i = 0; i < m.rot.length; i++) {
    if (allowed && !allowed.has(i + 1)) continue;
    for (let q = 0; q < 4; q++) {
      const code = m.rot[i][q];
      const errors = popcount((observed ^ code) >>> 0);
      let cost = 0;
      for (let j = 0; j < data.length; j++) {
        const v = values[data[j]];
        cost += (code >>> j) & 1 ? v : 1 - v;
      }
      if (!best || cost < best.cost) {
        if (best) second = Math.min(second, best.cost);
        best = { card: i + 1, turns: q, errors, cost, margin: 0 };
      } else if (cost < second) {
        second = cost;
      }
    }
  }
  if (best) best.margin = second - best.cost;
  return best;
}
