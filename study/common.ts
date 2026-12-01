import { readFileSync } from 'node:fs';
import type { CodeFamily } from '../src/family';
import { detect, type MatchPolicy } from '../src/detector/detect';
import { renderScene, rng, type CardPlacement, type SceneOptions } from '../test/render';

export function loadFamilies(): Record<string, CodeFamily> {
  const raw = JSON.parse(readFileSync(new URL('./families.json', import.meta.url), 'utf8'));
  const out: Record<string, CodeFamily> = {};
  for (const [k, v] of Object.entries<any>(raw)) out[k] = { ...v, fixed: Uint8Array.from(v.fixed) };
  return out;
}

export interface Trial {
  family: CodeFamily;
  codePx: number;
  frames: number;
  perFrame?: number;
  scene?: SceneOptions;
  rosterSize?: number;
  policy?: MatchPolicy;
  seed?: number;
  decorate?: (p: CardPlacement, r: () => number) => void;
}

export interface Result {
  shown: number;
  correct: number;
  wrong: number;
  missed: number;
}

export function runTrial(t: Trial): Result {
  const r = rng(t.seed ?? 99);
  const W = 720;
  const H = 480;
  const per = t.perFrame ?? 8;
  const roster = Math.min(t.rosterSize ?? 24, t.family.codes.length);
  const allowed = new Set(Array.from({ length: roster }, (_, i) => i + 1));
  const res: Result = { shown: 0, correct: 0, wrong: 0, missed: 0 };
  for (let f = 0; f < t.frames; f++) {
    const cards: CardPlacement[] = [];
    const used = new Set<number>();
    const cols = 4;
    for (let i = 0; i < per; i++) {
      let card = 1 + Math.floor(r() * roster);
      while (used.has(card)) card = 1 + Math.floor(r() * roster);
      used.add(card);
      const p: CardPlacement = {
        card,
        answer: Math.floor(r() * 4),
        cx: (W / cols) * ((i % cols) + 0.5) + (r() - 0.5) * 20,
        cy: (H / Math.ceil(per / cols)) * (Math.floor(i / cols) + 0.5) + (r() - 0.5) * 20,
        codePx: t.codePx,
        tilt: (r() - 0.5) * 60,
        keystone: r() * 0.15,
      };
      t.decorate?.(p, r);
      cards.push(p);
    }
    const img = renderScene(W, H, cards, {
      seed: Math.floor(r() * 1e9),
      family: t.family,
      noise: 5,
      gradient: 0.3,
      clutter: 6,
      ...t.scene,
    });
    const dets = detect(img, W, H, { family: t.family, allowed, policy: t.policy, minSize: 10 });
    const truth = new Map(cards.map((c) => [c.card, c.answer]));
    res.shown += cards.length;
    for (const d of dets) {
      if (truth.get(d.card) === d.answer) res.correct++;
      else res.wrong++;
    }
    res.missed = res.shown - res.correct;
  }
  return res;
}

export function falsePositives(family: CodeFamily, frames: number, policy?: MatchPolicy, rosterSize = 64, seed = 5): number {
  const r = rng(seed);
  const allowed = new Set(Array.from({ length: Math.min(rosterSize, family.codes.length) }, (_, i) => i + 1));
  let fp = 0;
  for (let f = 0; f < frames; f++) {
    const img = renderScene(640, 480, [], { seed: Math.floor(r() * 1e9), clutter: 45, blurSigma: 0.8, noise: 6, bg: [20, 230] });
    fp += detect(img, 640, 480, { family, allowed, policy, minSize: 10 }).length;
  }
  return fp;
}

export const pctStr = (n: number, d: number) => `${((100 * n) / Math.max(1, d)).toFixed(0)}%`.padStart(4);
