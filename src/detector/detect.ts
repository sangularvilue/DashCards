// Finds printed answer cards in a grayscale frame.
//
// Pipeline: local min/max threshold -> connected dark regions -> convex hull ->
// quadrilateral -> refine edges -> sample the cell grid -> match the code.
// Everything here is plain TypeScript so it runs in a Web Worker on any device.

import { DEFAULT_FAMILY } from '../codes';
import { type CodeFamily, type Matcher, makeMatcher, matchValues } from '../family';

export type Point = [number, number];

export interface Detection {
  card: number;
  /** 0..3 for A..D: the letter on the edge that is pointing up. */
  answer: number;
  /** Cells that disagreed with the card's code (0 = perfect read). */
  errors: number;
  /** How much better this reading fits than the next-best one (higher = surer). */
  margin: number;
  /** Tag corners in image pixels, clockwise. */
  corners: Point[];
}

export interface DetectOptions {
  /** Only report these card numbers (the class roster). */
  allowed?: Set<number> | null;
  /** Smallest tag side, in pixels, worth trying to read. */
  minSize?: number;
  /** Smallest brightness difference between paper and ink. */
  minContrast?: number;
  /** If given, counts why candidate regions were rejected (for tuning). */
  debug?: Record<string, number>;
  /** Which printed design to look for. */
  family?: CodeFamily;
  /** How strict to be before accepting a reading. */
  policy?: MatchPolicy;
}

export interface MatchPolicy {
  /** Reject readings with more mismatched cells than this. */
  maxErrors: number;
  /** Reject readings that beat the runner-up by less than this (soft cost units). */
  minMargin: number;
}

/**
 * Accept up to 3 mismatched cells, but only when the reading beats the
 * runner-up clearly. In the design study this read ~20% farther than a plain
 * 2-cell limit with no wrong answers (see DESIGN.md).
 */
export const DEFAULT_POLICY: MatchPolicy = { maxErrors: 3, minMargin: 1.5 };

export function rgbaToGray(rgba: Uint8ClampedArray | Uint8Array, w: number, h: number): Uint8Array {
  const n = w * h;
  const g = new Uint8Array(n);
  for (let i = 0, j = 0; i < n; i++, j += 4) {
    g[i] = (rgba[j] * 77 + rgba[j + 1] * 150 + rgba[j + 2] * 29) >> 8;
  }
  return g;
}

const TILE = 4;

/** 1 = dark ink, 0 = paper or not enough contrast to tell. */
function threshold(gray: Uint8Array, w: number, h: number, minContrast: number): Uint8Array {
  const tw = Math.ceil(w / TILE);
  const th = Math.ceil(h / TILE);
  const tmin = new Uint8Array(tw * th).fill(255);
  const tmax = new Uint8Array(tw * th);
  for (let y = 0; y < h; y++) {
    const trow = ((y / TILE) | 0) * tw;
    const row = y * w;
    for (let x = 0; x < w; x++) {
      const v = gray[row + x];
      const t = trow + ((x / TILE) | 0);
      if (v < tmin[t]) tmin[t] = v;
      if (v > tmax[t]) tmax[t] = v;
    }
  }
  // Widen each tile's range with its neighbours so edges between tiles behave.
  const dmin = new Uint8Array(tw * th);
  const dmax = new Uint8Array(tw * th);
  for (let ty = 0; ty < th; ty++) {
    for (let tx = 0; tx < tw; tx++) {
      let lo = 255;
      let hi = 0;
      for (let dy = -1; dy <= 1; dy++) {
        const yy = ty + dy;
        if (yy < 0 || yy >= th) continue;
        for (let dx = -1; dx <= 1; dx++) {
          const xx = tx + dx;
          if (xx < 0 || xx >= tw) continue;
          const k = yy * tw + xx;
          if (tmin[k] < lo) lo = tmin[k];
          if (tmax[k] > hi) hi = tmax[k];
        }
      }
      dmin[ty * tw + tx] = lo;
      dmax[ty * tw + tx] = hi;
    }
  }
  const bin = new Uint8Array(w * h);
  for (let y = 0; y < h; y++) {
    const trow = ((y / TILE) | 0) * tw;
    const row = y * w;
    for (let x = 0; x < w; x++) {
      const t = trow + ((x / TILE) | 0);
      const lo = dmin[t];
      const hi = dmax[t];
      if (hi - lo < minContrast) continue;
      if (gray[row + x] * 2 < lo + hi) bin[row + x] = 1;
    }
  }
  return bin;
}

