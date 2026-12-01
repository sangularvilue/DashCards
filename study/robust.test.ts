import { it } from 'vitest';
import { loadFamilies, runTrial, falsePositives, pctStr } from './common';

const RUN = !!process.env.STUDY;

it.skipIf(!RUN)('false reads in cluttered rooms', () => {
  const fams = loadFamilies();
  console.log('\nFalse reads in 150 cluttered frames with no cards (strict = up to 1 wrong cell, default = 2, loose = 3):');
  for (const n of ['classic-7', 'classic-6', 'notched-6']) {
    const f = fams[n];
    const row = [1, 2, 3].map((e) => falsePositives(f, 150, { maxErrors: e, minMargin: 0 }, 64));
    const roster = falsePositives(f, 150, { maxErrors: 2, minMargin: 0 }, 24);
    console.log(`${n.padEnd(10)} all 64 cards: strict ${row[0]}, default ${row[1]}, loose ${row[2]};  roster of 24 at default: ${roster}`);
  }
}, 900_000);

it.skipIf(!RUN)('glare', () => {
  const f = loadFamilies()['classic-7'];
  console.log('\nGlare spot on the code (classic-7, code 40px):');
  for (const r of [1, 1.5, 2]) {
    for (const strength of [0.6, 0.9]) {
      const res = runTrial({
        family: f, codePx: 40, frames: 6, scene: { blurSigma: 0.8 }, seed: 7,
        decorate: (p, rnd) => (p.glare = { u: rnd() * 7, v: rnd() * 7, r, strength }),
      });
      console.log(`  radius ${r} cells, strength ${strength}: read ${pctStr(res.correct, res.shown)}, wrong ${res.wrong}`);
    }
  }
}, 900_000);

it.skipIf(!RUN)('thumb over the edge vs margin width', () => {
  const f = loadFamilies()['classic-7'];
  console.log('\nThumb over the card edge (classic-7, code 40px). Thumb is 2.5 cells wide, reaching in the given depth:');
  for (const margin of [1, 1.5, 2]) {
    const cells = [];
    for (const depthCm of [1.0, 1.5, 2.0]) {
      // Express depth in physical terms: on a 14cm card, how many cells is it?
      const cardCells = 7 + 2 * margin;
      const cellCm = 14 / cardCells;
      const depth = depthCm / cellCm;
      const res = runTrial({
        family: f, codePx: 40, frames: 6, scene: { blurSigma: 0.8, margin }, seed: 11,
        decorate: (p, rnd) => (p.thumb = { edge: Math.floor(rnd() * 4), at: 0.2 + rnd() * 0.6, depth, width: 2.2 / cellCm }),
      });
      cells.push(`${depthCm}cm deep: ${pctStr(res.correct, res.shown)} (${res.wrong} wrong)`);
    }
    console.log(`  margin ${margin} cells: ${cells.join('   ')}`);
  }
}, 900_000);

it.skipIf(!RUN)('strictness policy near the distance limit', () => {
  const f = loadFamilies()['classic-7'];
  console.log('\nPolicy vs read rate at small sizes (classic-7, blur 1.2, class of 24):');
  const policies = [
    { name: 'up to 1 wrong cell', p: { maxErrors: 1, minMargin: 0 } },
    { name: 'up to 2 wrong cells', p: { maxErrors: 2, minMargin: 0 } },
    { name: 'up to 3, clear winner', p: { maxErrors: 3, minMargin: 1.5 } },
    { name: 'up to 4, clear winner', p: { maxErrors: 4, minMargin: 2.0 } },
  ];
  for (const { name, p } of policies) {
    const row = [16, 18, 20, 22].map((s) => {
      const r = runTrial({ family: f, codePx: s, frames: 6, scene: { blurSigma: 1.2 }, policy: p, seed: 21 });
      return `${s}px ${pctStr(r.correct, r.shown)}(${r.wrong})`;
    });
    const fp = falsePositives(f, 100, p, 24, 9);
    console.log(`  ${name.padEnd(24)} ${row.join('  ')}   false reads/100 frames: ${fp}`);
  }
}, 900_000);
