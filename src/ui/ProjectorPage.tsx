// The window the teacher drags onto the projector. It shows only what the
// whole class may see: the question, counts, results and (in game mode) the
// top scores. Never who has or hasn't answered.
import { useEffect, useState } from 'preact/hooks';
import { PROJECTOR_CHANNEL, type ProjectorMsg, type ProjectorState } from '../projector-protocol';
import { LETTERS } from '../model';
import { useTicker } from './common';

export function ProjectorPage() {
  const [st, setSt] = useState<ProjectorState | null>(null);
  useTicker(200);
  useEffect(() => {
    document.title = 'DashCards — projector';
    const ch = new BroadcastChannel(PROJECTOR_CHANNEL);
    ch.onmessage = (e: MessageEvent<ProjectorMsg>) => {
      if (e.data.type === 'state') setSt(e.data.state);
    };
    ch.postMessage({ type: 'hello' } satisfies ProjectorMsg);
    const key = (e: KeyboardEvent) => {
      if (e.key === 'f' || e.key === 'F') {
        if (document.fullscreenElement) void document.exitFullscreen();
        else void document.documentElement.requestFullscreen?.();
      }
    };
    window.addEventListener('keydown', key);
    return () => {
      ch.close();
      window.removeEventListener('keydown', key);
    };
  }, []);

  const hint = <div class="proj-hint">Press F for full screen</div>;
  if (!st || st.phase === 'idle') {
    return (
      <div class="proj">
        <div />
        <div class="proj-main proj-center">
          <div class="proj-big">DashCards</div>
          <div style={{ fontSize: '3vh', color: '#5d5c58' }}>Waiting for the teacher to start…</div>
        </div>
        <div />
        {hint}
      </div>
    );
  }

  const top = (
    <div class="proj-top">
      <span>{st.title}</span>
      <span>{st.total ? `Question ${Math.min(st.index + 1, st.total)} of ${st.total}` : ''}</span>
    </div>
  );

  if (st.phase === 'ready') {
    return (
      <div class="proj">
        {top}
        <div class="proj-main proj-center">
          <div class="proj-big">Get your cards ready</div>
          <div style={{ fontSize: '3.2vh', color: '#5d5c58' }}>Turn the card so your answer's letter is on top, then hold it up facing the front.</div>
        </div>
        <div />
        {hint}
      </div>
    );
  }

  if (st.phase === 'scoreboard' || (st.phase === 'done' && st.leaderboard)) {
    return (
      <div class="proj">
        {top}
        <div class="proj-main">
          <div class="proj-big proj-center" style={{ fontSize: 'clamp(28px,6vh,80px)' }}>
            {st.phase === 'done' ? 'Final scores' : 'Top scores'}
          </div>
          <div class="proj-board">
            {(st.leaderboard ?? []).map((r, i) => (
              <div class="r">
                <span>{i + 1}</span>
                <span>{r.name}</span>
                <span class="p">{r.score.toLocaleString()}</span>
              </div>
            ))}
            {!st.leaderboard?.length && <div class="proj-center" style={{ fontSize: '3vh' }}>No points yet.</div>}
          </div>
        </div>
        <div />
        {hint}
      </div>
    );
  }

  if (st.phase === 'done') {
    return (
      <div class="proj">
        {top}
        <div class="proj-main proj-center">
          <div class="proj-big">All done</div>
        </div>
        <div />
        {hint}
      </div>
    );
  }

  const q = st.question;
  const total = (st.counts ?? []).reduce((a, b) => a + b, 0);
  const remaining = st.endsAt ? Math.max(0, Math.ceil((st.endsAt - Date.now()) / 1000)) : null;
  return (
    <div class="proj">
      {top}
      <div class="proj-main">
        <div class="proj-q">{q?.text}</div>
        <div class="proj-opts">
          {q?.options.map((o, i) => {
            const n = st.counts?.[i] ?? 0;
            const showCounts = st.phase === 'results' || st.phase === 'reveal';
            const reveal = st.phase === 'reveal' && st.correct !== null && st.correct !== undefined;
            const cls = reveal ? (i === st.correct ? 'proj-opt right' : 'proj-opt dim') : 'proj-opt';
            return (
              <div class={cls}>
                {showCounts && <div class="bar" style={{ width: `${total ? (100 * n) / total : 0}%` }} />}
                <div class="L">{LETTERS[i]}</div>
                <div class="T">{o}</div>
                <div class="N">{showCounts ? n : ''}</div>
              </div>
            );
          })}
        </div>
      </div>
      <div class="proj-bottom">
        <span class="proj-count">
          {st.phase === 'open' ? `${st.answered} of ${st.expected} answered` : `${st.answered} answered`}
        </span>
        {st.phase === 'open' && remaining !== null && <span class={remaining <= 5 ? 'proj-timer low' : 'proj-timer'}>{remaining}</span>}
        {st.phase === 'open' && remaining === null && <span>Hold up your card</span>}
      </div>
      {hint}
    </div>
  );
}
