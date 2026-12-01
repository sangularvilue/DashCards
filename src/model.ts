export interface Student {
  id: string;
  name: string;
  /** Shown on the projector scoreboard instead of the name, if set. */
  nickname?: string;
  card: number;
}

export interface ClassRoom {
  id: string;
  name: string;
  students: Student[];
  createdAt: number;
}

export interface Question {
  id: string;
  text: string;
  /** 2 to 4 options, shown as A-D. */
  options: string[];
  /** Index of the correct option, or null for opinion questions. */
  correct: number | null;
  tags: string[];
}

export interface QuestionSet {
  id: string;
  name: string;
  questions: Question[];
  createdAt: number;
  updatedAt: number;
}

export interface StudentResponse {
  studentId: string;
  answer: number;
  rtMs: number;
  changes: number;
  /** True when the teacher entered or changed it by hand. */
  manual?: boolean;
}

export interface AskedQuestion {
  /** Snapshot, so history survives later edits to the set. */
  question: Question;
  openedAt: number;
  lockedAt: number;
  timerSec: number;
  /** Students on the roster when the question was asked. */
  rosterIds: string[];
  responses: StudentResponse[];
}

export interface Session {
  id: string;
  classId: string;
  setId: string;
  setName: string;
  startedAt: number;
  endedAt?: number;
  game: boolean;
  speedBonus: boolean;
  asked: AskedQuestion[];
}

export interface AppData {
  classes: ClassRoom[];
  sets: QuestionSet[];
  sessions: Session[];
}

export function uid(): string {
  const a = new Uint8Array(9);
  crypto.getRandomValues(a);
  return Array.from(a, (b) => b.toString(36).padStart(2, '0')).join('').slice(0, 14);
}

export const LETTERS = ['A', 'B', 'C', 'D'];
