// Draws synthetic camera frames containing cards, for tests and the design study.
import { CARD_CELLS, MARGIN_CELLS, cardInkAt } from '../src/card-layout';
import { homographyFrom, applyH, type Point } from '../src/detector/detect';
import { type CodeFamily, cardGrid } from '../src/family';

export interface CardPlacement {
  card: number;
  /** 0..3: which letter's edge should point up. */
  answer: number;
  cx: number;
  cy: number;
  /** Side of the whole card square in pixels (used when codePx is absent). */
  size?: number;
  /** Side of the printed code (border to border) in pixels. */
  codePx?: number;
  /** Extra tilt in degrees (positive = clockwise). */
  tilt?: number;
  /** Keystone: >0 makes the top edge narrower than the bottom. */
  keystone?: number;
  /** A bright reflection, centred at (u, v) in code cells from the code's top-left. */
  glare?: { u: number; v: number; r: number; strength: number };
  /** A thumb over the card edge (edges of the upright card: 0 top, 1 right, 2 bottom, 3 left). */
  thumb?: { edge: number; at: number; depth: number; width: number; tone?: number; hand?: boolean };
  /** Paper bowing: the middle of the card shifts by this many cells (sideways bend). */
  bend?: number;
}

export function rng(seed: number) {
  let s = seed >>> 0 || 1;
  return () => {
    s ^= s << 13;
    s ^= s >>> 17;
    s ^= s << 5;
    return (s >>> 0) / 4294967296;
  };
}

export interface SceneOptions {
  seed?: number;
  noise?: number;
  /** 3x3 box blur (legacy). */
  blur?: boolean;
  /** Gaussian blur sigma in pixels (camera softness). */
  blurSigma?: number;
  bg?: [number, number];
  paper?: number;
  ink?: number;
  gradient?: number;
  /** Design to draw; defaults to the original card layout. */
  family?: CodeFamily;
  /** Blank margin around the code, in cells (family designs only). */
  margin?: number;
  /** Number of distracting shapes and printed patterns in the background. */
  clutter?: number;
  /** How cells are drawn (family designs only). */
  style?: CellStyle;
}

export type CellStyle = 'square' | 'rounded' | 'dots';

/** Ink at (fx, fy) in [0,1)^2 inside cell (r, c) for a given drawing style. */
export function styledInk(grid: Uint8Array, size: number, r: number, c: number, fx: number, fy: number, style: CellStyle): boolean {
  const at = (rr: number, cc: number) => (rr < 0 || cc < 0 || rr >= size || cc >= size ? 0 : grid[rr * size + cc]);
  const v = at(r, c);
  if (style === 'square') return v === 1;
  const border = r === 0 || c === 0 || r === size - 1 || c === size - 1;
  if (style === 'dots' && !border) {
    return v === 1 && (fx - 0.5) ** 2 + (fy - 0.5) ** 2 < 0.44 * 0.44;
  }
  // Rounded: soften convex corners of ink, fill concave corners, radius R.
  const R = style === 'dots' ? 0.3 : 0.38;
  const qx = fx < 0.5 ? -1 : 1;
  const qy = fy < 0.5 ? -1 : 1;
  const nx = at(r, c + qx);
  const ny = at(r + qy, c);
  const nd = at(r + qy, c + qx);
  const cx = qx > 0 ? 1 - R : R;
  const cy = qy > 0 ? 1 - R : R;
  const beyond = (qx > 0 ? fx > cx : fx < cx) && (qy > 0 ? fy > cy : fy < cy);
  const outside = beyond && (fx - cx) ** 2 + (fy - cy) ** 2 > R * R;
  if (v === 1) return !(nx === 0 && ny === 0 && outside);
  // white cell: fill the corner where ink wraps around it
  return nx === 1 && ny === 1 && nd === 1 && outside;
}

interface Layout {
  cells: number;
  margin: number;
  size: number;
  ink: (u: number, v: number) => boolean;
}

