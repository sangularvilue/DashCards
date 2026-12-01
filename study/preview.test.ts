import { it } from 'vitest';
import { readFileSync, writeFileSync } from 'node:fs';
import { cardArt, type CardStyle } from '../src/card-art';
import type { CodeFamily } from '../src/family';
import { generateFamily } from '../src/family-gen';

it.skipIf(!process.env.STUDY)('write style preview page', () => {
  const raw = JSON.parse(readFileSync('study/families-looks.json', 'utf8'));
  const fam = (k: string): CodeFamily => ({ ...raw[k], fixed: Uint8Array.from(raw[k].fixed) });
  const calm = generateFamily({ kind: 'classic', size: 7, count: 64, seed: 2026, attemptsPerTier: 600_000, maxIsolated: 1 });
  writeFileSync('study/family-calm.json', JSON.stringify({ ...calm, fixed: Array.from(calm.fixed) }));
  const rows: [string, string, CodeFamily, CardStyle][] = [
    ['A', 'Original: random patterns, square cells', fam('classic-7'), 'square'],
    ['B', 'Calmer patterns, square cells', calm, 'square'],
    ['C', 'Calmer patterns, rounded', calm, 'rounded'],
    ['D', 'Calmer patterns, dots (reads ~10% less far)', calm, 'dots'],
  ];
  const html = `<!doctype html><html><head><meta charset="utf-8"><style>
  body{margin:0;padding:28px 32px;background:#eceae4;font-family:system-ui,-apple-system,'Segoe UI',sans-serif;color:#1d1d1b}
  h1{font-size:22px;margin:0 0 4px} p{margin:0 0 18px;color:#5f5e59;font-size:14px}
  .row{display:flex;align-items:center;gap:18px;margin-bottom:18px}
  .tag{width:250px;font-size:15px;line-height:1.35}.tag b{display:block;font-size:20px}
  .card{width:170px;height:170px;filter:drop-shadow(0 1px 2px rgba(0,0,0,.12)) drop-shadow(0 4px 10px rgba(0,0,0,.08))}
  </style></head><body><h1>Card style options</h1><p>Same cards (1-4) in each row. The light letters show which edge is up for each answer.</p>
  ${rows.map(([k, t, f, s]) => `<div class="row"><div class="tag"><b>${k}</b>${t}</div>${[1, 2, 3, 4].map((n) => `<div class="card">${cardArt(f, n, { style: s, size: '170px' })}</div>`).join('')}</div>`).join('')}
  </body></html>`;
  writeFileSync(process.env.OUT!, html);
});