interface Blob {
  root: number;
  count: number;
  minx: number;
  maxx: number;
  miny: number;
  maxy: number;
}

/** Label 4-connected regions of pixels equal to `target`. Returns per-pixel root labels and region stats. */
function components(bin: Uint8Array, w: number, h: number, target: 0 | 1): { labels: Int32Array; blobs: Blob[] } {
  const labels = new Int32Array(w * h);
  let parent = new Int32Array(1024);
  let next = 1;
  const find = (a: number): number => {
    while (parent[a] !== a) {
      parent[a] = parent[parent[a]];
      a = parent[a];
    }
    return a;
  };
  for (let y = 0; y < h; y++) {
    const row = y * w;
    for (let x = 0; x < w; x++) {
      const i = row + x;
      if (bin[i] !== target) continue;
      const left = x > 0 ? labels[i - 1] : 0;
      const up = y > 0 ? labels[i - w] : 0;
      if (!left && !up) {
        if (next >= parent.length) {
          const p = new Int32Array(parent.length * 2);
          p.set(parent);
          parent = p;
        }
        parent[next] = next;
        labels[i] = next++;
      } else if (left && up && left !== up) {
        const a = find(left);
        const b = find(up);
        if (a !== b) {
          if (a < b) parent[b] = a;
          else parent[a] = b;
        }
        labels[i] = a < b ? a : b;
      } else {
        labels[i] = left || up;
      }
    }
  }
  const stats = new Map<number, Blob>();
  for (let y = 0; y < h; y++) {
    const row = y * w;
    for (let x = 0; x < w; x++) {
      const i = row + x;
      const l = labels[i];
      if (!l) continue;
      const r = find(l);
      labels[i] = r;
      let b = stats.get(r);
      if (!b) {
        b = { root: r, count: 0, minx: x, maxx: x, miny: y, maxy: y };
        stats.set(r, b);
      }
      b.count++;
      if (x < b.minx) b.minx = x;
      if (x > b.maxx) b.maxx = x;
      if (y < b.miny) b.miny = y;
      if (y > b.maxy) b.maxy = y;
    }
  }
  return { labels, blobs: [...stats.values()] };
}

function cross(o: Point, a: Point, b: Point): number {
  return (a[0] - o[0]) * (b[1] - o[1]) - (a[1] - o[1]) * (b[0] - o[0]);
}

function convexHull(points: Point[]): Point[] {
  if (points.length < 3) return points.slice();
  const pts = points.slice().sort((a, b) => a[0] - b[0] || a[1] - b[1]);
  const lower: Point[] = [];
  for (const p of pts) {
    while (lower.length >= 2 && cross(lower[lower.length - 2], lower[lower.length - 1], p) <= 0) lower.pop();
    lower.push(p);
  }
  const upper: Point[] = [];
  for (let i = pts.length - 1; i >= 0; i--) {
    const p = pts[i];
    while (upper.length >= 2 && cross(upper[upper.length - 2], upper[upper.length - 1], p) <= 0) upper.pop();
    upper.push(p);
  }
  upper.pop();
  lower.pop();
  return lower.concat(upper);
}

function polyArea(p: Point[]): number {
  let s = 0;
  for (let i = 0; i < p.length; i++) {
    const a = p[i];
    const b = p[(i + 1) % p.length];
    s += a[0] * b[1] - b[0] * a[1];
  }
  return s / 2;
}

/** Pick the four hull points that best describe a quadrilateral. */
function hullToQuad(hull: Point[]): Point[] | null {
  if (hull.length < 4) return null;
  let bi = 0;
  let bj = 1;
  let bd = -1;
  for (let i = 0; i < hull.length; i++) {
    for (let j = i + 1; j < hull.length; j++) {
      const dx = hull[i][0] - hull[j][0];
      const dy = hull[i][1] - hull[j][1];
      const d = dx * dx + dy * dy;
      if (d > bd) {
        bd = d;
        bi = i;
        bj = j;
      }
    }
  }
  const p1 = hull[bi];
  const p2 = hull[bj];
  let pos: Point | null = null;
  let neg: Point | null = null;
  let posD = 0;
  let negD = 0;
  for (const p of hull) {
    const c = cross(p1, p2, p);
    if (c > posD) {
      posD = c;
      pos = p;
    } else if (c < negD) {
      negD = c;
      neg = p;
    }
  }
  if (!pos || !neg) return null;
  let quad: Point[] = [p1, pos, p2, neg];
  if (polyArea(quad) < 0) quad = [p1, neg, p2, pos];
  return quad;
}

