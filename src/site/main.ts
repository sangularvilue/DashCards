// The download page and its demo: a class holds up cards, the phone sweeps
// the room, and the projector goes from question to results to scores.
import './site.css';
import { cardSvg } from '../card-layout';

/** Where the apps are. null = not available yet. */
const DOWNLOADS = {
  /** Always the newest notarized build: scripts/release.sh publishes it as a GitHub release. */
  mac: 'https://github.com/sangularvilue/DashCards/releases/latest/download/DashCards-mac.zip' as string | null,
  /** The App Store page, once the app is out. */
  ios: null as string | null,
  /** The TestFlight public link for the iPhone/iPad beta. */
  testflight: null as string | null,
};

const APPLE = '<svg width="22" height="26" viewBox="0 0 384 512" aria-hidden="true" fill="currentColor"><path d="M318.7 268.7c-.2-36.7 16.4-64.4 50-84.8-18.8-26.9-47.2-41.7-84.7-44.6-35.5-2.8-74.3 20.7-88.5 20.7-15 0-49.4-19.7-76.4-19.7C63.3 141.2 4 184.8 4 273.5q0 39.3 14.4 81.2c12.8 36.7 59 126.7 107.2 125.2 25.2-.6 43-17.9 75.8-17.9 31.8 0 48.3 17.9 76.4 17.9 48.6-.7 90.4-82.5 102.6-119.3-65.2-30.7-61.7-90-61.7-91.9zm-56.6-164.2c27.3-32.4 24.8-61.9 24-72.5-24.1 1.4-52 16.4-67.9 34.9-17.5 19.8-27.8 44.3-25.6 71.9 26.1 2 49.9-11.4 69.5-34.3z"/></svg>';

function downloadButtons(): string {
  const btn = (href: string | null, small: string, big: string) =>
    href
      ? `<a class="dl" href="${href}" download>${APPLE}<span class="lines"><span class="small">${small}</span><span class="big">${big}</span></span></a>`
      : `<span class="dl soon" aria-disabled="true">${APPLE}<span class="lines"><span class="small">Coming soon</span><span class="big">${big}</span></span></span>`;
  const ios = DOWNLOADS.ios
    ? btn(DOWNLOADS.ios, 'Download on the', 'App Store (iPhone and iPad)')
    : DOWNLOADS.testflight
      ? `<a class="dl" href="${DOWNLOADS.testflight}">${APPLE}<span class="lines"><span class="small">iPhone and iPad beta</span><span class="big">Request TestFlight access</span></span></a>`
      : btn(null, '', 'iPhone and iPad (TestFlight)');
  return btn(DOWNLOADS.mac, 'Download for', 'Mac') + ios;
}

document.querySelectorAll<HTMLButtonElement>('[data-copy]').forEach((el) => el.addEventListener('click', async (e) => {
  const b = e.currentTarget as HTMLButtonElement;
  const text = b.parentElement?.querySelector('code')?.textContent ?? '';
  try {
    await navigator.clipboard.writeText(text);
    b.textContent = 'Copied';
  } catch {
    b.textContent = 'Select and copy';
  }
  setTimeout(() => (b.textContent = 'Copy'), 2000);
}));
document.querySelectorAll<HTMLElement>('[data-downloads]').forEach((el) => (el.innerHTML = downloadButtons()));

// MARK: The demo

const $ = <T extends HTMLElement>(sel: string) => document.querySelector<T>(sel)!;
const seatsEl = $('[data-seats]');
const screen = $('[data-screen]');
const caption = $('[data-caption]');
const stepsEl = $('[data-steps]');
const playBtn = $<HTMLButtonElement>('[data-play]');
const nextBtn = $<HTMLButtonElement>('[data-next]');
const sweep = $('.sweep');
const cameraLabel = $('[data-camera]');
const qnum = $('[data-qnum]');
const tag = $('[data-tag]');

const LETTERS = ['A', 'B', 'C', 'D'];
const QUESTION = 'Which case is the direct object?';
const OPTIONS = ['Nominative', 'Genitive', 'Accusative', 'Ablative'];
const KEY = 2;
const NAMES = ['Ada', 'Alan', 'Grace', 'Katherine', 'Will', 'Mary', 'Dorothy', 'Rosalind', 'Tim', 'Hedy', 'Lise', 'Chien-Shiung',
  'Barbara', 'Emmy', 'Claude', 'Annie', 'John', 'Marie', 'Srinivasa', 'Margaret', 'Edsger', 'Frances', 'Donald', 'Radia'];
