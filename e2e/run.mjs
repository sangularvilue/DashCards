// End-to-end test: runs the built app in Chromium with a fake webcam that
// shows 5 of 6 students holding up cards (answers A B C A D).
// Usage: npm run build && npm run e2e   (needs e2e/cards.y4m, see README)
import { spawn } from 'node:child_process';
import { existsSync, mkdirSync } from 'node:fs';
import { createRequire } from 'node:module';
// The preinstalled Playwright is resolved globally; fall back to a local install.
const { chromium } = createRequire(import.meta.url)('playwright');

const root = new URL('..', import.meta.url).pathname;
const video = `${root}e2e/cards.y4m`;
const shots = process.env.SHOTS ?? `${root}e2e/screenshots`;
mkdirSync(shots, { recursive: true });
if (!existsSync(video)) throw new Error('Missing e2e/cards.y4m. Run: MAKE_VIDEO=e2e/cards.y4m npx vitest run e2e/make-video.test.ts');

const PORT = 4179;
const server = spawn('npx', ['vite', 'preview', '--port', String(PORT), '--strictPort'], { cwd: root, stdio: 'pipe', detached: true });
const stopServer = () => {
  try {
    process.kill(-server.pid, 'SIGTERM');
  } catch {
    /* already gone */
  }
};
await new Promise((res, rej) => {
  server.stdout.on('data', (d) => String(d).includes(String(PORT)) && res());
  server.on('exit', (c) => rej(new Error(`preview exited ${c}`)));
  setTimeout(() => rej(new Error('preview did not start')), 20000);
});
const BASE = `http://localhost:${PORT}/`;

const browser = await chromium.launch({
  args: ['--use-fake-ui-for-media-stream', '--use-fake-device-for-media-stream', `--use-file-for-fake-video-capture=${video}`],
});
const context = await browser.newContext({ viewport: { width: 1280, height: 820 }, deviceScaleFactor: 2, permissions: ['camera'] });
const errors = [];
context.on('page', (p) => {
  p.on('pageerror', (e) => errors.push(`${p.url()}: ${e.message}`));
  p.on('console', (m) => m.type() === 'error' && errors.push(`${p.url()}: ${m.text()}`));
});

let failed = false;
const check = (ok, what) => {
  console.log(`${ok ? 'PASS' : 'FAIL'}  ${what}`);
  if (!ok) failed = true;
};

