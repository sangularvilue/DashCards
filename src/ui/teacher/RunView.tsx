import { useEffect, useState } from 'preact/hooks';
import { useData } from '../../store';
import { hub } from '../../camera-hub';
import { SessionRunner } from '../../session';
import { LETTERS } from '../../model';
import { useTicker, pct } from '../common';
import type { Tab } from './TeacherApp';
import { openProjector } from './TeacherApp';

const PREFS = 'dashcards.runPrefs';
interface Prefs {
  classId?: string;
  setId?: string;
  timerSec: number;
  game: boolean;
  speedBonus: boolean;
}
function loadPrefs(): Prefs {
  try {
    return { timerSec: 0, game: false, speedBonus: false, ...JSON.parse(localStorage.getItem(PREFS) ?? '{}') };
  } catch {
    return { timerSec: 0, game: false, speedBonus: false };
  }
}
function savePrefs(p: Prefs) {
  try {
    localStorage.setItem(PREFS, JSON.stringify(p));
  } catch {
    /* private mode */
  }
}

export function RunView(props: { runner: SessionRunner | null; setRunner: (r: SessionRunner | null) => void; openCamera: () => void; goTo: (t: Tab) => void }) {
  const r = props.runner;
  if (r && r.phase !== 'done') return <LiveSession runner={r} openCamera={props.openCamera} />;
  return <Setup {...props} />;
}