// Most of the class knows it; a few pick Nominative.
const ANSWERS = [2, 2, 0, 2, 2, 1, 2, 2, 0, 2, 2, 2, 3, 2, 2, 0, 2, 2, 2, 1, 2, 0, 2, 2];
// Points from earlier questions, for the scoreboard.
const BEFORE = [1720, 1810, 950, 1870, 880, 1500, 1640, 1200, 900, 1400, 1350, 1600, 700, 1550, 1450, 820, 1300, 1580, 1490, 1100, 1250, 760, 1330, 1420];

const seats = NAMES.map((name, i) => {
  const seat = document.createElement('div');
  seat.className = 'seat';
  const card = document.createElement('div');
  card.className = 'card down';
  card.innerHTML = cardSvg(i + 1, { label: name });
  // A on top = upright; B on top = turned a quarter left, and so on.
  card.style.transform = `rotate(${-90 * ANSWERS[i]}deg)`;
  card.setAttribute('role', 'img');
  card.setAttribute('aria-label', `${name}, card ${i + 1}`);
  const label = document.createElement('span');
  label.className = 'name';
  label.textContent = name;
  seat.append(card, label);
  seatsEl.append(seat);
  return card;
});

type Step = { name: string; caption: string; enter: () => void | Promise<void> };
let step = -1;
let playing = false;
let timers: number[] = [];
const later = (ms: number, f: () => void) => timers.push(window.setTimeout(f, ms));
const clearTimers = () => { timers.forEach(clearTimeout); timers = []; };
let answered = 0;

function optionsHtml(opts: { counts?: number[]; reveal?: boolean }) {
  const total = Math.max(1, (opts.counts ?? []).reduce((a, b) => a + b, 0));
  return `<div class="options">${OPTIONS.map((o, i) => {
    const right = opts.reveal && i === KEY;
    const dim = opts.reveal && i !== KEY;
    const c = opts.counts?.[i];
    return `<div class="option${dim ? ' dim' : ''}">
      <div class="option-row"><span class="letter${right ? ' right' : ''}">${LETTERS[i]}</span>${o}${c === undefined ? '' : `<span class="count">${c}</span>`}</div>
      ${c === undefined ? '' : `<div class="bar${right ? ' right' : ''}"><i style="width:${(100 * c) / total}%"></i></div>`}
    </div>`;
  }).join('')}</div>`;
}

function showQuestion(footer: string) {
  screen.innerHTML = `<div class="screen-title">${QUESTION}</div>${optionsHtml({})}${footer}`;
}

function answeredFooter() {
  return `<div class="footer-line"><div class="bar"><i data-answered-bar style="width:${(100 * answered) / NAMES.length}%"></i></div><span data-answered>${answered} of ${NAMES.length} answered</span></div>`;
}

/** The scene after the question closes: cards up, sweep off, game tag on. */
function locked(rings: 'seen' | 'marked') {
  qnum.textContent = 'Question 2 of 3';
  tag.hidden = false;
  sweep.classList.remove('on');
  cameraLabel.textContent = 'iPhone camera · answers locked';
  seats.forEach((c, i) => (c.className = rings === 'seen' ? 'card seen' : `card ${ANSWERS[i] === KEY ? 'right' : 'wrong'}`));
  answered = NAMES.length;
}

function counts() {
  const c = [0, 0, 0, 0];
  ANSWERS.forEach((a) => c[a]++);
  return c;
}