function lineIntersect(a: Line, b: Line): Point | null {
  // Lines as n·x = d with unit normal n.
  const det = a.nx * b.ny - a.ny * b.nx;
  if (Math.abs(det) < 1e-9) return null;
  return [(a.d * b.ny - a.ny * b.d) / det, (a.nx * b.d - a.d * b.nx) / det];
}

interface Line {
  nx: number;
  ny: number;
  d: number;
}

/** Fit each side to nearby boundary points, then intersect neighbouring sides. */
function refineQuad(quad: Point[], edgePts: Point[]): Point[] {
  const cx = (quad[0][0] + quad[1][0] + quad[2][0] + quad[3][0]) / 4;
  const cy = (quad[0][1] + quad[1][1] + quad[2][1] + quad[3][1]) / 4;
  const lines: Line[] = [];
  for (let k = 0; k < 4; k++) {
    const a = quad[k];
    const b = quad[(k + 1) % 4];
    const dx = b[0] - a[0];
    const dy = b[1] - a[1];
    const len = Math.hypot(dx, dy);
    if (len < 1) return quad;
    const ux = dx / len;
    const uy = dy / len;
    let nx = -uy;
    let ny = ux;
    const tol = Math.max(1.5, len * 0.04);
    let sx = 0;
    let sy = 0;
    let n = 0;
    const sel: Point[] = [];
    for (const p of edgePts) {
      const rx = p[0] - a[0];
      const ry = p[1] - a[1];
      const t = (rx * ux + ry * uy) / len;
      if (t < 0.12 || t > 0.88) continue;
      if (Math.abs(rx * nx + ry * ny) > tol) continue;
      sel.push(p);
      sx += p[0];
      sy += p[1];
      n++;
    }
    let mx = (a[0] + b[0]) / 2;
    let my = (a[1] + b[1]) / 2;
    if (n >= 4) {
      mx = sx / n;
      my = sy / n;
      let sxx = 0;
      let sxy = 0;
      let syy = 0;
      for (const p of sel) {
        const ex = p[0] - mx;
        const ey = p[1] - my;
        sxx += ex * ex;
        sxy += ex * ey;
        syy += ey * ey;
      }
      // Direction of the line = principal eigenvector of the scatter matrix.
      const theta = 0.5 * Math.atan2(2 * sxy, sxx - syy);
      const lx = Math.cos(theta);
      const ly = Math.sin(theta);
      nx = -ly;
      ny = lx;
    }
    // Point the normal outward, then push the line half a pixel out: boundary
    // pixel centres sit just inside the true edge.
    if ((mx - cx) * nx + (my - cy) * ny < 0) {
      nx = -nx;
      ny = -ny;
    }
    lines.push({ nx, ny, d: mx * nx + my * ny + 0.5 });
  }
  const out: Point[] = [];
  for (let k = 0; k < 4; k++) {
    const p = lineIntersect(lines[(k + 3) % 4], lines[k]);
    if (!p) return quad;
    const moved = Math.hypot(p[0] - quad[k][0], p[1] - quad[k][1]);
    const side = Math.hypot(quad[(k + 1) % 4][0] - quad[k][0], quad[(k + 1) % 4][1] - quad[k][1]);
    if (moved > 3 + side * 0.08) return quad;
    out.push(p);
  }
  return out;
}

/** Homography taking (0,0),(1,0),(1,1),(0,1) scaled by `size` to the four points. */
export function homography(dst: Point[], size: number): number[] {
  const src: Point[] = [
    [0, 0],
    [size, 0],
    [size, size],
    [0, size],
  ];
  return homographyFrom(src, dst);
}

