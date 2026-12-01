import { it } from 'vitest';
import { generateFamily } from '../src/family-gen';
import { writeFileSync } from 'node:fs';

it.skipIf(!process.env.STUDY)('generate candidate families', () => {
  const specs = [
    { kind: 'classic' as const, size: 6 },  // 4x4 data
    { kind: 'classic' as const, size: 7 },  // 5x5 data (current)
    { kind: 'notched' as const, size: 5 },  // 21 data cells
    { kind: 'notched' as const, size: 6 },  // 32 data cells
  ];
  const out: Record<string, unknown> = {};
  for (const s of specs) {
    const t0 = Date.now();
    const f = generateFamily({ ...s, count: 64, seed: 2026, attemptsPerTier: 400_000 });
    const at = (k: number) => f.prefixDist[k - 1] ?? '-';
    console.log(`${f.name.padEnd(10)} data=${String(f.data.length).padStart(2)} codes=${f.codes.length}  min distance for cards 1-12:${at(12)} 1-24:${at(24)} 1-36:${at(36)} 1-48:${at(48)} 1-64:${at(64)}  (${Date.now() - t0}ms)`);
    out[f.name] = { ...f, fixed: Array.from(f.fixed) };
  }
  writeFileSync('study/families.json', JSON.stringify(out));
}, 600_000);
