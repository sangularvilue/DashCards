import { useEffect, useRef, useState } from 'preact/hooks';
import { loadStore } from '../../store';
import { startAutoBackup } from '../../backup';
import { hub } from '../../camera-hub';
import type { SessionRunner } from '../../session';
import { PROJECTOR_CHANNEL, type ProjectorMsg, type ProjectorState } from '../../projector-protocol';
import { CameraDialog, cameraSummary, useHub } from './CameraDialog';
import { RunView } from './RunView';
import { ClassesView } from './ClassesView';
import { SetsView } from './SetsView';
import { HistoryView } from './HistoryView';
import { CardsView } from './CardsView';
import { SettingsView } from './SettingsView';

export type Tab = 'run' | 'classes' | 'sets' | 'history' | 'cards' | 'settings';
const TABS: [Tab, string][] = [
  ['run', 'Run'],
  ['classes', 'Classes'],
  ['sets', 'Questions'],
  ['history', 'History'],
  ['cards', 'Print cards'],
  ['settings', 'Backup & settings'],
];

const IDLE: ProjectorState = { phase: 'idle', title: '', index: 0, total: 0, answered: 0, expected: 0, game: false };

export function openProjector() {
  window.open(`${location.pathname}#/projector`, 'dashcards-projector', 'popup,width=1280,height=720');
}

export function TeacherApp() {
  const [loaded, setLoaded] = useState(false);
  const [tab, setTab] = useState<Tab>('run');
  const [showCam, setShowCam] = useState(false);
  const [runner, setRunner] = useState<SessionRunner | null>(null);
  const [, bump] = useState(0);
  const chan = useRef<BroadcastChannel | null>(null);
  useHub();

  useEffect(() => {
    document.title = 'DashCards';
    loadStore().then(() => setLoaded(true));
    startAutoBackup();
    const ch = new BroadcastChannel(PROJECTOR_CHANNEL);
    chan.current = ch;
    return () => ch.close();
  }, []);

  // Camera reads go to the running session.
  useEffect(() => hub.onReads((reads, t) => runner?.ingest(reads, t)), [runner]);

  // Keep the projector window in sync.
  useEffect(() => {
    const ch = chan.current;
    if (!ch) return;
    const post = () => ch.postMessage({ type: 'state', state: runner ? runner.projectorState() : IDLE } satisfies ProjectorMsg);
    ch.onmessage = (e: MessageEvent<ProjectorMsg>) => e.data.type === 'hello' && post();
    post();
    if (!runner) return;
    runner.onCameraMode = (active) => hub.setActive(active, runner.rosterCards);
    hub.setActive(false, runner.rosterCards);
    return runner.subscribe(() => {
      post();
      bump((n) => n + 1);
    });
  }, [runner, loaded]);

  const cam = cameraSummary();
  if (!loaded) return <div class="page">Loading…</div>;
  return (
    <>
      <header class="app-header">
        <div class="inner">
          <span class="brand">DashCards</span>
          <nav class="tabs" role="tablist">
            {TABS.map(([id, label]) => (
              <button role="tab" aria-selected={tab === id} onClick={() => setTab(id)}>
                {label}
              </button>
            ))}
          </nav>
          <button class="pill" onClick={() => setShowCam(true)} title="Camera">
            <span class={`dot ${cam.dot}`} /> {cam.text}
          </button>
          <button class="pill" onClick={openProjector}>
            Projector view
          </button>
        </div>
      </header>
      <main class="page">
        {tab === 'run' && <RunView runner={runner} setRunner={setRunner} openCamera={() => setShowCam(true)} goTo={setTab} />}
        {tab === 'classes' && <ClassesView goTo={setTab} />}
        {tab === 'sets' && <SetsView />}
        {tab === 'history' && <HistoryView />}
        {tab === 'cards' && <CardsView />}
        {tab === 'settings' && <SettingsView />}
      </main>
      {showCam && <CameraDialog onClose={() => setShowCam(false)} />}
    </>
  );
}
