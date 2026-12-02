// Checks every module in modules/ and publishes them for the website and the
// apps: public/modules/<id>.json plus public/modules/index.json (the catalog).
// Runs before every site build; a bad module stops the build with a reason.
import { readdirSync, readFileSync, writeFileSync, mkdirSync, rmSync, existsSync, copyFileSync } from 'node:fs';
import { join } from 'node:path';

const root = new URL('..', import.meta.url).pathname;
const out = join(root, 'public/modules');
rmSync(out, { recursive: true, force: true });
const problems = [];
const listings = [];

for (const kind of ['official', 'community']) {
  const dir = join(root, 'modules', kind);
  for (const file of readdirSync(dir).filter((f) => f.endsWith('.json')).sort()) {
    const where = `modules/${kind}/${file}`;
    let m;
    try { m = JSON.parse(readFileSync(join(dir, file), 'utf8')); } catch (e) { problems.push(`${where}: not valid JSON (${e.message})`); continue; }
    const fail = (msg) => problems.push(`${where}: ${msg}`);
    if (m.format !== 'dashcards-module' || m.version !== 1) fail('format must be "dashcards-module", version 1');
    if (m.id !== `${kind}/${file.replace(/\.json$/, '')}`) fail(`id must be "${kind}/${file.replace(/\.json$/, '')}"`);
    for (const k of ['title', 'summary', 'subject', 'author', 'license']) if (typeof m[k] !== 'string' || !m[k].trim()) fail(`needs a "${k}"`);
    if (!Array.isArray(m.quizzes) || !m.quizzes.length) fail('needs at least one quiz');
    let questions = 0;
    for (const [qi, quiz] of (m.quizzes ?? []).entries()) {
      if (!quiz.name?.trim()) fail(`quiz ${qi + 1} needs a name`);
      for (const [i, q] of (quiz.questions ?? []).entries()) {
        const at = `quiz “${quiz.name}”, question ${i + 1}`;
        if (!q.question?.trim()) fail(`${at}: no question text`);
        if (!Array.isArray(q.answers) || q.answers.length < 2 || q.answers.length > 4) fail(`${at}: needs 2 to 4 answers`);
        else if (new Set(q.answers).size !== q.answers.length) fail(`${at}: two answers are the same`);
        if (q.correct != null && !q.answers?.includes(q.correct)) fail(`${at}: the right answer isn't one of its answers`);
        questions++;
      }
      if (!quiz.questions?.length) fail(`quiz “${quiz.name}” has no questions`);
    }
    mkdirSync(join(out, kind), { recursive: true });
    writeFileSync(join(out, kind, file), JSON.stringify(m));
    // A .dashcards file beside the module (same name) carries everything, presentations included;
    // when there is one, the site offers it instead of the JSON.
    const packName = file.replace(/\.json$/, '.dashcards');
    let pack = null;
    if (existsSync(join(dir, packName))) {
      const bytes = readFileSync(join(dir, packName));
      if (bytes[0] !== 0x50 || bytes[1] !== 0x4B) fail(`${packName} isn't a .dashcards file`);
      copyFileSync(join(dir, packName), join(out, kind, packName));
      pack = `${kind}/${packName}`;
    }
    listings.push({ id: m.id, title: m.title, summary: m.summary, subject: m.subject, level: m.level ?? null, author: m.author,
                    license: m.license, quizzes: m.quizzes?.length ?? 0, questions, tests: m.tests?.length ?? 0,
                    presentations: m.presentations ?? 0, path: `${kind}/${file}`, pack });
  }
}

if (problems.length) {
  console.error('Module problems:\n' + problems.map((p) => '  ' + p).join('\n'));
  process.exit(1);
}
mkdirSync(out, { recursive: true });
writeFileSync(join(out, 'index.json'), JSON.stringify({ modules: listings }, null, 1));
console.log(`Published ${listings.length} modules (${listings.filter((l) => l.id.startsWith('official/')).length} official).`);