function layoutFor(card: number, o: SceneOptions): Layout {
  if (!o.family) {
    return { cells: CARD_CELLS, margin: MARGIN_CELLS, size: CARD_CELLS - 2 * MARGIN_CELLS, ink: (u, v) => cardInkAt(card, u, v) };
  }
  const f = o.family;
  const m = o.margin ?? 1.5;
  const grid = cardGrid(f, card);
  return {
    cells: f.size + 2 * m,
    margin: m,
    size: f.size,
    ink: (u, v) => {
      const cu = u - m;
      const cv = v - m;
      if (cu < 0 || cv < 0 || cu >= f.size || cv >= f.size) return false;
      const c = Math.floor(cu);
      const r = Math.floor(cv);
      return styledInk(grid, f.size, r, c, cu - c, cv - r, o.style ?? 'square');
    },
  };
}

export function cardCorners(p: CardPlacement, cardPx: number): Point[] {
  const base = [0, -90, 180, 90][p.answer];
  const ang = ((base + (p.tilt ?? 0)) * Math.PI) / 180;
  const h = cardPx / 2;
  const k = p.keystone ?? 0;
  const local: Point[] = [
    [-h * (1 - k), -h],
    [h * (1 - k), -h],
    [h * (1 + k), h],
    [-h * (1 + k), h],
  ];
  const c = Math.cos(ang);
  const s = Math.sin(ang);
  return local.map(([x, y]) => [p.cx + x * c - y * s, p.cy + x * s + y * c] as Point);
}

function drawClutter(img: Float32Array, w: number, h: number, n: number, rand: () => number) {
  for (let k = 0; k < n; k++) {
    const kind = rand();
    const cx = rand() * w;
    const cy = rand() * h;
    const ang = rand() * Math.PI;
    const ca = Math.cos(ang);
    const sa = Math.sin(ang);
    const sz = 12 + rand() * 90;
    const x0 = Math.max(0, Math.floor(cx - sz));
    const x1 = Math.min(w - 1, Math.ceil(cx + sz));
    const y0 = Math.max(0, Math.floor(cy - sz));
    const y1 = Math.min(h - 1, Math.ceil(cy + sz));
    // A random printed grid (like another code, a calendar, a worksheet table), maybe with a border.
    const cellsAcross = 3 + Math.floor(rand() * 7);
    const bits = Array.from({ length: cellsAcross * cellsAcross }, () => (rand() < 0.5 ? 1 : 0));
    const bordered = rand() < 0.6;
    const dark = 20 + rand() * 60;
    const light = 170 + rand() * 70;
    const stripes = 2 + Math.floor(rand() * 8);
    for (let y = y0; y <= y1; y++) {
      for (let x = x0; x <= x1; x++) {
        const dx = x - cx;
        const dy = y - cy;
        const u = (dx * ca + dy * sa) / sz;
        const v = (-dx * sa + dy * ca) / sz;
        if (Math.abs(u) > 0.5 || Math.abs(v) > 0.5) continue;
        let val: number;
        if (kind < 0.45) {
          const gu = Math.min(cellsAcross - 1, Math.floor((u + 0.5) * cellsAcross));
          const gv = Math.min(cellsAcross - 1, Math.floor((v + 0.5) * cellsAcross));
          const edge = gu === 0 || gv === 0 || gu === cellsAcross - 1 || gv === cellsAcross - 1;
          val = (bordered && edge) || bits[gv * cellsAcross + gu] ? dark : light;
        } else if (kind < 0.65) {
          val = Math.floor((u + 0.5) * stripes * 2) % 2 ? dark : light; // blinds, ruled lines
        } else if (kind < 0.85) {
          val = dark; // solid shapes: books, screens, hair
        } else {
          // text-like blocks
          const line = Math.floor((v + 0.5) * 6);
          const word = Math.floor((u + 0.5) * 9 + line * 0.37);
          val = (v + 0.5) * 6 - line < 0.6 && (word + line) % 3 !== 0 ? dark : light;
        }
        img[y * w + x] = val;
      }
    }
  }
}

