import { useState } from 'preact/hooks';
import { deleteSet, saveSet, useData } from '../../store';
import { LETTERS, uid, type Question, type QuestionSet } from '../../model';
import { parseQuestions, questionsToText } from '../../questions-text';

export function SetsView() {
  const data = useData();
  const [selId, setSelId] = useState<string | null>(data.sets[0]?.id ?? null);
  const sel = data.sets.find((s) => s.id === selId) ?? null;
  async function create() {
    const s: QuestionSet = { id: uid(), name: `Question set ${data.sets.length + 1}`, questions: [], createdAt: Date.now(), updatedAt: Date.now() };
    await saveSet(s);
    setSelId(s.id);
  }
  return (
    <div class="row" style={{ alignItems: 'flex-start', gap: '1rem' }}>
      <div class="card stack" style={{ width: '240px', flex: '0 0 auto' }}>
        <h2>Question sets</h2>
        {data.sets.map((s) => (
          <button class="btn" style={{ justifyContent: 'flex-start', fontWeight: s.id === selId ? 700 : 400 }} onClick={() => setSelId(s.id)}>
            {s.name} <span class="muted small">({s.questions.length})</span>
          </button>
        ))}
        <button class="btn primary" onClick={create}>
          + New set
        </button>
      </div>
      <div class="grow" style={{ minWidth: '300px' }}>
        {sel ? <SetEditor key={sel.id} set={sel} onDeleted={() => setSelId(null)} /> : <p class="muted">Create a set to add questions.</p>}
      </div>
    </div>
  );
}

function blankQuestion(): Question {
  return { id: uid(), text: '', options: ['', '', '', ''], correct: 0, tags: [] };
}

function SetEditor(props: { set: QuestionSet; onDeleted: () => void }) {
  const s = props.set;
  const [editing, setEditing] = useState<string | null>(null);
  const [paste, setPaste] = useState('');
  const [showPaste, setShowPaste] = useState(false);
  const [problems, setProblems] = useState<string[]>([]);
  const save = (patch: Partial<QuestionSet>) => saveSet({ ...s, ...patch, updatedAt: Date.now() });
  const setQ = (q: Question) => save({ questions: s.questions.map((x) => (x.id === q.id ? q : x)) });
  const move = (i: number, d: number) => {
    const qs = s.questions.slice();
    const j = i + d;
    if (j < 0 || j >= qs.length) return;
    [qs[i], qs[j]] = [qs[j], qs[i]];
    void save({ questions: qs });
  };

  return (
    <div class="card stack">
      <div class="row spread">
        <label class="field grow">
          Set name
          <input value={s.name} onChange={(e) => save({ name: (e.target as HTMLInputElement).value })} />
        </label>
        <div class="row">
          <button
            class="btn"
            onClick={() => {
              const q = blankQuestion();
              void save({ questions: [...s.questions, q] });
              setEditing(q.id);
            }}
          >
            + Add question
          </button>
          <button class="btn" onClick={() => setShowPaste(!showPaste)}>
            Paste questions
          </button>
          <button class="btn" disabled={!s.questions.length} onClick={() => navigator.clipboard?.writeText(questionsToText(s.questions))}>
            Copy as text
          </button>
        </div>
      </div>

      {showPaste && (
        <div class="stack">
          <p class="small muted" style={{ margin: 0 }}>
            One question per block, separated by a blank line: the question, then 2–4 answers. Put * before the right answer (leave it off for
            opinion questions). Optional last line: <code>tags: topic, topic</code>.
          </p>
          <textarea
            style={{ minHeight: '12em', fontFamily: 'ui-monospace, monospace' }}
            value={paste}
            placeholder={'What is 7 × 8?\n54\n*56\n64\ntags: multiplication\n\nWhich is a mammal?\nShark\n*Dolphin\nTrout'}
            onInput={(e) => setPaste((e.target as HTMLTextAreaElement).value)}
          />
          {problems.length > 0 && (
            <div class="notice bad">
              {problems.map((p) => (
                <div>{p}</div>
              ))}
            </div>
          )}
          <div>
            <button
              class="btn primary"
              disabled={!paste.trim()}
              onClick={() => {
                const r = parseQuestions(paste);
                setProblems(r.problems);
                if (r.questions.length) void save({ questions: [...s.questions, ...r.questions] });
                if (!r.problems.length) {
                  setPaste('');
                  setShowPaste(false);
                }
              }}
            >
              Add these questions
            </button>
          </div>
        </div>
      )}

      <div class="q-list">
        {s.questions.map((q, i) =>
          editing === q.id ? (
            <QuestionEditor q={q} onSave={(nq) => { void setQ(nq); setEditing(null); }} onCancel={() => setEditing(null)} />
          ) : (
            <div class="q-item">
              <span class="muted">{i + 1}.</span>
              <div>
                <div style={{ fontWeight: 600 }}>{q.text || <em class="muted">(no text)</em>}</div>
                <div class="small">
                  {q.options.map((o, k) => (
                    <span style={{ marginRight: '0.9rem', fontWeight: k === q.correct ? 700 : 400 }}>
                      {LETTERS[k]}. {o}
                      {k === q.correct ? ' ✓' : ''}
                    </span>
                  ))}
                </div>
                <div>
                  {q.correct === null && <span class="tag">opinion</span>}
                  {q.tags.map((t) => (
                    <span class="tag">{t}</span>
                  ))}
                </div>
              </div>
              <div class="row" style={{ gap: '0.25rem' }}>
                <button class="btn small" aria-label="Move up" onClick={() => move(i, -1)}>↑</button>
                <button class="btn small" aria-label="Move down" onClick={() => move(i, 1)}>↓</button>
                <button class="btn small" onClick={() => setEditing(q.id)}>Edit</button>
                <button class="btn small danger" onClick={() => confirm('Delete this question?') && save({ questions: s.questions.filter((x) => x.id !== q.id) })}>
                  Delete
                </button>
              </div>
            </div>
          ),
        )}
      </div>
      {!s.questions.length && <p class="muted">No questions yet.</p>}
      <div>
        <button
          class="btn danger"
          onClick={async () => {
            if (!confirm(`Delete "${s.name}"? Past sessions keep their copy of the questions.`)) return;
            await deleteSet(s.id);
            props.onDeleted();
          }}
        >
          Delete set
        </button>
      </div>
    </div>
  );
}

