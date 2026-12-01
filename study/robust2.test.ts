import { it } from 'vitest';
import { loadFamilies, runTrial, pctStr } from './common';
const RUN = !!process.env.STUDY;
const SOFT = { maxErrors: 3, minMargin: 1.5 };

it.skipIf(!RUN)('thumb skin tones vs margin', () => {
  const f = loadFamilies()['classic-7'];
  console.log('\nThumb over the edge, by skin tone in grayscale (ink 30, paper 225). 14cm card, thumb 2.2cm wide, 2cm deep:');
  for (const margin of [1, 1.5, 2]) {
    const cellCm = 14 / (7 + 2 * margin);
    const row = [60, 95, 135, 175].map((tone) => {
      const r = runTrial({
        family: f, codePx: 40, frames: 6, scene: { blurSigma: 0.8, margin }, seed: 11, policy: SOFT,
        decorate: (p, rnd) => (p.thumb = { edge: Math.floor(rnd() * 4), at: 0.15 + rnd() * 0.7, depth: 2 / cellCm, width: 2.2 / cellCm, tone }),
      });
      return `tone ${tone}: ${pctStr(r.correct, r.shown)}(${r.wrong})`;
    });
    console.log(`  margin ${margin} cells (${(margin * cellCm).toFixed(1)}cm): ${row.join('  ')}`);
  }
}, 900_000);

it.skipIf(!RUN)('bent cards and weak printing', () => {
  const f = loadFamilies()['classic-7'];
  console.log('\nBent card (middle bows by N cells), code 40px:');
  console.log('  ' + [0, 0.15, 0.3, 0.5, 0.8].map((b) => {
    const r = runTrial({ family: f, codePx: 40, frames: 6, scene: { blurSigma: 0.8 }, seed: 13, policy: SOFT, decorate: (p) => (p.bend = b) });
    return `bow ${b}: ${pctStr(r.correct, r.shown)}(${r.wrong})`;
  }).join('  '));
  console.log('\nWeak contrast (faded toner, dim room), code 24px:');
  console.log('  ' + [[30, 225], [70, 200], [100, 190], [120, 175]].map(([ink, paper]) => {
    const r = runTrial({ family: f, codePx: 24, frames: 6, scene: { blurSigma: 0.9, ink, paper }, seed: 17, policy: SOFT });
    return `ink ${ink}/paper ${paper}: ${pctStr(r.correct, r.shown)}(${r.wrong})`;
  }).join('  '));
}, 900_000);