export function renderScene(w: number, h: number, cards: CardPlacement[], o: SceneOptions = {}): Uint8Array {
  const rand = rng(o.seed ?? 7);
  const [b0, b1] = o.bg ?? [70, 170];
  const paper = o.paper ?? 225;
  const ink = o.ink ?? 30;
  const img = new Float32Array(w * h);
  const blot = 24;
  const gw = Math.ceil(w / blot) + 1;
  const gh = Math.ceil(h / blot) + 1;
  const grid = new Float32Array(gw * gh).map(() => b0 + rand() * (b1 - b0));
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const gx = x / blot;
      const gy = y / blot;
      const x0 = gx | 0;
      const y0 = gy | 0;
      const fx = gx - x0;
      const fy = gy - y0;
      const a = grid[y0 * gw + x0];
      const b = grid[y0 * gw + x0 + 1];
      const c = grid[(y0 + 1) * gw + x0];
      const d = grid[(y0 + 1) * gw + x0 + 1];
      img[y * w + x] = a + (b - a) * fx + (c - a) * fy + (a - b - c + d) * fx * fy;
    }
  }
  if (o.clutter) drawClutter(img, w, h, o.clutter, rand);
  for (const p of cards) {
    const L = layoutFor(p.card, o);
    const cardPx = p.codePx ? (p.codePx * L.cells) / L.size : (p.size ?? 100);
    const corners = cardCorners(p, cardPx);
    const toCard = homographyFrom(corners, [
      [0, 0],
      [L.cells, 0],
      [L.cells, L.cells],
      [0, L.cells],
    ]);
    const xs = corners.map((q) => q[0]);
    const ys = corners.map((q) => q[1]);
    const x0 = Math.max(0, Math.floor(Math.min(...xs)));
    const x1 = Math.min(w - 1, Math.ceil(Math.max(...xs)));
    const y0 = Math.max(0, Math.floor(Math.min(...ys)));
    const y1 = Math.min(h - 1, Math.ceil(Math.max(...ys)));
    const mid = L.cells / 2;
    const m = L.margin;
    for (let y = y0; y <= y1; y++) {
      for (let x = x0; x <= x1; x++) {
        let acc = 0;
        let hits = 0;
        for (const [sx, sy] of [
          [0.25, 0.25],
          [0.75, 0.25],
          [0.25, 0.75],
          [0.75, 0.75],
        ]) {
          const [u, v0] = applyH(toCard, x + sx - 0.5, y + sy - 0.5);
          const v = p.bend ? v0 - p.bend * Math.sin((Math.PI * u) / L.cells) : v0;
          if (u < 0 || v < 0 || u >= L.cells || v >= L.cells) continue;
          hits++;
          let val = L.ink(u, v) ? ink : paper;
          // light-grey letters in the middle of each margin
          const nearLetter =
            (Math.abs(u - mid) < 0.3 && (Math.abs(v - m / 2) < 0.3 || Math.abs(v - (L.cells - m / 2)) < 0.3)) ||
            (Math.abs(v - mid) < 0.3 && (Math.abs(u - m / 2) < 0.3 || Math.abs(u - (L.cells - m / 2)) < 0.3));
          if (nearLetter) val = 175;
          if (p.glare) {
            const gu = p.glare.u + m;
            const gv = p.glare.v + m;
            const d2 = ((u - gu) ** 2 + (v - gv) ** 2) / (p.glare.r * p.glare.r);
            if (d2 < 1) val += (250 - val) * p.glare.strength * (1 - d2);
          }
          if (p.thumb) {
            const t = p.thumb;
            const along = t.at * L.cells;
            const [eu, ev, nu, nv] = [
              [along, 0, 0, 1],
              [L.cells, along, -1, 0],
              [along, L.cells, 0, -1],
              [0, along, 1, 0],
            ][t.edge];
            const du = u - eu;
            const dv = v - ev;
            const inward = du * nu + dv * nv;
            const lateral = Math.abs(du * nv - dv * nu);
            if (inward >= 0 && (inward / t.depth) ** 2 + (lateral / (t.width / 2)) ** 2 < 1) val = t.tone ?? 135;
          }
          acc += val;
        }
        if (hits) {
          const i = y * w + x;
          img[i] = (img[i] * (4 - hits) + acc) / 4;
        }
      }
    }
  }
  for (const p of cards) {
    if (!p.thumb?.hand) continue;
    const L = layoutFor(p.card, o);
    const cardPx = p.codePx ? (p.codePx * L.cells) / L.size : (p.size ?? 100);
    const cellPx = cardPx / L.cells;
    const corners = cardCorners(p, cardPx);
    const t = p.thumb;
    // edge t.edge runs from corner e to corner e+1 (of the upright card)
    const a = corners[t.edge];
    const b = corners[(t.edge + 1) % 4];
    const ex = a[0] + (b[0] - a[0]) * t.at;
    const ey = a[1] + (b[1] - a[1]) * t.at;
    const len = Math.hypot(b[0] - a[0], b[1] - a[1]);
    const ux = (b[0] - a[0]) / len;
    const uy = (b[1] - a[1]) / len;
    // outward normal (away from card centre)
    let nx = -uy;
    let ny = ux;
    if ((ex - p.cx) * nx + (ey - p.cy) * ny < 0) {
      nx = -nx;
      ny = -ny;
    }
    const handW = t.width * cellPx * 1.6;
    const handL = 6 * cellPx;
    const r = Math.ceil(handL + handW);
    for (let y = Math.max(0, Math.floor(ey - r)); y <= Math.min(h - 1, ey + r); y++) {
      for (let x = Math.max(0, Math.floor(ex - r)); x <= Math.min(w - 1, ex + r); x++) {
        const dx = x - ex;
        const dy = y - ey;
        const out = dx * nx + dy * ny;
        const lat = Math.abs(dx * ux + dy * uy);
        if (out > 0 && out < handL && lat < handW / 2) img[y * w + x] = t.tone ?? 135;
      }
    }
  }
  let src: Float32Array = img;
  if (o.blurSigma) src = gaussianBlur(img, w, h, o.blurSigma);
  else if (o.blur) src = boxBlur(img, w, h);
  const out = new Uint8Array(w * h);
  const noise = o.noise ?? 6;
  const grad = o.gradient ?? 0;
  for (let i = 0; i < w * h; i++) {
    const x = i % w;
    const g = 1 - grad * (x / w);
    const v = src[i] * g + (rand() * 2 - 1) * noise;
    out[i] = v < 0 ? 0 : v > 255 ? 255 : v;
  }
  return out;
}

