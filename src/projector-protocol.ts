export const PROJECTOR_CHANNEL = 'dashcards-projector';

export type ProjectorPhase = 'idle' | 'ready' | 'open' | 'results' | 'reveal' | 'scoreboard' | 'done';

/** Everything the projector window shows. It never includes student names, except nicknames on the game scoreboard. */
export interface ProjectorState {
  phase: ProjectorPhase;
  title: string;
  index: number;
  total: number;
  question?: { text: string; options: string[] };
  /** Date.now() time when the countdown ends. */
  endsAt?: number | null;
  answered: number;
  expected: number;
  counts?: number[];
  correct?: number | null;
  leaderboard?: { name: string; score: number }[];
  game: boolean;
}

export type ProjectorMsg = { type: 'state'; state: ProjectorState } | { type: 'hello' };
