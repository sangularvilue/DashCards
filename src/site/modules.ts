// The modules page: the catalog from /modules/index.json, filterable, with a
// preview of each module's questions and a link that opens it in the app.
import './site.css';

interface Listing { id: string; title: string; summary: string; subject: string; level: string | null; author: string; license: string; quizzes: number; questions: number; tests?: number; presentations?: number; path: string; pack?: string | null }
interface Module { quizzes: { name: string; questions: { question: string; answers: string[]; correct: string | null }[] }[] }

const list = document.querySelector<HTMLElement>('[data-list]')!;
const search = document.querySelector<HTMLInputElement>('[data-search]')!;
const tabs = [...document.querySelectorAll<HTMLButtonElement>('[data-kind]')];
let kind = 'all';
let all: Listing[] = [];

const esc = (s: string) => s.replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]!);
const fileURL = (l: Listing) => new URL(`/modules/${l.path}`, location.origin).href;
/** The whole module as one .dashcards file (quizzes, tests and presentations), when there is one. */
const packURL = (l: Listing) => (l.pack ? new URL(`/modules/${l.pack}`, location.origin).href : null);
/** Opens DashCards on this module (the app shows what's inside and asks which course to add it to). */
const appLink = (l: Listing) => {
  const pack = packURL(l);
  return pack ? `dashcards://open?url=${encodeURIComponent(pack)}` : `dashcards://module?url=${encodeURIComponent(fileURL(l))}`;
};
const plural = (n: number, one: string, many: string) => `${n} ${n === 1 ? one : many}`;

function card(l: Listing) {
  const official = l.id.startsWith('official/');
  return `<article class="module" data-id="${esc(l.id)}">
    <div class="module-top">
      <span class="badge${official ? ' official' : ''}">${official ? 'Official' : 'Community'}</span>
      <span class="module-meta">${esc(l.subject)}${l.level ? ' · ' + esc(l.level) : ''}</span>
    </div>
    <h3>${esc(l.title)}</h3>
    <p>${esc(l.summary)}</p>
    <p class="fine">${[
      l.presentations ? plural(l.presentations, 'presentation', 'presentations') : '',
      plural(l.quizzes, 'quiz', 'quizzes'),
      l.tests ? plural(l.tests, 'printable test', 'printable tests') : '',
      `${l.questions} questions`,
    ].filter(Boolean).join(' · ')} · by ${esc(l.author)} · ${esc(l.license)}</p>
    <div class="module-actions">
      <a class="primary" href="${appLink(l)}">Add to DashCards</a>
      <button type="button" class="secondary" data-preview>Preview</button>
      <a class="secondary" href="${packURL(l) ?? fileURL(l)}" download>Download</a>
    </div>
    <div class="preview" hidden></div>
  </article>`;
}

function render() {
  const q = search.value.trim().toLowerCase();
  const shown = all.filter((l) => (kind === 'all' || l.id.startsWith(kind + '/'))
    && (!q || [l.title, l.summary, l.subject, l.level ?? '', l.author].join(' ').toLowerCase().includes(q)));
  if (!shown.length) {
    list.innerHTML = kind === 'community' && !q
      ? '<p class="empty">No community modules yet. Be the first: see “Share a module” below.</p>'
      : '<p class="empty">Nothing matches that search.</p>';
    return;
  }
  list.innerHTML = shown.map(card).join('');
}

list.addEventListener('click', async (e) => {
  const btn = (e.target as HTMLElement).closest<HTMLButtonElement>('[data-preview]');
  if (!btn) return;
  const article = btn.closest<HTMLElement>('.module')!;
  const box = article.querySelector<HTMLElement>('.preview')!;
  if (!box.hidden) { box.hidden = true; btn.textContent = 'Preview'; return; }
  const l = all.find((x) => x.id === article.dataset.id)!;
  box.hidden = false;
  btn.textContent = 'Hide preview';
  box.innerHTML = '<p class="fine">Loading…</p>';
  const m: Module = await (await fetch(fileURL(l))).json();
  box.innerHTML = m.quizzes.map((quiz) => `<h4>${esc(quiz.name)}</h4><ol>${quiz.questions.map((q) => {
    // Two-answer questions use the card's top and bottom edges: A and C.
    const letters = q.answers.length === 2 ? ['A', 'C'] : ['A', 'B', 'C', 'D'];
    return `<li><span class="q">${esc(q.question)}</span><span class="ans">${q.answers.map((a, i) =>
      `<span class="opt${a === q.correct ? ' right' : ''}"><b>${letters[i]}</b>${esc(a)}</span>`).join('')}</span></li>`;
  }).join('')}</ol>`).join('');
});

tabs.forEach((t) => t.addEventListener('click', () => {
  kind = t.dataset.kind!;
  tabs.forEach((x) => x.setAttribute('aria-selected', String(x === t)));
  render();
}));
search.addEventListener('input', render);

fetch('/modules/index.json').then((r) => r.json()).then((d: { modules: Listing[] }) => {
  all = d.modules.sort((a, b) => Number(b.id.startsWith('official/')) - Number(a.id.startsWith('official/')) || a.title.localeCompare(b.title));
  render();
}).catch(() => { list.innerHTML = '<p class="empty">Couldn\'t load the modules. Try again in a moment.</p>'; });
