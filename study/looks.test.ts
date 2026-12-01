import { it } from 'vitest';
import { writeFileSync } from 'node:fs';
import { loadFamilies, runTrial, falsePositives, pctStr } from './common';
import { generateFamily, isolatedCells } from '../src/family-gen';
import { cardGrid } from '../src/family';
const SOFT = { maxErrors: 3, minMargin: 1.5 };

it.skipIf(!process.env.STUDY)('pattern choice and drawing style vs reading', () => {
  const base = loadFamilies()['classic-7'];
  const fams = [base];
  for (const iso of [2, 0]) {
    const f = generateFamily({ kind: 'classic', size: 7, count: 64, seed: 2026, attemptsPerTier: 600_000, maxIsolated: iso });
    fams.push(f);
  }
  console.log('\nFamilies (min distance among cards 1-12 / 1-24 / 1-36 / all 64; avg specks per code):');
  for (const f of fams) {
    const specks = f.codes.map((_, i) => isolatedCells(7, cardGrid(f, i + 1), f.data)).reduce((a, b) => a + b, 0) / f.codes.length;
    console.log(`  ${f.name.padEnd(16)} codes=${f.codes.length} dist ${f.prefixDist[11]}/${f.prefixDist[23]}/${f.prefixDist[35]}/${f.prefixDist[63] ?? '-'}  specks ${specks.toFixed(1)}`);
  }
  console.log('\nRead rate at small sizes, blur 1.2 (wrong reads):');
  for (const f of fams) {
    for (const style of ['square', 'rounded', 'dots'] as const) {
      const row = [16, 18, 20, 22].map((s) => {
        const r = runTrial({ family: f, codePx: s, frames: 6, scene: { blurSigma: 1.2, style }, policy: SOFT, seed: 21 });
        return `${s}px ${pctStr(r.correct, r.shown)}(${r.wrong})`;
      });
      console.log(`  ${f.name.padEnd(16)} ${style.padEnd(8)} ${row.join('  ')}`);
    }
  }
  console.log('\nFalse reads /150 frames (roster 24):', fams.map((f) => `${f.name}: ${falsePositives(f, 150, SOFT, 24)}`).join(', '));
  writeFileSync('study/families-looks.json', JSON.stringify(Object.fromEntries(fams.map((f) => [f.name, { ...f, fixed: Array.from(f.fixed) }]))));
}, 1_800_000);