function boxBlur(img: Float32Array, w: number, h: number): Float32Array {
  const out = new Float32Array(w * h);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      let s = 0;
      let n = 0;
      for (let dy = -1; dy <= 1; dy++) {
        const yy = y + dy;
        if (yy < 0 || yy >= h) continue;
        for (let dx = -1; dx <= 1; dx++) {
          const xx = x + dx;
          if (xx < 0 || xx >= w) continue;
          s += img[yy * w + xx];
          n++;
        }
      }
      out[y * w + x] = s / n;
    }
  }
  return out;
}

export function gaussianBlur(img: Float32Array, w: number, h: number, sigma: number): Float32Array {
  const r = Math.max(1, Math.ceil(sigma * 3));
  const k = new Float32Array(2 * r + 1);
  let sum = 0;
  for (let i = -r; i <= r; i++) {
    k[i + r] = Math.exp(-(i * i) / (2 * sigma * sigma));
    sum += k[i + r];
  }
  for (let i = 0; i < k.length; i++) k[i] /= sum;
  const tmp = new Float32Array(w * h);
  const out = new Float32Array(w * h);
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      let s = 0;
      for (let i = -r; i <= r; i++) {
        const xx = Math.min(w - 1, Math.max(0, x + i));
        s += img[y * w + xx] * k[i + r];
      }
      tmp[y * w + x] = s;
    }
  }
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      let s = 0;
      for (let i = -r; i <= r; i++) {
        const yy = Math.min(h - 1, Math.max(0, y + i));
        s += tmp[yy * w + x] * k[i + r];
      }
      out[y * w + x] = s;
    }
  }
  return out;
}