const STEPS: Step[] = [
  {
    name: 'Ready',
    caption: 'The projector tells the class to get their cards ready.',
    enter() {
      qnum.textContent = 'Week 3 review';
      tag.hidden = true;
      sweep.classList.remove('on');
      cameraLabel.textContent = 'iPhone camera · connected to the Mac';
      seats.forEach((c) => (c.className = 'card down'));
      answered = 0;
      screen.innerHTML = `<div class="screen-title">Get your cards ready</div><p class="screen-sub">Turn your card so your answer's letter is on top, then hold it up facing the front.</p>`;
    },
  },
  {
    name: 'Question',
    caption: 'Students turn their card so their answer is on top and hold it up. The phone sweeps the room and each card counts once it reads clearly.',
    enter() {
      qnum.textContent = 'Question 2 of 3';
      tag.hidden = false;
      answered = 0;
      showQuestion(answeredFooter());
      sweep.classList.add('on');
      cameraLabel.textContent = 'iPhone camera · sweeping the room';
      // Cards go up in a ripple, then the sweep counts them.
      const order = NAMES.map((_, i) => i).sort((a, b) => ((a * 7) % 24) - ((b * 7) % 24));
      order.forEach((i, k) => later(150 + k * 70, () => (seats[i].className = 'card')));
      order.forEach((i, k) => later(900 + k * 150, () => {
        seats[i].className = 'card seen';
        answered++;
        const bar = screen.querySelector<HTMLElement>('[data-answered-bar]');
        const txt = screen.querySelector<HTMLElement>('[data-answered]');
        if (bar) bar.style.width = `${(100 * answered) / NAMES.length}%`;
        if (txt) txt.textContent = `${answered} of ${NAMES.length} answered`;
      }));
    },
  },
  {
    name: 'Lock',
    caption: 'Lock the answers and the counts appear. Until then nobody, not even the teacher, sees who chose what.',
    enter() {
      locked('seen');
      screen.innerHTML = `<div class="screen-title">${QUESTION}</div>${optionsHtml({ counts: [0, 0, 0, 0] })}<div class="footer-line">24 answered</div>`;
      later(60, () => {
        screen.innerHTML = `<div class="screen-title">${QUESTION}</div>${optionsHtml({ counts: counts() })}<div class="footer-line">24 answered</div>`;
      });
    },
  },
  {
    name: 'Reveal',
    caption: 'Reveal the answer. The teacher sees exactly who to follow up with; the class sees only the totals.',
    enter() {
      locked('marked');
      const right = counts()[KEY];
      screen.innerHTML = `<div class="screen-title">${QUESTION}</div>${optionsHtml({ counts: counts(), reveal: true })}
        <div class="footer-line"><span class="letter right">${LETTERS[KEY]}</span><span>${right} people got it right</span></div>`;
    },
  },
  {
    name: 'Scores',
    caption: 'In game mode, a scoreboard follows each question: points for this round, places moved, and first names only.',
    enter() {
      locked('marked');
      const now = BEFORE.map((p, i) => p + (ANSWERS[i] === KEY ? 700 + ((i * 37) % 300) : 0));
      const rank = (sc: number[]) => sc.map((s, i) => [s, i]).sort((a, b) => b[0] - a[0]).map((x) => x[1]);
      const was = rank(BEFORE), top = rank(now).slice(0, 5);
      const lead = now[top[0]];
      screen.innerHTML = `<div class="screen-title">Leaderboard</div><div class="board">${top.map((i, k) => {
        const moved = was.indexOf(i) - k;
        const move = moved > 0 ? `<span style="color:var(--right);font-weight:700;font-size:13px;margin-left:8px">▲ ${moved}</span>`
          : moved < 0 ? `<span style="color:var(--wrong);font-weight:700;font-size:13px;margin-left:8px">▼ ${-moved}</span>` : '';
        return `<div class="board-row"><span class="letter" style="${k === 0 ? 'background:var(--accent)' : ''}">${k + 1}</span>
          <span class="who"><span><b>${NAMES[i]}</b>${move}<span class="gain">+${now[i] - BEFORE[i]}</span></span>
          <span class="bar${k === 0 ? ' lead' : ''}"><i style="width:${(100 * now[i]) / lead}%"></i></span></span>
          <span class="pts">${now[i].toLocaleString()}</span></div>`;
      }).join('')}</div>`;
    },
  },
];

STEPS.forEach((s) => {
  const li = document.createElement('li');
  li.textContent = s.name;
  stepsEl.append(li);
});

function go(i: number) {
  clearTimers();
  step = i;
  STEPS[i].enter();
  caption.textContent = STEPS[i].caption;
  [...stepsEl.children].forEach((li, k) => (li.className = k === i ? 'now' : k < i ? 'done' : ''));
  nextBtn.textContent = i === STEPS.length - 1 ? 'Start over' : 'Next step';
}

const DWELL = [2200, 5800, 3200, 3400, 4500];
function autoplay() {
  if (!playing) return;
  go((step + 1) % STEPS.length);
  later(DWELL[step], autoplay);
}

playBtn.addEventListener('click', () => {
  playing = !playing;
  playBtn.textContent = playing ? 'Pause' : 'Play';
  if (playing) autoplay();
  else clearTimers();
});
nextBtn.addEventListener('click', () => {
  playing = false;
  playBtn.textContent = 'Play';
  go((step + 1) % STEPS.length);
});

// ?step=2 opens the demo on that step (for links and screenshots).
go(Math.min(STEPS.length - 1, Math.max(0, Number(new URLSearchParams(location.search).get('step')) || 0)));