export function homographyFrom(src: Point[], dst: Point[]): number[] {
  const A: number[][] = [];
  for (let i = 0; i < 4; i++) {
    const [x, y] = src[i];
    const [u, v] = dst[i];
    A.push([x, y, 1, 0, 0, 0, -u * x, -u * y, u]);
    A.push([0, 0, 0, x, y, 1, -v * x, -v * y, v]);
  }
  // Gaussian elimination with partial pivoting on the 8x9 augmented matrix.
  for (let c = 0; c < 8; c++) {
    let p = c;
    for (let r = c + 1; r < 8; r++) if (Math.abs(A[r][c]) > Math.abs(A[p][c])) p = r;
    [A[c], A[p]] = [A[p], A[c]];
    const piv = A[c][c];
    if (Math.abs(piv) < 1e-12) return [1, 0, 0, 0, 1, 0, 0, 0, 1];
    for (let k = c; k < 9; k++) A[c][k] /= piv;
    for (let r = 0; r < 8; r++) {
      if (r === c) continue;
      const f = A[r][c];
      if (f === 0) continue;
      for (let k = c; k < 9; k++) A[r][k] -= f * A[c][k];
    }
  }
  return [A[0][8], A[1][8], A[2][8], A[3][8], A[4][8], A[5][8], A[6][8], A[7][8], 1];
}

export function applyH(H: number[], x: number, y: number): Point {
  const w = H[6] * x + H[7] * y + H[8];
  return [(H[0] * x + H[1] * y + H[2]) / w, (H[3] * x + H[4] * y + H[5]) / w];
}

function bilinear(gray: Uint8Array, w: number, h: number, x: number, y: number): number {
  if (x < 0 || y < 0 || x > w - 1.001 || y > h - 1.001) return -1;
  const x0 = x | 0;
  const y0 = y | 0;
  const fx = x - x0;
  const fy = y - y0;
  const i = y0 * w + x0;
  const a = gray[i];
  const b = gray[i + 1];
  const c = gray[i + w];
  const d = gray[i + w + 1];
  return a + (b - a) * fx + (c - a) * fy + (a - b - c + d) * fx * fy;
}

const OFFS: Point[] = [
  [0, 0],
  [-0.22, -0.22],
  [0.22, -0.22],
  [-0.22, 0.22],
  [0.22, 0.22],
];

function sampleCell(gray: Uint8Array, w: number, h: number, H: number[], cx: number, cy: number): number {
  let s = 0;
  for (const [ox, oy] of OFFS) {
    const [x, y] = applyH(H, cx + 0.5 + ox, cy + 0.5 + oy);
    const v = bilinear(gray, w, h, x, y);
    if (v < 0) return -1;
    s += v;
  }
  return s / OFFS.length;
}

function median(a: number[]): number {
  const s = a.slice().sort((x, y) => x - y);
  return s[s.length >> 1];
}

/**
 * Sample every cell of the code plus a ring just outside it, normalise to
 * 0 (ink) .. 1 (paper), and check the always-black cells and the blank margin.
 */
function sampleCode(
  gray: Uint8Array,
  w: number,
  h: number,
  quad: Point[],
  fam: CodeFamily,
  minContrast: number,
  dbg?: Record<string, number>,
): Float32Array | null {
  const fail = (why: string) => {
    if (dbg) dbg[why] = (dbg[why] ?? 0) + 1;
    return null;
  };
  const S = fam.size;
  const H = homography(quad, S);
  const raw = new Float32Array(S * S);
  const fixedVals: number[] = [];
  for (let i = 0; i < S * S; i++) {
    const v = sampleCell(gray, w, h, H, i % S, (i / S) | 0);
    if (v < 0) return null;
    raw[i] = v;
    if (fam.fixed[i]) fixedVals.push(v);
  }
  const outside: number[] = [];
  for (let k = 0; k < S; k++) {
    for (const [cx, cy] of [
      [k, -1],
      [k, S],
      [-1, k],
      [S, k],
    ] as Point[]) {
      const v = sampleCell(gray, w, h, H, cx, cy);
      if (v < 0) return null;
      outside.push(v);
    }
  }
  // Ink level: the darkest 40% of cells are ink in every design (border and
  // corners plus about half the data cells), and they are more numerous and
  // less blur-affected than the fixed cells alone.
  const sorted = Array.from(raw).sort((a, b) => a - b);
  const dark = sorted.slice(0, Math.max(4, Math.floor(sorted.length * 0.4)));
  const black = dark[dark.length >> 1];
  const white = median(outside);
  if (white - black < minContrast) return fail('contrast');
  const thr = (black + white) / 2;
  let badFixed = 0;
  for (const v of fixedVals) if (v > thr) badFixed++;
  if (badFixed > (fam.kind === 'classic' ? 3 : 1)) return fail('border');
  let badOutside = 0;
  for (const v of outside) if (v < thr) badOutside++;
  if (badOutside > outside.length * 0.3) return fail('outside');
  const span = white - black;
  const vals = new Float32Array(S * S);
  for (let i = 0; i < S * S; i++) {
    const v = (raw[i] - black) / span;
    vals[i] = v < 0 ? 0 : v > 1 ? 1 : v;
  }
  return vals;
}

