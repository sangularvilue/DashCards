// Runs one class session: open a question, collect answers, lock, show results.
import { AnswerTracker } from './tracker';
import { saveSession } from './store';
import type { ClassRoom, Question, QuestionSet, Session, Student, StudentResponse } from './model';
import { uid } from './model';
import type { ProjectorPhase, ProjectorState } from './projector-protocol';

export type Phase = Exclude<ProjectorPhase, 'idle'>;

export interface RunConfig {
  cls: ClassRoom;
  set: QuestionSet;
  timerSec: number;
  game: boolean;
  speedBonus: boolean;
}

export interface LiveAnswer {
  answer: number;
  rtMs: number;
  changes: number;
  manual: boolean;
}

export function displayName(s: Student, all: Student[]): string {
  if (s.nickname?.trim()) return s.nickname.trim();
  const [first, ...rest] = s.name.trim().split(/\s+/);
  const clash = all.some((o) => o.id !== s.id && o.name.trim().split(/\s+/)[0] === first);
  return clash && rest.length ? `${first} ${rest[rest.length - 1][0]}.` : first;
}

export class SessionRunner {
  readonly cfg: RunConfig;
  readonly session: Session;
  phase: Phase = 'ready';
  index = 0;
  endsAt: number | null = null;
  unknownCards = new Set<number>();
  /** Called with true while a question is open, so the camera can speed up. */
  onCameraMode: (active: boolean) => void = () => undefined;

  private tracker: AnswerTracker | null = null;
  private overrides = new Map<string, number | null>();
  private byCard: Map<number, Student>;
  private listeners = new Set<() => void>();
  private timer: ReturnType<typeof setInterval> | undefined;

  constructor(cfg: RunConfig) {
    this.cfg = cfg;
    this.byCard = new Map(cfg.cls.students.map((s) => [s.card, s]));
    this.session = {
      id: uid(),
      classId: cfg.cls.id,
      setId: cfg.set.id,
      setName: cfg.set.name,
      startedAt: Date.now(),
      game: cfg.game,
      speedBonus: cfg.speedBonus,
      asked: [],
    };
    void saveSession(this.session);
  }

  subscribe(f: () => void): () => void {
    this.listeners.add(f);
    return () => void this.listeners.delete(f);
  }

  private notify() {
    this.listeners.forEach((f) => f());
  }

  get total(): number {
    return this.cfg.set.questions.length;
  }

  get question(): Question | null {
    return this.cfg.set.questions[this.index] ?? null;
  }

  get students(): Student[] {
    return this.cfg.cls.students;
  }

  /** Card numbers on this class's roster. */
  get rosterCards(): number[] {
    return this.cfg.cls.students.map((s) => s.card);
  }

  /** Card reads from the camera. t is performance.now() when the frame was taken. */
  ingest(reads: ReadonlyArray<readonly [number, number]>, t: number): void {
    if (this.phase !== 'open' || !this.tracker) return;
    const roster: [number, number][] = [];
    let changed = false;
    for (const r of reads) {
      if (this.byCard.has(r[0])) roster.push([r[0], r[1]]);
      else if (!this.unknownCards.has(r[0])) {
        this.unknownCards.add(r[0]);
        changed = true;
      }
    }
    if (this.tracker.ingest(roster, t) || changed) this.notify();
  }

  /** Answers so far for the current question, by student id. */
  answers(): Map<string, LiveAnswer> {
    const out = new Map<string, LiveAnswer>();
    if (this.phase === 'ready') return out;
    if (this.phase !== 'open') {
      const asked = this.session.asked[this.session.asked.length - 1];
      for (const r of asked?.responses ?? []) out.set(r.studentId, { answer: r.answer, rtMs: r.rtMs, changes: r.changes, manual: !!r.manual });
      return out;
    }
    for (const [card, a] of this.tracker?.answers() ?? []) {
      const s = this.byCard.get(card);
      if (s) out.set(s.id, { ...a, manual: false });
    }
    for (const [sid, ans] of this.overrides) {
      if (ans === null) out.delete(sid);
      else out.set(sid, { answer: ans, rtMs: 0, changes: 0, manual: true });
    }
    return out;
  }

  open(): void {
    if (!this.question) return;
    this.tracker = new AnswerTracker(performance.now());
    this.overrides.clear();
    this.unknownCards.clear();
    this.endsAt = this.cfg.timerSec > 0 ? Date.now() + this.cfg.timerSec * 1000 : null;
    this.phase = 'open';
    clearInterval(this.timer);
    if (this.endsAt) {
      this.timer = setInterval(() => {
        if (this.endsAt && Date.now() >= this.endsAt) this.lock();
      }, 100);
    }
    this.onCameraMode(true);
    this.notify();
  }

