import { it } from 'vitest';
import { generateFamily } from '../src/family-gen';
it.skipIf(!process.env.STUDY)('how many calm 5x5 codes exist at each distance', () => {
  for (const d of [8, 7, 6, 5]) {
    const f = generateFamily({ kind: 'classic', size: 7, count: 5000, seed: 2026, startDist: d, minDist: d, attemptsPerTier: 3_000_000, maxIsolated: 1 });
    console.log(`CAP distance ${d}: ${f.codes.length} codes`);
  }
}, 1_800_000);
