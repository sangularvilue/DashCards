import { it } from 'vitest';
import { readFileSync } from 'node:fs';
import { loadFamilies, runTrial, pctStr } from './common';
import type { CodeFamily } from '../src/family';
const SOFT = { maxErrors: 3, minMargin: 1.5 };
it.skipIf(!process.env.STUDY)('chosen design vs original', () => {
  const orig = loadFamilies()['classic-7'];
  const v = JSON.parse(readFileSync('study/family-calm.json', 'utf8'));
  const calm: CodeFamily = { ...v, fixed: Uint8Array.from(v.fixed) };
  for (const sigma of [0.7, 1.2]) {
    for (const [name, f, style] of [['original, square', orig, 'square'], ['calmer, rounded ', calm, 'rounded']] as const) {
      const sizes = sigma < 1 ? [12, 13, 14, 16] : [16, 18, 20, 22];
      const row = sizes.map((s) => {
        const r = runTrial({ family: f, codePx: s, frames: 8, scene: { blurSigma: sigma, style }, policy: SOFT, seed: 99 });
        return `${s}px ${pctStr(r.correct, r.shown)}(${r.wrong})`;
      });
      console.log(`FINAL blur ${sigma} ${name}: ${row.join('  ')}`);
    }
  }
}, 1_800_000);