try {
  const t = await context.newPage();
  await t.goto(`${BASE}#/teacher`);

  // --- Set up a class and questions ---
  await t.getByRole('tab', { name: 'Classes' }).click();
  await t.getByRole('button', { name: '+ New class' }).click();
  await t.getByLabel('Class name').fill('Latin I');
  await t.getByLabel('Class name').press('Tab');
  await t.locator('textarea').fill(['Ada Lovelace', 'Alan Turing', 'Grace Hopper', 'Katherine Johnson', 'Claude Shannon', 'Mary Jackson'].join('\n'));
  await t.getByRole('button', { name: 'Add students' }).click();
  await t.getByText('Mary Jackson').waitFor({ state: 'attached' }).catch(() => undefined);
  check((await t.locator('tbody tr').count()) === 6, 'class has 6 students with cards 1-6');

  await t.getByRole('tab', { name: 'Questions' }).click();
  await t.getByRole('button', { name: '+ New set' }).click();
  await t.getByLabel('Set name').fill('Week 3 review');
  await t.getByLabel('Set name').press('Tab');
  await t.getByRole('button', { name: 'Paste questions' }).click();
  await t.locator('textarea').fill(
    'What does "amo" mean?\n*I love\nI walk\nI see\nI am\ntags: vocabulary\n\nWhich case is the direct object?\nNominative\nGenitive\n*Accusative\nAblative\ntags: grammar',
  );
  await t.getByRole('button', { name: 'Add these questions' }).click();
  await t.locator('.q-item').nth(1).waitFor();
  check((await t.locator('.q-item').count()) === 2, 'question set has 2 questions');

  // --- Camera: this computer's (fake) webcam ---
  await t.getByTitle('Camera').click();
  await t.getByRole('button', { name: /This computer's camera/ }).click();
  await t.getByTitle('Camera').filter({ hasText: /5 cards in view/ }).waitFor({ timeout: 20000 });
  check(true, 'local camera reads 5 cards');
  await t.waitForTimeout(800);
  await t.screenshot({ path: `${shots}/1-camera-check.png` });
  await t.getByRole('button', { name: 'Done' }).click();

  // --- Projector window ---
  const [proj] = await Promise.all([t.waitForEvent('popup'), t.getByRole('button', { name: 'Projector view' }).click()]);
  await proj.setViewportSize({ width: 1280, height: 720 });
  await proj.getByText('Waiting for the teacher').waitFor();

  // --- Run a session ---
  await t.getByRole('tab', { name: 'Run' }).click();
  await t.getByRole('button', { name: 'Start', exact: true }).click();
  await proj.getByText('Get your cards ready').waitFor();
  await t.getByRole('button', { name: 'Show first question' }).click();
  await t.getByText('5 of 6 answered').waitFor({ timeout: 15000 });
  await proj.getByText('5 of 6 answered').waitFor({ timeout: 5000 });
  check(true, 'teacher and projector show 5 of 6 answered');
  const waiting = await t.locator('.tile.waiting .name').allTextContents();
  check(waiting.length === 1 && waiting[0] === 'Mary Jackson', `still waiting: ${waiting.join(', ')}`);
  check(!(await proj.getByText('Mary Jackson').count()), 'projector shows no names');
  await t.screenshot({ path: `${shots}/2-teacher-answering.png` });
  await proj.screenshot({ path: `${shots}/3-projector-answering.png` });

  await t.getByRole('button', { name: 'Lock answers' }).click();
  await proj.locator('.proj-opt .N').first().waitFor();
  const counts = (await proj.locator('.proj-opt .N').allTextContents()).map(Number);
  check(JSON.stringify(counts) === '[2,1,1,1]', `projector counts A-D = ${counts.join(' ')} (expect 2 1 1 1)`);
  const letters = await t.locator('.tile .ans').allTextContents();
  check(letters.join('') === 'ABCAD–', `teacher sees answers by card: ${letters.join(' ')}`);

  await t.getByRole('button', { name: 'Reveal answer' }).click();
  await proj.locator('.proj-opt.right').waitFor();
  await proj.screenshot({ path: `${shots}/4-projector-reveal.png` });
  await t.screenshot({ path: `${shots}/5-teacher-reveal.png` });

  // Manual entry for the student without a card
  await t.locator('.tile', { hasText: 'Mary Jackson' }).click();
  await t.locator('.picker').getByRole('button', { name: 'A', exact: true }).click();
  check((await t.locator('.tile', { hasText: 'Mary Jackson' }).locator('.ans').textContent()) === 'A*', 'teacher can enter an answer by hand');

  await t.getByRole('button', { name: 'Next question' }).click();
  await t.getByText('5 of 6 answered').waitFor({ timeout: 15000 });
  await t.getByRole('button', { name: 'Lock answers' }).click();
  await t.getByRole('button', { name: 'Reveal answer' }).click();
  await t.getByRole('button', { name: 'Finish' }).click();
  await t.getByText('Session saved.').waitFor();
  check(true, 'session finished and saved');

  // --- History ---
  await t.getByRole('tab', { name: 'History' }).click();
  await t.getByRole('heading', { name: 'Students' }).waitFor();
  const adaRow = await t.locator('tr', { hasText: 'Ada Lovelace' }).first().textContent();
  check(/2 of 2/.test(adaRow ?? ''), `history: ${adaRow?.replace(/\s+/g, ' ')}`);
  await t.screenshot({ path: `${shots}/6-history.png`, fullPage: true });

  // --- Phone pairing (second page acts as the phone) ---
  await t.getByTitle('Camera').click();
  await t.getByRole('button', { name: 'Disconnect' }).click();
  await t.getByRole('button', { name: /A phone or iPad/ }).click();
  await t.getByText('No camera on this laptop').click();
  const offer = (await t.locator('.modal code').textContent()).trim();
  check(offer.startsWith('DC1|o|'), `laptop made a pairing code (${offer.length} chars)`);
  await t.screenshot({ path: `${shots}/7-pairing.png` });

  const phone = await context.newPage();
  await phone.setViewportSize({ width: 430, height: 900 });
  await phone.goto(`${BASE}#/camera`);
  await phone.getByRole('button', { name: 'Start camera' }).click();
  await phone.getByText('Point this camera at the pairing code').waitFor();
  await phone.getByText("Can't scan the code?").click();
  await phone.getByPlaceholder("Paste the laptop's pairing code").fill(offer);
  await phone.getByRole('button', { name: 'Connect', exact: true }).click();
  await phone.getByText('Now hold this screen up').waitFor({ timeout: 10000 });
  await phone.getByText('No camera on the laptop?').click();
  const answer = (await phone.locator('code').textContent()).trim();
  await phone.screenshot({ path: `${shots}/8-phone-answer-code.png` });
  await t.getByPlaceholder("Paste or type the code the phone shows").fill(answer);
  await t.locator('.modal').getByRole('button', { name: 'Connect', exact: true }).click();
  await t.getByText('Phone camera connected').waitFor({ timeout: 15000 });
  await phone.getByText('Connected ✓').waitFor({ timeout: 10000 });
  check(true, 'phone paired with laptop over WebRTC');
  await t.getByTitle('Camera').filter({ hasText: /Phone camera · 5 cards in view/ }).waitFor({ timeout: 15000 });
  check(true, 'laptop receives 5 card reads from the phone');
  await phone.screenshot({ path: `${shots}/9-phone-connected.png` });
  await t.getByRole('button', { name: 'Done' }).click();

  await t.getByRole('tab', { name: 'Run' }).click();
  await t.getByRole('button', { name: 'Start', exact: true }).click();
  await t.getByRole('button', { name: 'Show first question' }).click();
  await t.getByText('5 of 6 answered').waitFor({ timeout: 15000 });
  check(true, 'session with the phone camera sees 5 of 6 answers');
} catch (e) {
  failed = true;
  console.log('FAIL ', e.message.split('\n')[0]);
} finally {
  const noisy = errors.filter((e) => !/favicon/.test(e));
  if (noisy.length) console.log('Browser errors:\n  ' + noisy.join('\n  '));
  check(noisy.length === 0, 'no browser errors');
  await browser.close();
  stopServer();
  process.exit(failed ? 1 : 0);
}