  lock(): void {
    if (this.phase !== 'open' || !this.question) return;
    clearInterval(this.timer);
    this.tracker?.lock();
    const answers = this.answers();
    const responses: StudentResponse[] = [];
    for (const [sid, a] of answers) {
      responses.push({ studentId: sid, answer: a.answer, rtMs: a.rtMs, changes: a.changes, ...(a.manual ? { manual: true } : {}) });
    }
    this.session.asked.push({
      question: this.question,
      openedAt: Date.now() - Math.round(performance.now() - (this.tracker?.openedAt ?? performance.now())),
      lockedAt: Date.now(),
      timerSec: this.cfg.timerSec,
      rosterIds: this.students.map((s) => s.id),
      responses,
    });
    this.endsAt = null;
    this.phase = 'results';
    void saveSession(this.session);
    this.onCameraMode(false);
    this.notify();
  }

  /** Teacher types an answer for a student (null clears it). */
  setManual(studentId: string, answer: number | null): void {
    if (this.phase === 'open') {
      this.overrides.set(studentId, answer);
    } else if (this.phase !== 'ready' && this.phase !== 'done') {
      const asked = this.session.asked[this.session.asked.length - 1];
      if (!asked) return;
      asked.responses = asked.responses.filter((r) => r.studentId !== studentId);
      if (answer !== null) asked.responses.push({ studentId, answer, rtMs: 0, changes: 0, manual: true });
      void saveSession(this.session);
    }
    this.notify();
  }

  private hasKey(): boolean {
    return this.question?.correct !== null && this.question?.correct !== undefined;
  }

  private isLast(): boolean {
    return this.index >= this.total - 1;
  }

  /** The big button: move to the next step. */
  advance(): void {
    switch (this.phase) {
      case 'ready':
        return this.open();
      case 'open':
        return this.lock();
      case 'results':
        if (this.hasKey()) return this.go('reveal');
        if (this.cfg.game) return this.go('scoreboard');
        return this.next();
      case 'reveal':
        if (this.cfg.game) return this.go('scoreboard');
        return this.next();
      case 'scoreboard':
        return this.next();
    }
  }

  advanceLabel(): string {
    const nextQ = this.isLast() ? 'Finish' : 'Next question';
    switch (this.phase) {
      case 'ready':
        return 'Show first question';
      case 'open':
        return 'Lock answers';
      case 'results':
        if (this.hasKey()) return 'Reveal answer';
        return this.cfg.game ? 'Show scores' : nextQ;
      case 'reveal':
        return this.cfg.game ? 'Show scores' : nextQ;
      case 'scoreboard':
        return nextQ;
      default:
        return '';
    }
  }

  private go(p: Phase) {
    this.phase = p;
    this.notify();
  }

  next(): void {
    if (this.isLast()) return this.finish();
    this.index++;
    this.open();
  }

  finish(): void {
    clearInterval(this.timer);
    if (this.phase === 'open') this.lock();
    this.session.endedAt = Date.now();
    this.phase = 'done';
    void saveSession(this.session);
    this.onCameraMode(false);
    this.notify();
  }

  dispose(): void {
    clearInterval(this.timer);
  }

  /** Game scores for this session. */
  scores(): Map<string, number> {
    const out = new Map<string, number>();
    for (const a of this.session.asked) {
      if (a.question.correct === null) continue;
      const limit = a.timerSec * 1000;
      for (const r of a.responses) {
        if (r.answer !== a.question.correct) continue;
        let pts = 1000;
        if (this.cfg.speedBonus && limit > 0 && !r.manual) pts = Math.round(1000 * (1 - 0.5 * Math.min(r.rtMs / limit, 1)));
        out.set(r.studentId, (out.get(r.studentId) ?? 0) + pts);
      }
    }
    return out;
  }

  leaderboard(n = 5): { name: string; score: number }[] {
    const sc = this.scores();
    return this.students
      .map((s) => ({ name: displayName(s, this.students), score: sc.get(s.id) ?? 0 }))
      .filter((x) => x.score > 0)
      .sort((a, b) => b.score - a.score)
      .slice(0, n);
  }

  counts(): number[] {
    const c = [0, 0, 0, 0];
    for (const a of this.answers().values()) c[a.answer]++;
    return c;
  }

  projectorState(): ProjectorState {
    const q = this.question;
    const showQ = this.phase !== 'ready' && this.phase !== 'done' && q;
    const answered = this.answers().size;
    const st: ProjectorState = {
      phase: this.phase,
      title: `${this.cfg.cls.name} · ${this.cfg.set.name}`,
      index: this.index,
      total: this.total,
      answered,
      expected: this.students.length,
      game: this.cfg.game,
    };
    if (showQ) st.question = { text: q.text, options: q.options };
    if (this.phase === 'open') st.endsAt = this.endsAt;
    if (this.phase === 'results' || this.phase === 'reveal') st.counts = this.counts();
    if (this.phase === 'reveal') st.correct = q?.correct ?? null;
    if (this.phase === 'scoreboard' || (this.phase === 'done' && this.cfg.game)) st.leaderboard = this.leaderboard();
    return st;
  }
}