const matchers = new WeakMap<CodeFamily, Matcher>();
function matcherFor(f: CodeFamily): Matcher {
  let m = matchers.get(f);
  if (!m) {
    m = makeMatcher(f);
    matchers.set(f, m);
  }
  return m;
}

/** Which letter (0..3) is on the edge pointing up, given the matched rotation. */
function answerFromTurns(quad: Point[], turns: number): number {
  const cx = (quad[0][0] + quad[1][0] + quad[2][0] + quad[3][0]) / 4;
  const cy = (quad[0][1] + quad[1][1] + quad[2][1] + quad[3][1]) / 4;
  let topEdge = 0;
  let best = -Infinity;
  for (let e = 0; e < 4; e++) {
    const a = quad[e];
    const b = quad[(e + 1) % 4];
    const mx = (a[0] + b[0]) / 2 - cx;
    const my = (a[1] + b[1]) / 2 - cy;
    const up = -my / (Math.hypot(mx, my) || 1);
    if (up > best) {
      best = up;
      topEdge = e;
    }
  }
  // The printed card's A edge sits on frame edge `turns`; letters go clockwise.
  return (topEdge - turns + 4) % 4;
}

/** Most outlines per frame to try the straight-side fallback on. */
const FALLBACK_LIMIT = 40;

/** Split outline pixels (flat x,y list) into 8-connected chains. */
function splitChains(flat: number[], w: number): Point[][] {
  const n = flat.length / 2;
  const index = new Map<number, number>();
  for (let k = 0; k < n; k++) index.set(flat[2 * k + 1] * w + flat[2 * k], k);
  const parent = new Int32Array(n);
  for (let k = 0; k < n; k++) parent[k] = k;
  const find = (a: number): number => {
    while (parent[a] !== a) {
      parent[a] = parent[parent[a]];
      a = parent[a];
    }
    return a;
  };
  for (let k = 0; k < n; k++) {
    const x = flat[2 * k];
    const y = flat[2 * k + 1];
    for (const [dx, dy] of [
      [1, 0],
      [-1, 1],
      [0, 1],
      [1, 1],
    ]) {
      const j = index.get((y + dy) * w + x + dx);
      if (j === undefined) continue;
      const a = find(k);
      const b = find(j);
      if (a !== b) parent[a] = b;
    }
  }
  const chains = new Map<number, Point[]>();
  for (let k = 0; k < n; k++) {
    const r = find(k);
    let c = chains.get(r);
    if (!c) {
      c = [];
      chains.set(r, c);
    }
    c.push([flat[2 * k], flat[2 * k + 1]]);
  }
  return [...chains.values()];
}

function quadOk(q: Point[], minSize: number): boolean {
  if (polyArea(q) < minSize * minSize * 0.5) return false;
  let minLen = Infinity;
  let maxLen = 0;
  for (let k = 0; k < 4; k++) {
    const a = q[k];
    const b = q[(k + 1) % 4];
    const c = q[(k + 2) % 4];
    if (cross(a, b, c) <= 0) return false; // must be convex and clockwise
    const l = Math.hypot(b[0] - a[0], b[1] - a[1]);
    minLen = Math.min(minLen, l);
    maxLen = Math.max(maxLen, l);
  }
  return minLen >= minSize * 0.5 && maxLen <= minLen * 5;
}

/**
 * Fallback when something dark touches the code (a thumb, a sleeve): find the
 * longest straight runs in the outline and build quadrilaterals from them,
 * ignoring the curved bump.
 */
