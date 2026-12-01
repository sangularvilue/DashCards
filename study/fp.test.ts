import { it } from 'vitest';
import { readFileSync } from 'node:fs';
import { falsePositives } from './common';
import { generateFamily } from '../src/family-gen';
import type { CodeFamily } from '../src/family';
const SOFT = { maxErrors: 3, minMargin: 1.5 };
it.skipIf(!process.env.STUDY)('false reads, larger sample', () => {
  const raw = JSON.parse(readFileSync('study/families-looks.json', 'utf8'));
  const fams: CodeFamily[] = Object.values<any>(raw).map((v) => ({ ...v, fixed: Uint8Array.from(v.fixed) }));
  fams.push(generateFamily({ kind: 'classic', size: 7, count: 64, seed: 2026, attemptsPerTier: 600_000, maxIsolated: 1 }));
  for (const f of fams) {
    const a = falsePositives(f, 400, SOFT, 24, 1001);
    const b = falsePositives(f, 400, { maxErrors: 2, minMargin: 1.5 }, 24, 1001);
    console.log(`FP ${f.name.padEnd(16)} dist ${f.prefixDist[11]}/${f.prefixDist[23]}/${f.prefixDist[35]}/${f.prefixDist[63]}  per 400 frames: up-to-3-cells ${a}, up-to-2-cells ${b}`);
  }
}, 1_800_000);
