import { describe, it, expect } from 'vitest';
import { classStats, classCsv } from '../src/stats';
import type { ClassRoom, Question, Session, AskedQuestion } from '../src/model';

const students = Array.from({ length: 20 }, (_, i) => ({ id: `s${i}`, name: `Student ${i}`, card: i + 1 }));
const cls: ClassRoom = { id: 'c1', name: 'Latin I', students, createdAt: 0 };

function q(id: string, correct: number | null, tags: string[] = []): Question {
  return { id, text: `Question ${id}`, options: ['w', 'x', 'y', 'z'], correct, tags };
}

/** Student i is "strong" when i < 10. */
function asked(question: Question, pick: (i: number) => number): AskedQuestion {
  return {
    question,
    openedAt: 1000,
    lockedAt: 2000,
    timerSec: 0,
    rosterIds: students.map((s) => s.id),
    responses: students.map((s, i) => ({ studentId: s.id, answer: pick(i), rtMs: 1500, changes: 0 })),
  };
}

describe('classStats', () => {
  const normal = Array.from({ length: 6 }, (_, k) => asked(q(`n${k}`, 0, ['grammar']), (i) => (i < 10 ? 0 : (i + k) % 3 === 0 ? 0 : 1)));
  const backwards = asked(q('bad', 2), (i) => (i < 10 ? 1 : 2)); // strong students miss it
  const wrongKey = asked(q('key', 0), (i) => (i < 16 ? 3 : 0));
  const session: Session = {
    id: 'x', classId: 'c1', setId: 'set', setName: 'Set', startedAt: 1, game: false, speedBonus: false,
    asked: [...normal, backwards, wrongKey],
  };
  const st = classStats(cls, [session]);

  it('flags a question that strong students miss', () => {
    const bad = st.questions.find((x) => x.question.id === 'bad')!;
    expect(bad.discrimination!).toBeLessThan(-0.1);
    expect(bad.flag).toMatch(/do well overall/);
  });

  it('does not flag well-behaved questions', () => {
    for (const x of st.questions.filter((x) => x.question.id.startsWith('n'))) expect(x.flag).toBeNull();
  });

  it('notices when most students pick the same wrong answer', () => {
    const k = st.questions.find((x) => x.question.id === 'key')!;
    expect(k.topWrong?.answer).toBe(3);
  });

  it('holds back judgement with too few responses', () => {
    const small: ClassRoom = { ...cls, students: students.slice(0, 5) };
    const s2: Session = { ...session, asked: [asked(q('bad', 2), (i) => (i < 3 ? 1 : 2))] };
    s2.asked[0].responses = s2.asked[0].responses.slice(0, 5);
    const r = classStats(small, [s2]);
    expect(r.questions[0].enoughData).toBe(false);
    expect(r.questions[0].flag).toBeNull();
  });

  it('tracks participation and topics, and exports CSV', () => {
    expect(st.students[0].asked).toBe(8);
    expect(st.students[0].answered).toBe(8);
    expect(st.tags[0].tag).toBe('grammar');
    const csv = classCsv(cls, [session]);
    expect(csv.split('\n')[0]).toMatch(/^date,question set/);
    expect(csv.split('\n').length).toBe(1 + 8 * 20 + 1);
  });
});
