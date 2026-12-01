// Builds code families. Codes are added greedily in descending distance tiers,
// so the first cards are the most different from each other: a class that uses
// cards 1-25 gets a bigger safety margin than the full set of 64.
import { type CodeFamily, type LayoutKind, dataCells, fixedMask, popcount, rotatePacked, rotationPerm } from './family';

export interface GenOptions {
  kind: LayoutKind;
  size: number;
  count: number;
  seed?: number;
  startDist?: number;
  minDist?: number;
  attemptsPerTier?: number;
  /** Most single cells allowed that touch no cell of their own colour (fewer = chunkier, calmer shapes). */
  maxIsolated?: number;
}

function rng(seed: number) {
  let s = seed >>> 0 || 0x9e3779b9;
  return () => {
    s ^= s << 13;
    s >>>= 0;
    s ^= s >>> 17;
    s ^= s << 5;
    s >>>= 0;
    return s;
  };
}

function gridOf(code: number, fixed: Uint8Array, data: number[]): Uint8Array {
  const g = fixed.slice();
  data.forEach((cell, j) => {
    if ((code >>> j) & 1) g[cell] = 1;
  });
  return g;
}

/** Structural rules that make a pattern easy to find and unlike everyday objects. */
/** Data cells with no same-coloured neighbour (salt-and-pepper specks). */
export function isolatedCells(size: number, grid: Uint8Array, data: number[]): number {
  let n = 0;
  for (const i of data) {
    const r = Math.floor(i / size);
    const c = i % size;
    const v = grid[i];
    let same = false;
    for (const [dr, dc] of [
      [1, 0],
      [-1, 0],
      [0, 1],
      [0, -1],
    ]) {
      const rr = r + dr;
      const cc = c + dc;
      const nv = rr < 0 || cc < 0 || rr >= size || cc >= size ? 0 : grid[rr * size + cc];
      if (nv === v) same = true;
    }
    if (!same) n++;
  }
  return n;
}

export function structureOk(kind: LayoutKind, size: number, grid: Uint8Array, data: number[], maxIsolated = Infinity): boolean {
  if (maxIsolated !== Infinity && isolatedCells(size, grid, data) > maxIsolated) return false;
  let ones = 0;
  for (const c of data) ones += grid[c];
  if (ones < data.length * 0.35 || ones > data.length * 0.65) return false;
  // Enough black/white transitions: avoids big blobs and stripes.
  let trans = 0;
  for (let r = 0; r < size; r++) {
    for (let c = 0; c < size; c++) {
      const v = grid[r * size + c];
      if (c + 1 < size && grid[r * size + c + 1] !== v) trans++;
      if (r + 1 < size && grid[(r + 1) * size + c] !== v) trans++;
    }
  }
  if (trans < data.length * 0.55) return false;
  if (kind === 'notched') {
    // Each side keeps at least half its cells black, so its edge can be measured.
    const need = Math.ceil((size - 2) / 2);
    const sides = [
      (k: number) => k,
      (k: number) => k * size + size - 1,
      (k: number) => (size - 1) * size + k,
      (k: number) => k * size,
    ];
    for (const at of sides) {
      let n = 0;
      for (let k = 1; k < size - 1; k++) n += grid[at(k)];
      if (n < need) return false;
    }
    // All four corners must be joined by black cells, so the card reads as one shape.
    const seen = new Uint8Array(size * size);
    const stack = [0];
    seen[0] = 1;
    while (stack.length) {
      const i = stack.pop()!;
      const r = Math.floor(i / size);
      const c = i % size;
      for (const [dr, dc] of [
        [1, 0],
        [-1, 0],
        [0, 1],
        [0, -1],
      ]) {
        const rr = r + dr;
        const cc = c + dc;
        if (rr < 0 || cc < 0 || rr >= size || cc >= size) continue;
        const j = rr * size + cc;
        if (!seen[j] && grid[j]) {
          seen[j] = 1;
          stack.push(j);
        }
      }
    }
    if (!seen[size - 1] || !seen[size * size - 1] || !seen[(size - 1) * size]) return false;
  }
  return true;
}

export function generateFamily(o: GenOptions): CodeFamily {
  const fixed = fixedMask(o.kind, o.size);
  const data = dataCells(fixed);
  if (data.length > 32) throw new Error('At most 32 data cells are supported.');
  const perm = rotationPerm(o.size, data);
  const next = rng(o.seed ?? 12345);
  const mask = data.length === 32 ? 0xffffffff : (1 << data.length) - 1;
  const start = o.startDist ?? Math.floor(data.length * 0.5);
  const min = o.minDist ?? 3;
  const attempts = o.attemptsPerTier ?? 200_000;
  const codes: number[] = [];
  const allRots: number[] = [];
  const rotsOf = (c: number) => {
    const r = [c];
    for (let q = 0; q < 3; q++) r.push(rotatePacked(r[q], perm));
    return r;
  };
  for (let d = start; d >= min && codes.length < o.count; d--) {
    for (let a = 0; a < attempts && codes.length < o.count; a++) {
      const c = (next() & mask) >>> 0;
      const rs = rotsOf(c);
      let ok = true;
      for (let i = 0; i < 4 && ok; i++) for (let j = i + 1; j < 4; j++) if (popcount((rs[i] ^ rs[j]) >>> 0) < d) ok = false;
      if (!ok) continue;
      for (const x of allRots) {
        if (popcount((x ^ c) >>> 0) < d) {
          ok = false;
          break;
        }
      }
      if (!ok) continue;
      if (!structureOk(o.kind, o.size, gridOf(c, fixed, data), data, o.maxIsolated)) continue;
      codes.push(c);
      allRots.push(...rs);
    }
  }
  return {
    name: `${o.kind}-${o.size}${o.maxIsolated !== undefined ? `-iso${o.maxIsolated}` : ''}`,
    kind: o.kind,
    size: o.size,
    fixed,
    data,
    codes,
    prefixDist: prefixDistances(codes, perm),
  };
}

export function prefixDistances(codes: number[], perm: number[]): number[] {
  const out: number[] = [];
  const seen: number[] = [];
  let cur = Infinity;
  for (const c of codes) {
    const rs = [c];
    for (let q = 0; q < 3; q++) rs.push(rotatePacked(rs[q], perm));
    for (let i = 0; i < 4; i++) for (let j = i + 1; j < 4; j++) cur = Math.min(cur, popcount((rs[i] ^ rs[j]) >>> 0));
    for (const r of rs) for (const s of seen) cur = Math.min(cur, popcount((r ^ s) >>> 0));
    seen.push(...rs);
    out.push(cur);
  }
  return out;
}