function QuestionEditor(props: { q: Question; onSave: (q: Question) => void; onCancel: () => void }) {
  const [q, setQ] = useState<Question>({ ...props.q, options: props.q.options.slice() });
  const [tags, setTags] = useState(props.q.tags.join(', '));
  const opts = q.options;
  const valid = q.text.trim() && opts.filter((o) => o.trim()).length >= 2;
  function done() {
    // Drop empty trailing options, keeping the correct index valid.
    const kept: string[] = [];
    let correct: number | null = null;
    opts.forEach((o, i) => {
      if (!o.trim()) return;
      if (q.correct === i) correct = kept.length;
      kept.push(o.trim());
    });
    props.onSave({ ...q, text: q.text.trim(), options: kept, correct, tags: tags.split(',').map((t) => t.trim()).filter(Boolean) });
  }
  return (
    <div class="stack" style={{ padding: '0.75rem 0', borderBottom: '1px solid var(--border)' }}>
      <label class="field">
        Question
        <textarea style={{ minHeight: '3em' }} value={q.text} onInput={(e) => setQ({ ...q, text: (e.target as HTMLTextAreaElement).value })} />
      </label>
      {[0, 1, 2, 3].map((i) => (
        <div class="row">
          <label class="check" title="Right answer">
            <input type="radio" name={`correct-${q.id}`} checked={q.correct === i} onChange={() => setQ({ ...q, correct: i })} />
            <span class="letter">{LETTERS[i]}</span>
          </label>
          <input
            class="grow"
            value={opts[i] ?? ''}
            placeholder={i < 2 ? 'Answer' : 'Answer (optional)'}
            onInput={(e) => {
              const o = opts.slice();
              o[i] = (e.target as HTMLInputElement).value;
              setQ({ ...q, options: o });
            }}
          />
        </div>
      ))}
      <div class="row">
        <label class="check">
          <input type="radio" name={`correct-${q.id}`} checked={q.correct === null} onChange={() => setQ({ ...q, correct: null })} /> No right answer (opinion question)
        </label>
        <button class="btn small" onClick={() => setQ({ ...q, options: ['True', 'False', '', ''], correct: q.correct !== null && q.correct < 2 ? q.correct : 0 })}>
          Make true/false
        </button>
      </div>
      <label class="field">
        Topics (comma separated, optional)
        <input value={tags} onInput={(e) => setTags((e.target as HTMLInputElement).value)} />
      </label>
      <div class="row">
        <button class="btn primary" disabled={!valid} onClick={done}>
          Save
        </button>
        <button class="btn" onClick={props.onCancel}>
          Cancel
        </button>
      </div>
    </div>
  );
}