function quadsFromLines(pts: Point[], minSize: number, seed: number): Point[][] {
  let s = seed >>> 0 || 1;
  const rand = (n: number) => {
    s ^= s << 13;
    s >>>= 0;
    s ^= s >>> 17;
    s ^= s << 5;
    s >>>= 0;
    return s % n;
  };
  const tol = 1.3;
  let remaining = pts;
  const lines: { line: Line; pts: Point[] }[] = [];
  for (let k = 0; k < 10 && remaining.length > minSize; k++) {
    let best: { nx: number; ny: number; d: number; n: number } | null = null;
    const step = Math.max(1, Math.floor(remaining.length / 300));
    for (let it = 0; it < 120; it++) {
      const a = remaining[rand(remaining.length)];
      const b = remaining[rand(remaining.length)];
      const dx = b[0] - a[0];
      const dy = b[1] - a[1];
      const len = Math.hypot(dx, dy);
      if (len < minSize * 0.4) continue;
      const nx = -dy / len;
      const ny = dx / len;
      const d = a[0] * nx + a[1] * ny;
      let n = 0;
      for (let i = 0; i < remaining.length; i += step) {
        const p = remaining[i];
        if (Math.abs(p[0] * nx + p[1] * ny - d) < tol) n++;
      }
      if (!best || n > best.n) best = { nx, ny, d, n };
    }
    // A code side is at least ~minSize long; the first line must be clearly longer
    // (most clutter outlines have no long straight run and stop here).
    const need = k === 0 ? minSize * 1.2 : minSize * 0.7;
    if (!best || best.n * step < need) break;
    const inl: Point[] = [];
    const rest: Point[] = [];
    for (const p of remaining) {
      if (Math.abs(p[0] * best.nx + p[1] * best.ny - best.d) < tol * 2) inl.push(p);
      else rest.push(p);
    }
    remaining = rest;
    // refit by least squares
    let mx = 0;
    let my = 0;
    for (const p of inl) {
      mx += p[0];
      my += p[1];
    }
    mx /= inl.length;
    my /= inl.length;
    let sxx = 0;
    let sxy = 0;
    let syy = 0;
    for (const p of inl) {
      const ex = p[0] - mx;
      const ey = p[1] - my;
      sxx += ex * ex;
      sxy += ex * ey;
      syy += ey * ey;
    }
    const th = 0.5 * Math.atan2(2 * sxy, sxx - syy);
    const nx = -Math.sin(th);
    const ny = Math.cos(th);
    lines.push({ line: { nx, ny, d: mx * nx + my * ny }, pts: inl });
  }
  if (lines.length < 4) return [];
  const out: { q: Point[]; score: number }[] = [];
  const n = lines.length;
  for (let a = 0; a < n; a++)
    for (let b = a + 1; b < n; b++)
      for (let c = b + 1; c < n; c++)
        for (let d = c + 1; d < n; d++) {
          const set = [lines[a], lines[b], lines[c], lines[d]];
          let cx = 0;
          let cy = 0;
          let cnt = 0;
          for (const l of set)
            for (const p of l.pts) {
              cx += p[0];
              cy += p[1];
              cnt++;
            }
          cx /= cnt;
          cy /= cnt;
          const ang = set.map((l) => {
            let px = 0;
            let py = 0;
            for (const p of l.pts) {
              px += p[0];
              py += p[1];
            }
            return Math.atan2(py / l.pts.length - cy, px / l.pts.length - cx);
          });
          const order = [0, 1, 2, 3].sort((i, j) => ang[i] - ang[j]);
          const q: Point[] = [];
          let ok = true;
          for (let k = 0; k < 4 && ok; k++) {
            const p = lineIntersect(set[order[k]].line, set[order[(k + 1) % 4]].line);
            if (!p) ok = false;
            else q.push(p);
          }
          if (!ok) continue;
          if (polyArea(q) < 0) q.reverse();
          // rotate so it starts anywhere; quadOk checks convexity
          out.push({ q, score: cnt });
        }
  return out
    .filter((o) => quadOk(o.q, minSize))
    .sort((x, y) => y.score - x.score)
    .slice(0, 60)
    .map((o) => o.q);
}

