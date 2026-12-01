import { it } from 'vitest';
import { loadFamilies, runTrial, pctStr } from './common';
const SOFT = { maxErrors: 3, minMargin: 1.5 };

it.skipIf(!process.env.STUDY)('margin needed to keep any thumb off the code', () => {
  const f = loadFamilies()['classic-7'];
  const cardCm = 14;
  console.log('\n14cm card. Worst case: darkest skin tone (60). Thumb 2.2cm wide. Read rate (wrong reads):');
  for (const marginCm of [1.5, 2.0, 2.5, 3.0]) {
    const cellCm = (cardCm - 2 * marginCm) / 7;
    const margin = marginCm / cellCm;
    const row: string[] = [];
    for (const [where, at] of [['edge middle', () => 0.35 + Math.random() * 0.3], ['near corner', () => (Math.random() < 0.5 ? 0.08 : 0.92)]] as const) {
      for (const depthCm of [2.0, 2.5, 3.0]) {
        const r = runTrial({
          family: f, codePx: 40, frames: 5, scene: { blurSigma: 0.8, margin }, seed: 31, policy: SOFT,
          decorate: (p, rnd) => (p.thumb = { edge: Math.floor(rnd() * 4), at: at(), depth: depthCm / cellCm, width: 2.2 / cellCm, tone: 60 }),
        });
        row.push(`${where} ${depthCm}cm: ${pctStr(r.correct, r.shown)}`);
      }
    }
    console.log(`  margin ${marginCm}cm (code ${(cardCm - 2 * marginCm).toFixed(1)}cm): ${row.join(' | ')}`);
  }
}, 900_000);
