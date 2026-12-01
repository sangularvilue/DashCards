import { useState } from 'preact/hooks';
import { deleteClass, saveClass, useData } from '../../store';
import { uid, type ClassRoom, type Student } from '../../model';
import { MAX_CARD } from '../../codes';
import type { Tab } from './TeacherApp';

function nextFreeCards(used: Set<number>, n: number): number[] {
  const out: number[] = [];
  for (let c = 1; c <= MAX_CARD && out.length < n; c++) if (!used.has(c)) out.push(c);
  return out;
}

export function ClassesView(props: { goTo: (t: Tab) => void }) {
  const data = useData();
  const [selId, setSelId] = useState<string | null>(data.classes[0]?.id ?? null);
  const sel = data.classes.find((c) => c.id === selId) ?? null;

  async function create() {
    const c: ClassRoom = { id: uid(), name: `Class ${data.classes.length + 1}`, students: [], createdAt: Date.now() };
    await saveClass(c);
    setSelId(c.id);
  }

  return (
    <div class="row" style={{ alignItems: 'flex-start', gap: '1rem' }}>
      <div class="card stack" style={{ width: '240px', flex: '0 0 auto' }}>
        <h2>Classes</h2>
        {data.classes.map((c) => (
          <button class="btn" style={{ justifyContent: 'flex-start', fontWeight: c.id === selId ? 700 : 400 }} onClick={() => setSelId(c.id)}>
            {c.name} <span class="muted small">({c.students.length})</span>
          </button>
        ))}
        <button class="btn primary" onClick={create}>
          + New class
        </button>
      </div>
      <div class="grow" style={{ minWidth: '300px' }}>
        {sel ? <ClassEditor key={sel.id} cls={sel} goTo={props.goTo} onDeleted={() => setSelId(null)} /> : <p class="muted">Create a class to add students.</p>}
      </div>
    </div>
  );
}

function ClassEditor(props: { cls: ClassRoom; goTo: (t: Tab) => void; onDeleted: () => void }) {
  const c = props.cls;
  const [paste, setPaste] = useState('');
  const save = (patch: Partial<ClassRoom>) => saveClass({ ...c, ...patch });
  const setStudent = (id: string, patch: Partial<Student>) => save({ students: c.students.map((s) => (s.id === id ? { ...s, ...patch } : s)) });

  const counts = new Map<number, number>();
  c.students.forEach((s) => counts.set(s.card, (counts.get(s.card) ?? 0) + 1));
  const dupes = [...counts].filter(([, n]) => n > 1).map(([k]) => k);

  function addStudents() {
    const names = paste
      .split('\n')
      .map((n) => n.trim())
      .filter(Boolean);
    if (!names.length) return;
    const cards = nextFreeCards(new Set(c.students.map((s) => s.card)), names.length);
    const added = names.slice(0, cards.length).map((name, i) => ({ id: uid(), name, card: cards[i] }));
    void save({ students: [...c.students, ...added] });
    setPaste('');
    if (cards.length < names.length) alert(`Only ${MAX_CARD} cards exist, so ${names.length - cards.length} names weren't added.`);
  }

  return (
    <div class="card stack">
      <div class="row spread">
        <label class="field grow">
          Class name
          <input value={c.name} onChange={(e) => save({ name: (e.target as HTMLInputElement).value })} />
        </label>
        <div class="row">
          <button class="btn" disabled={!c.students.length} onClick={() => window.open(`${location.pathname}#/print?class=${c.id}&size=standard`, '_blank')}>
            Print this class's cards
          </button>
        </div>
      </div>

      <div class="stack">
        <label class="field">
          Add students (one name per line)
          <textarea value={paste} placeholder={'Ada Lovelace\nAlan Turing\n…'} onInput={(e) => setPaste((e.target as HTMLTextAreaElement).value)} />
        </label>
        <div class="row">
          <button class="btn primary" onClick={addStudents} disabled={!paste.trim()}>
            Add students
          </button>
          <span class="small muted">Each student gets the next free card number. Every class uses its own cards 1, 2, 3…</span>
        </div>
      </div>

      {dupes.length > 0 && <div class="notice bad">Two students share card {dupes.join(', ')}. Give each student their own number.</div>}

      {c.students.length > 0 && (
        <div class="table-wrap">
          <table>
            <thead>
              <tr>
                <th style={{ width: '90px' }}>Card</th>
                <th>Name</th>
                <th>Nickname for scoreboard (optional)</th>
                <th />
              </tr>
            </thead>
            <tbody>
              {c.students
                .slice()
                .sort((a, b) => a.card - b.card)
                .map((s) => (
                  <tr>
                    <td>
                      <input
                        type="number"
                        min={1}
                        max={MAX_CARD}
                        style={{ width: '72px' }}
                        value={s.card}
                        aria-label={`Card number for ${s.name}`}
                        onChange={(e) => {
                          const n = Math.round(Number((e.target as HTMLInputElement).value));
                          if (n >= 1 && n <= MAX_CARD) void setStudent(s.id, { card: n });
                        }}
                      />
                    </td>
                    <td>
                      <input value={s.name} aria-label="Name" onChange={(e) => setStudent(s.id, { name: (e.target as HTMLInputElement).value })} />
                    </td>
                    <td>
                      <input value={s.nickname ?? ''} aria-label="Nickname" placeholder="—" onChange={(e) => setStudent(s.id, { nickname: (e.target as HTMLInputElement).value })} />
                    </td>
                    <td>
                      <button class="btn small danger" onClick={() => confirm(`Remove ${s.name}? Their past answers stay in history.`) && save({ students: c.students.filter((x) => x.id !== s.id) })}>
                        Remove
                      </button>
                    </td>
                  </tr>
                ))}
            </tbody>
          </table>
        </div>
      )}
      <div>
        <button
          class="btn danger"
          onClick={async () => {
            if (!confirm(`Delete the class "${c.name}"? Its session history stays until you delete it in History.`)) return;
            await deleteClass(c.id);
            props.onDeleted();
          }}
        >
          Delete class
        </button>
      </div>
    </div>
  );
}