export function detect(gray: Uint8Array, w: number, h: number, opts: DetectOptions = {}): Detection[] {
  const minSize = opts.minSize ?? 14;
  const minContrast = opts.minContrast ?? 20;
  const fam = opts.family ?? DEFAULT_FAMILY;
  const policy = opts.policy ?? DEFAULT_POLICY;
  const matcher = matcherFor(fam);
  const dbg = opts.debug;
  const count = (k: string) => {
    if (dbg) dbg[k] = (dbg[k] ?? 0) + 1;
  };
  const bin = threshold(gray, w, h, minContrast);
  const black = components(bin, w, h, 1);
  const white = components(bin, w, h, 0);
  // Black regions big enough to be a code (or a code with a hand attached).
  const cand = new Uint8Array(w * h + 1);
  for (const b of black.blobs) {
    const bw = b.maxx - b.minx + 1;
    const bh = b.maxy - b.miny + 1;
    if (Math.max(bw, bh) < minSize || Math.min(bw, bh) < minSize * 0.35 || b.count < minSize * 3) continue;
    cand[b.root] = 1;
  }
  // Outline pixels, grouped by which white region they border. A code's outer
  // edge borders the card's paper; a thumb or sleeve merged with the code only
  // adds a bump to that group, and the hand beyond the card borders something else.
  const groups = new Map<number, number[]>();
  const bl = black.labels;
  const wl = white.labels;
  for (let y = 0; y < h; y++) {
    const row = y * w;
    for (let x = 0; x < w; x++) {
      const i = row + x;
      if (bin[i] !== 1) continue;
      const br = bl[i];
      if (!cand[br]) continue;
      let lastKey = -1;
      for (let k = 0; k < 4; k++) {
        const j = k === 0 ? (x > 0 ? i - 1 : -1) : k === 1 ? (x < w - 1 ? i + 1 : -1) : k === 2 ? (y > 0 ? i - w : -1) : y < h - 1 ? i + w : -1;
        if (j < 0 || bin[j] !== 0) continue;
        const key = br * 16777216 + wl[j];
        if (key === lastKey) continue;
        lastKey = key;
        let g = groups.get(key);
        if (!g) {
          g = [];
          groups.set(key, g);
        }
        g.push(x, y);
      }
    }
  }
  const found = new Map<number, Detection>();
  const fallback: { pts: Point[]; key: number }[] = [];
  const tryQuad = (quad: Point[], pts: Point[]): boolean => {
    const refined = refineQuad(quad, pts);
    const q = quadOk(refined, minSize) ? refined : quad;
    const vals = sampleCode(gray, w, h, q, fam, minContrast, dbg);
    if (!vals) return false;
    const m = matchValues(vals, matcher, opts.allowed);
    if (!m || m.errors > policy.maxErrors || m.margin < policy.minMargin) {
      count('nomatch');
      return false;
    }
    const det: Detection = {
      card: m.card,
      answer: answerFromTurns(q, m.turns),
      errors: m.errors,
      margin: Math.round(m.margin * 100) / 100,
      corners: q.map((p) => [Math.round(p[0] * 10) / 10, Math.round(p[1] * 10) / 10] as Point),
    };
    const prev = found.get(m.card);
    if (!prev || det.errors < prev.errors) found.set(m.card, det);
    return true;
  };
  for (const [key, flat] of groups) {
    if (flat.length / 2 < minSize * 2.4) continue;
    // A group can hold several separate outlines (e.g. a card's edge and the
    // code inside it when a hand joins them); handle each on its own.
    for (const pts of splitChains(flat, w)) {
      const n = pts.length;
      if (n < minSize * 2.4) continue;
      let minx = Infinity;
      let maxx = -Infinity;
      let miny = Infinity;
      let maxy = -Infinity;
      for (const [x, y] of pts) {
        if (x < minx) minx = x;
        if (x > maxx) maxx = x;
        if (y < miny) miny = y;
        if (y > maxy) maxy = y;
      }
      if (maxx - minx < minSize * 0.35 || maxy - miny < minSize * 0.35) continue;
      const hull = convexHull(pts);
      const rough = hullToQuad(hull);
      // Blur rounds the corners of small codes, so allow some slack; decoding
      // against the code family is the real test.
      if (rough && quadOk(rough, minSize) && polyArea(rough) >= polyArea(hull) * 0.8) {
        if (tryQuad(rough, pts)) continue;
      } else {
        count('notQuad');
      }
      // Something dark may be touching the code: look for its straight
      // sides later, if there's time.
      if (n > 4000 || n < minSize * 3.2) continue;
      fallback.push({ pts, key });
    }
  }
  // Straight-side fallback, largest outlines first, within a fixed budget per
  // frame. A code with a hand attached has a big outline; the tracker sees
  // each card many times, so a card skipped this frame gets another chance.
  fallback.sort((a, b) => b.pts.length - a.pts.length);
  for (const { pts, key } of fallback.slice(0, FALLBACK_LIMIT)) {
    let tries = 0;
    for (const q of quadsFromLines(pts, minSize, (key + pts.length) % 2147483647)) {
      if (++tries > 60) break;
      if (tryQuad(q, pts)) {
        count('rescued');
        break;
      }
    }
  }
  return [...found.values()].sort((a, b) => a.card - b.card);
}
