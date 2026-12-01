// Checks the App Store text in docs/app-store.md against Apple's limits.
import { readFileSync } from 'node:fs';
const md = readFileSync(new URL('../docs/app-store.md', import.meta.url), 'utf8');
const section = (h) => md.split(`## ${h}`)[1].split('\n## ')[0].trim().split('\n\n')[0].trim();
const row = (f) => md.match(new RegExp(`\\| ${f.replace(/[()]/g, '\\$&')} \\| (.*) \\|`))[1];
const checks = [
  ['Name', row('Name (30)'), 30],
  ['Subtitle', row('Subtitle (30)'), 30],
  ['Promotional text', section('Promotional text (170)'), 170],
  ['Description', md.split('## Description (4000)')[1].split('\n## ')[0].trim(), 4000],
  ['Keywords', section('Keywords (100)'), 100],
];
let ok = true;
for (const [name, text, max] of checks) {
  const n = [...text].length;
  console.log(`${n <= max ? 'ok ' : 'TOO LONG'} ${name}: ${n}/${max}`);
  if (n > max) ok = false;
}
process.exit(ok ? 0 : 1);
