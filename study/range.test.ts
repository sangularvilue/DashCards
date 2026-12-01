import { it } from 'vitest';
import { loadFamilies, runTrial, pctStr } from './common';

it.skipIf(!process.env.STUDY)('read rate vs code size', () => {
  const fams = loadFamilies();
  const names = ['classic-7', 'notched-6', 'classic-6'];
  const sizes = [12, 14, 16, 18, 20, 22, 25, 30];
  for (const sigma of [0.7, 1.2]) {
    console.log(`\nCamera blur sigma=${sigma}px. Cells read correctly (wrong reads in brackets), class of 24 cards:`);
    console.log('family      ' + sizes.map((s) => `${s}px`.padStart(9)).join(''));
    for (const n of names) {
      const f = fams[n];
      let line = n.padEnd(12);
      for (const s of sizes) {
        const r = runTrial({ family: f, codePx: s, frames: 6, scene: { blurSigma: sigma } });
        line += `${pctStr(r.correct, r.shown)}(${r.wrong})`.padStart(9);
      }
      console.log(line);
    }
  }
}, 900_000);
