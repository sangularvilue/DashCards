import { it } from 'vitest';
import { loadFamilies, runTrial, pctStr, falsePositives } from './common';
const SOFT = { maxErrors: 3, minMargin: 1.5 };

it.skipIf(!process.env.STUDY)('thumb + hand touching the code, new detector', () => {
  const f = loadFamilies()['classic-7'];
  console.log('\nThumb reaching INTO the code, hand attached beyond the card edge. 14cm card, 2cm margin:');
  const marginCm = 2;
  const cellCm = (14 - 2 * marginCm) / 7;
  const margin = marginCm / cellCm;
  for (const tone of [60, 95, 135, 175]) {
    const row = [2.3, 2.8, 3.3].map((depthCm) => {
      const r = runTrial({
        family: f, codePx: 40, frames: 5, scene: { blurSigma: 0.8, margin }, seed: 41, policy: SOFT,
        decorate: (p, rnd) => (p.thumb = { edge: Math.floor(rnd() * 4), at: 0.25 + rnd() * 0.5, depth: depthCm / cellCm, width: 2.2 / cellCm, tone, hand: true }),
      });
      return `${depthCm}cm deep (${(depthCm - marginCm).toFixed(1)}cm onto code): ${pctStr(r.correct, r.shown)}(${r.wrong})`;
    });
    console.log(`  tone ${tone}: ${row.join('  ')}`);
  }
  console.log('False reads, 150 cluttered frames, roster of 24:', falsePositives(f, 150, SOFT, 24));
}, 900_000);
