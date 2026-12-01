import { useState } from 'preact/hooks';
import { deleteSession, useData } from '../../store';
import { classCsv, classStats, MIN_RESPONSES } from '../../stats';
import { LETTERS } from '../../model';
import { fmtDate, pct } from '../common';

export function HistoryView() {
  const data = useData();
  const [classId, setClassId] = useState(data.classes[0]?.id ?? '');
  const cls = data.classes.find((c) => c.id === classId);
  if (!cls) return <p class="muted">No classes yet.</p>;
  const st = classStats(cls, data.sessions);

  function exportCsv() {
    const blob = new Blob([classCsv(cls!, data.sessions)], { type: 'text/csv' });
    const a = document.createElement('a');
    a.href = URL.createObjectURL(blob);
    a.download = `${cls!.name.replace(/[^\w -]+/g, '')} answers.csv`;
    a.click();
    setTimeout(() => URL.revokeObjectURL(a.href), 5000);
  }

  return (
    <div class="stack">
      <div class="row spread">
        <label class="field">
          Class
          <select value={cls.id} onChange={(e) => setClassId((e.target as HTMLSelectElement).value)}>
            {data.classes.map((c) => (
              <option value={c.id}>{c.name}</option>
            ))}
          </select>
        </label>
        <button class="btn" onClick={exportCsv} disabled={!st.sessions.length}>
          Export answers (CSV)
        </button>
      </div>

      {!st.sessions.length && <p class="muted">No sessions with this class yet.</p>}

      {st.questions.some((q) => q.flag) && (
        <div class="card stack">
          <h2>Questions to check</h2>
          {st.questions
            .filter((q) => q.flag)
            .map((q) => (
              <div class="notice">
                <strong>{q.question.text}</strong>
                <div class="small">{q.flag}</div>
              </div>
            ))}
        </div>
      )}

      {st.sessions.length > 0 && (
        <div class="card stack">
          <h2>Students</h2>
          <div class="table-wrap">
            <table>
              <thead>
                <tr>
                  <th>Card</th>
                  <th>Name</th>
                  <th>Answered</th>
                  <th>Correct</th>
                  <th>Typical time to answer</th>
                </tr>
              </thead>
              <tbody>
                {st.students
                  .slice()
                  .sort((a, b) => a.student.card - b.student.card)
                  .map((s) => (
                    <tr>
                      <td>{s.student.card}</td>
                      <td>{s.student.name}</td>
                      <td>
                        {s.answered} of {s.asked} ({pct(s.answered, s.asked)})
                      </td>
                      <td>{s.keyed ? `${pct(s.correct, s.keyed)} of ${s.keyed}` : '–'}</td>
                      <td>{s.avgRtMs !== null ? `${(s.avgRtMs / 1000).toFixed(1)} s` : '–'}</td>
                    </tr>
                  ))}
              </tbody>
            </table>
          </div>
        </div>
      )}

      {st.questions.length > 0 && (
        <div class="card stack">
          <h2>Questions</h2>
          <div class="table-wrap">
            <table>
              <thead>
                <tr>
                  <th>Question</th>
                  <th>Asked</th>
                  <th>Answers</th>
                  <th>Correct</th>
                  <th>Most common wrong answer</th>
                  <th>Check</th>
                </tr>
              </thead>
              <tbody>
                {st.questions.map((q) => (
                  <tr>
                    <td>{q.question.text}</td>
                    <td>{q.timesAsked}×</td>
                    <td>{q.n}</td>
                    <td>{q.question.correct === null ? 'opinion' : pct(q.correct, q.n)}</td>
                    <td>{q.topWrong ? `${LETTERS[q.topWrong.answer]}: ${q.question.options[q.topWrong.answer]} (${Math.round(q.topWrong.share * 100)}%)` : '–'}</td>
                    <td class="small">{q.flag ? '⚠ see above' : q.enoughData || q.question.correct === null ? 'OK' : <span class="muted">Not enough answers yet ({q.n}/{MIN_RESPONSES})</span>}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </div>
      )}

      {st.tags.length > 0 && (
        <div class="card stack">
          <h2>Topics</h2>
          <table>
            <thead>
              <tr>
                <th>Topic</th>
                <th>Answers</th>
                <th>Correct</th>
              </tr>
            </thead>
            <tbody>
              {st.tags.map((t) => (
                <tr>
                  <td>{t.tag}</td>
                  <td>{t.n}</td>
                  <td>{pct(t.correct, t.n)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}

      {st.sessions.length > 0 && (
        <div class="card stack">
          <h2>Sessions</h2>
          <table>
            <thead>
              <tr>
                <th>When</th>
                <th>Questions</th>
                <th>Asked</th>
                <th>Mode</th>
                <th />
              </tr>
            </thead>
            <tbody>
              {st.sessions
                .slice()
                .reverse()
                .map((s) => (
                  <tr>
                    <td>{fmtDate(s.startedAt)}</td>
                    <td>{s.setName}</td>
                    <td>{s.asked.length}</td>
                    <td>{s.game ? 'Game' : 'Normal'}</td>
                    <td>
                      <button class="btn small danger" onClick={() => confirm('Delete this session and its answers?') && deleteSession(s.id)}>
                        Delete
                      </button>
                    </td>
                  </tr>
                ))}
            </tbody>
          </table>
        </div>
      )}
    </div>
  );
}
