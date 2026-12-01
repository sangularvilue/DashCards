// Copies each App Store Connect field from docs/app-store.md to the clipboard,
// one at a time: paste it, come back, press Enter for the next.
//
//   node scripts/copy-listing.mjs
import { readFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { createInterface } from 'node:readline/promises';

const md = readFileSync(new URL('../docs/app-store.md', import.meta.url), 'utf8');
const section = (h) => md.split(`## ${h}`)[1].split('\n## ')[0].trim();
const first = (h) => section(h).split('\n\n')[0].trim();
const row = (f) => md.match(new RegExp(`\\| ${f.replace(/[()]/g, '\\$&')} \\| (.*) \\|`))[1];

const fields = [
  ['App Information → Name', row('Name (30)')],
  ['App Information → Subtitle', row('Subtitle (30)')],
  ['App Information → Privacy Policy URL', row('Privacy policy URL')],
  ['Version → Promotional Text', first('Promotional text (170)')],
  ['Version → Description', section('Description (4000)')],
  ['Version → Keywords', first('Keywords (100)')],
  ['Version → Support URL', row('Support URL')],
  ['Version → Marketing URL', row('Marketing URL')],
  ['Version → Copyright', row('Copyright')],
  ['Version → App Review Information → Notes', section('App Review notes')],
];

const rl = createInterface({ input: process.stdin, output: process.stdout });
console.log('Also: Category Education, Age Rating 4+ (None to everything), App Privacy: Data Not Collected.');
console.log(`Screenshots are in ${new URL('../docs/app-store-screenshots/', import.meta.url).pathname}\n`);
for (const [i, [where, text]] of fields.entries()) {
  execFileSync('pbcopy', { input: text });
  await rl.question(`(${i + 1}/${fields.length}) Copied: ${where}  [${[...text].length} chars]. Paste it, then press Enter… `);
}
rl.close();
console.log('Done.');