function Setup(props: { runner: SessionRunner | null; setRunner: (r: SessionRunner | null) => void; openCamera: () => void; goTo: (t: Tab) => void }) {
  const data = useData();
  const [p, setP] = useState<Prefs>(loadPrefs);
  const update = (patch: Partial<Prefs>) => {
    const next = { ...p, ...patch };
    setP(next);
    savePrefs(next);
  };
  const cls = data.classes.find((c) => c.id === p.classId) ?? data.classes[0];
  const set = data.sets.find((s) => s.id === p.setId) ?? data.sets[0];
  const done = props.runner?.phase === 'done' ? props.runner : null;
  const speedOk = p.game && p.timerSec > 0;

  if (!data.classes.length || !data.sets.length) {
    return (
      <div class="card stack" style={{ maxWidth: '640px' }}>
        <h1>Welcome</h1>
        <p>To run a session you need a class and a set of questions.</p>
        <ol>
          <li>
            <button class="btn link" onClick={() => props.goTo('classes')}>Add a class</button> and paste in your students' names. Each student gets a card number.
          </li>
          <li>
            <button class="btn link" onClick={() => props.goTo('cards')}>Print the cards</button>.
          </li>
          <li>
            <button class="btn link" onClick={() => props.goTo('sets')}>Write some questions</button>.
          </li>
          <li>Connect a camera, open the projector view, and start.</li>
        </ol>
      </div>
    );
  }

  return (
    <div class="stack" style={{ maxWidth: '720px' }}>
      {done && <SessionSummary runner={done} onHistory={() => props.goTo('history')} />}
      <div class="card stack">
        <h1>{done ? 'Start another session' : 'Start a session'}</h1>
        <div class="row" style={{ alignItems: 'flex-end' }}>
          <label class="field grow">
            Class
            <select value={cls?.id} onChange={(e) => update({ classId: (e.target as HTMLSelectElement).value })}>
              {data.classes.map((c) => (
                <option value={c.id}>
                  {c.name} ({c.students.length} students)
                </option>
              ))}
            </select>
          </label>
          <label class="field grow">
            Questions
            <select value={set?.id} onChange={(e) => update({ setId: (e.target as HTMLSelectElement).value })}>
              {data.sets.map((s) => (
                <option value={s.id}>
                  {s.name} ({s.questions.length})
                </option>
              ))}
            </select>
          </label>
        </div>
        <div class="row" style={{ alignItems: 'flex-end', gap: '1.5rem' }}>
          <label class="field">
            Countdown
            <select value={String(p.timerSec)} onChange={(e) => update({ timerSec: Number((e.target as HTMLSelectElement).value) })}>
              <option value="0">Off (I'll lock answers)</option>
              {[10, 15, 20, 30, 45, 60, 90].map((s) => (
                <option value={String(s)}>{s} seconds</option>
              ))}
            </select>
          </label>
          <label class="check">
            <input type="checkbox" checked={p.game} onChange={(e) => update({ game: (e.target as HTMLInputElement).checked })} /> Game mode (scores on the projector)
          </label>
          <label class="check" title={speedOk ? '' : 'Needs game mode and a countdown'}>
            <input type="checkbox" disabled={!speedOk} checked={speedOk && p.speedBonus} onChange={(e) => update({ speedBonus: (e.target as HTMLInputElement).checked })} /> Bonus for answering fast
          </label>
        </div>
        {hub.status !== 'live' && (
          <div class="notice row spread">
            <span>No camera is connected. You can still start and enter answers by hand.</span>
            <button class="btn small" onClick={props.openCamera}>
              Connect camera
            </button>
          </div>
        )}
        <div class="row">
          <button
            class="btn primary big"
            disabled={!cls || !set || !set.questions.length || !cls.students.length}
            onClick={() => {
              if (!cls || !set) return;
              props.runner?.dispose();
              props.setRunner(new SessionRunner({ cls, set, timerSec: p.timerSec, game: p.game, speedBonus: speedOk && p.speedBonus }));
            }}
          >
            Start
          </button>
          <button class="btn" onClick={openProjector}>
            Open projector view
          </button>
        </div>
        {set && !set.questions.length && <p class="small muted">This question set is empty.</p>}
        {cls && !cls.students.length && <p class="small muted">This class has no students yet.</p>}
      </div>
    </div>
  );
}

function SessionSummary(props: { runner: SessionRunner; onHistory: () => void }) {
  const s = props.runner.session;
  const n = props.runner.students.length;
  const answered = s.asked.reduce((a, q) => a + q.responses.length, 0);
  const keyed = s.asked.filter((q) => q.question.correct !== null);
  const right = keyed.reduce((a, q) => a + q.responses.filter((r) => r.answer === q.question.correct).length, 0);
  const keyedN = keyed.reduce((a, q) => a + q.responses.length, 0);
  return (
    <div class="notice good stack">
      <strong>Session saved.</strong>
      <span>
        {s.asked.length} question{s.asked.length === 1 ? '' : 's'} · {pct(answered, s.asked.length * n)} of possible answers given
        {keyedN ? ` · ${pct(right, keyedN)} correct` : ''}.
      </span>
      <div>
        <button class="btn small" onClick={props.onHistory}>
          See history
        </button>
      </div>
    </div>
  );
}

function LiveSession(props: { runner: SessionRunner; openCamera: () => void }) {
  const r = props.runner;
  const [picker, setPicker] = useState<string | null>(null);
  useTicker(250);

  useEffect(() => {
    const f = (e: KeyboardEvent) => {
      const t = e.target as HTMLElement;
      if (['INPUT', 'TEXTAREA', 'SELECT'].includes(t.tagName)) return;
      if (e.key === 'ArrowRight' || (e.key === ' ' && t.tagName !== 'BUTTON')) {
        e.preventDefault();
        r.advance();
      }
    };
    window.addEventListener('keydown', f);
    return () => window.removeEventListener('keydown', f);
  }, [r]);

  const q = r.question!;
  const answers = r.answers();
  const counts = r.counts();
  const total = counts.reduce((a, b) => a + b, 0);
  const showResults = r.phase === 'results' || r.phase === 'reveal' || r.phase === 'scoreboard';
  const revealed = r.phase === 'reveal' || r.phase === 'scoreboard';
  const remaining = r.endsAt ? Math.max(0, Math.ceil((r.endsAt - Date.now()) / 1000)) : null;
  const phaseLabel = { ready: 'Ready', open: 'Answering', results: 'Results', reveal: 'Answer shown', scoreboard: 'Scores', done: 'Done' }[r.phase];

  return (
    <div class="run-grid">
      <div class="card stack">
        <div class="row spread">
          <span class="muted">
            {r.cfg.cls.name} · {r.cfg.set.name} · Question {r.index + 1} of {r.total}
          </span>
          <span class="pill" style={{ cursor: 'default' }}>
            {phaseLabel}
            {remaining !== null && r.phase === 'open' ? ` · ${remaining}s` : ''}
          </span>
        </div>
        {r.phase === 'ready' ? (
          <p class="muted">The projector shows "Get your cards ready". Start when the class is ready.</p>
        ) : (
          <>
            <div class="q-text">{q.text}</div>
            <div>
              {q.options.map((o, i) => {
                const n = counts[i];
                const correct = q.correct === i;
                return (
                  <div class={`opt ${revealed && correct ? 'correct' : ''}`}>
                    {showResults && <div class="bar" style={{ width: `${total ? (100 * n) / total : 0}%` }} />}
                    <span class="letter">{LETTERS[i]}</span>
                    <span>
                      {o} {correct && <span class="small muted">(answer)</span>}
                    </span>
                    <strong>{showResults ? n : ''}</strong>
                  </div>
                );
              })}
            </div>
          </>
        )}
        <div class="row">
          <button class="btn primary big" onClick={() => r.advance()}>
            {r.advanceLabel()}
          </button>
          <button class="btn" onClick={() => r.finish()}>
            End session
          </button>
        </div>
        <p class="small muted" style={{ margin: 0 }}>
          Shortcut: Space or → for the next step. The projector never shows names.
        </p>
      </div>

      <div class="card stack">
        <div class="row spread">
          <strong>
            {answers.size} of {r.students.length} answered
          </strong>
          <button class="btn small" onClick={props.openCamera}>
            {hub.status === 'live' ? `Camera: ${hub.visible} in view` : 'Connect camera'}
          </button>
        </div>
        {hub.status !== 'live' && <div class="notice small">No camera connected: click a student to enter their answer.</div>}
        <div class="roster">
          {r.students
            .slice()
            .sort((a, b) => a.card - b.card)
            .map((s) => {
              const a = answers.get(s.id);
              let cls = 'tile';
              if (!a) cls += r.phase === 'open' ? ' waiting' : '';
              else if (revealed && q.correct !== null) cls += a.answer === q.correct ? ' right' : ' wrong';
              else cls += ' answered';
              return (
                <div class={cls} role="button" tabIndex={0} onClick={() => setPicker(picker === s.id ? null : s.id)}>
                  <span class="name">{s.name}</span>
                  <span class="meta">
                    <span>#{s.card}</span>
                    <span class="ans">
                      {a ? (r.phase === 'open' ? '✓' : LETTERS[a.answer]) : r.phase === 'open' ? '…' : '–'}
                      {a?.manual ? '*' : ''}
                    </span>
                  </span>
                  {picker === s.id && r.phase !== 'ready' && (
                    <div class="picker" onClick={(e) => e.stopPropagation()}>
                      {q.options.map((_, i) => (
                        <button
                          class="btn small"
                          onClick={() => {
                            r.setManual(s.id, i);
                            setPicker(null);
                          }}
                        >
                          {LETTERS[i]}
                        </button>
                      ))}
                      <button
                        class="btn small"
                        onClick={() => {
                          r.setManual(s.id, null);
                          setPicker(null);
                        }}
                      >
                        Clear
                      </button>
                    </div>
                  )}
                </div>
              );
            })}
        </div>
        <p class="small muted" style={{ margin: 0 }}>
          While answering, tiles show only who has answered. Letters appear after you lock. * = entered by hand.
        </p>
      </div>
    </div>
  );
}
