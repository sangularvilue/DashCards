import type { ClassRoom, Question, Session, Student } from './model';
import { LETTERS } from './model';

/** Below this many responses, a question's numbers are mostly noise. */
export const MIN_RESPONSES = 15;

export interface StudentStats {
  student: Student;
  asked: number;
  answered: number;
  keyed: number;
  correct: number;
  avgRtMs: number | null;
}

export interface QuestionStats {
  question: Question;
  timesAsked: number;
  n: number;
  correct: number;
  counts: number[];
  topWrong: { answer: number; share: number } | null;
  discrimination: number | null;
  enoughData: boolean;
  flag: string | null;
}

export interface TagStats {
  tag: string;
  n: number;
  correct: number;
}

export interface ClassStats {
  students: StudentStats[];
  questions: QuestionStats[];
  tags: TagStats[];
  sessions: Session[];
}

function pearson(xs: number[], ys: number[]): number | null {
  const n = xs.length;
  if (n < 3) return null;
  let mx = 0;
  let my = 0;
  for (let i = 0; i < n; i++) {
    mx += xs[i];
    my += ys[i];
  }
  mx /= n;
  my /= n;
  let sxy = 0;
  let sxx = 0;
  let syy = 0;
  for (let i = 0; i < n; i++) {
    const dx = xs[i] - mx;
    const dy = ys[i] - my;
    sxy += dx * dy;
    sxx += dx * dx;
    syy += dy * dy;
  }
  if (sxx === 0 || syy === 0) return null;
  return sxy / Math.sqrt(sxx * syy);
}

export function classStats(cls: ClassRoom, allSessions: Session[]): ClassStats {
  const sessions = allSessions.filter((s) => s.classId === cls.id).sort((a, b) => a.startedAt - b.startedAt);
  const per = new Map<string, StudentStats & { rtSum: number; rtN: number }>();
  for (const st of cls.students) per.set(st.id, { student: st, asked: 0, answered: 0, keyed: 0, correct: 0, avgRtMs: null, rtSum: 0, rtN: 0 });

  interface QAcc {
    question: Question;
    timesAsked: number;
    counts: number[];
    // per response: [studentId, isCorrect]
    keyedResp: [string, number][];
  }
  const qs = new Map<string, QAcc>();
  const tags = new Map<string, TagStats>();

  for (const s of sessions) {
    for (const a of s.asked) {
      const q = a.question;
      let acc = qs.get(q.id);
      if (!acc) {
        acc = { question: q, timesAsked: 0, counts: [0, 0, 0, 0], keyedResp: [] };
        qs.set(q.id, acc);
      }
      acc.question = q; // latest wording
      acc.timesAsked++;
      for (const id of a.rosterIds) {
        const p = per.get(id);
        if (p) p.asked++;
      }
      for (const r of a.responses) {
        acc.counts[r.answer]++;
        const p = per.get(r.studentId);
        if (p) {
          p.answered++;
          if (!r.manual) {
            p.rtSum += r.rtMs;
            p.rtN++;
          }
        }
        if (q.correct !== null) {
          const ok = r.answer === q.correct ? 1 : 0;
          acc.keyedResp.push([r.studentId, ok]);
          if (p) {
            p.keyed++;
            p.correct += ok;
          }
          for (const t of q.tags) {
            let ts = tags.get(t);
            if (!ts) {
              ts = { tag: t, n: 0, correct: 0 };
              tags.set(t, ts);
            }
            ts.n++;
            ts.correct += ok;
          }
        }
      }
    }
  }

  const students: StudentStats[] = [...per.values()].map((p) => ({
    student: p.student,
    asked: p.asked,
    answered: p.answered,
    keyed: p.keyed,
    correct: p.correct,
    avgRtMs: p.rtN ? p.rtSum / p.rtN : null,
  }));

  const questions: QuestionStats[] = [];
  for (const acc of qs.values()) {
    const q = acc.question;
    const n = acc.counts.reduce((a, b) => a + b, 0);
    const correct = q.correct === null ? 0 : acc.counts[q.correct];
    let topWrong: QuestionStats['topWrong'] = null;
    if (q.correct !== null && n > 0) {
      for (let i = 0; i < q.options.length; i++) {
        if (i === q.correct || acc.counts[i] === 0) continue;
        if (!topWrong || acc.counts[i] > acc.counts[topWrong.answer]) topWrong = { answer: i, share: acc.counts[i] / n };
      }
    }
    // Discrimination: does getting this right go along with doing well on everything else?
    let discrimination: number | null = null;
    if (q.correct !== null) {
      const own = new Map<string, { k: number; c: number }>();
      for (const [sid, ok] of acc.keyedResp) {
        const o = own.get(sid) ?? { k: 0, c: 0 };
        o.k++;
        o.c += ok;
        own.set(sid, o);
      }
      const xs: number[] = [];
      const ys: number[] = [];
      for (const [sid, ok] of acc.keyedResp) {
        const p = per.get(sid);
        const o = own.get(sid)!;
        if (!p) continue;
        const restK = p.keyed - o.k;
        if (restK < 3) continue;
        xs.push(ok);
        ys.push((p.correct - o.c) / restK);
      }
      discrimination = pearson(xs, ys);
    }
    const enoughData = n >= MIN_RESPONSES;
    let flag: string | null = null;
    if (enoughData && q.correct !== null) {
      if (discrimination !== null && discrimination < -0.1) {
        flag = 'Students who do well overall missed this one more often. Check the wording or the answer key.';
      } else if (topWrong && topWrong.share > 0.5 && correct / n < 0.3) {
        flag = `Most students chose ${LETTERS[topWrong.answer]}. Is the answer key right?`;
      }
    }
    questions.push({ question: q, timesAsked: acc.timesAsked, n, correct, counts: acc.counts, topWrong, discrimination, enoughData, flag });
  }
  questions.sort((a, b) => Number(!!b.flag) - Number(!!a.flag) || b.n - a.n);
  return { students, questions, tags: [...tags.values()].sort((a, b) => a.tag.localeCompare(b.tag)), sessions };
}

function csvCell(v: string | number): string {
  const s = String(v);
  return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
}

export function classCsv(cls: ClassRoom, allSessions: Session[]): string {
  const names = new Map(cls.students.map((s) => [s.id, s]));
  const rows: (string | number)[][] = [
    ['date', 'question set', 'question', 'topics', 'student', 'card', 'answer', 'correct answer', 'correct', 'response seconds', 'entered by hand'],
  ];
  for (const s of allSessions.filter((x) => x.classId === cls.id)) {
    for (const a of s.asked) {
      const q = a.question;
      for (const r of a.responses) {
        const st = names.get(r.studentId);
        rows.push([
          new Date(a.openedAt).toISOString().slice(0, 16).replace('T', ' '),
          s.setName,
          q.text,
          q.tags.join('; '),
          st?.name ?? '(removed student)',
          st?.card ?? '',
          LETTERS[r.answer],
          q.correct === null ? '' : LETTERS[q.correct],
          q.correct === null ? '' : r.answer === q.correct ? 'yes' : 'no',
          r.manual ? '' : (r.rtMs / 1000).toFixed(1),
          r.manual ? 'yes' : '',
        ]);
      }
    }
  }
  return rows.map((r) => r.map(csvCell).join(',')).join('\n') + '\n';
}
