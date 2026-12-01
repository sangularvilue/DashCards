// The phone/iPad on the stand. It reads cards and sends only card numbers and
// answers to the laptop. Video never leaves this device.
import { useEffect, useRef, useState } from 'preact/hooks';
import { CameraEngine } from '../camera';
import { PeerLink, isOfferCode, type LinkMsg } from '../rtc';
import { CameraPreview, QrImage, cameraErrorMessage, useTicker } from './common';

type Step = 'start' | 'starting' | 'scan' | 'answering' | 'answer' | 'paired' | 'lost' | 'test';

export function CameraPage(props: { params: URLSearchParams }) {
  const engineRef = useRef<CameraEngine | null>(null);
  const linkRef = useRef<PeerLink | null>(null);
  const [step, setStep] = useState<Step>('start');
  const [error, setError] = useState('');
  const [answerCode, setAnswerCode] = useState('');
  const [cams, setCams] = useState<MediaDeviceInfo[]>([]);
  const [deviceId, setDeviceId] = useState<string>('');
  const [hidePreview, setHidePreview] = useState(false);
  const [manual, setManual] = useState('');
  const offerFromUrl = props.params.get('pair') ?? '';
  useTicker(500);

  const engine = engineRef.current;

  useEffect(() => {
    return () => {
      engineRef.current?.destroy();
      linkRef.current?.close();
    };
  }, []);

  // Keep the screen awake while the camera runs.
  useEffect(() => {
    if (step === 'start') return;
    let lock: { release(): Promise<void> } | null = null;
    const nav = navigator as Navigator & { wakeLock?: { request(t: 'screen'): Promise<{ release(): Promise<void> }> } };
    nav.wakeLock?.request('screen').then((l) => (lock = l), () => undefined);
    return () => void lock?.release();
  }, [step === 'start']);

  async function start(id?: string) {
    setError('');
    setStep('starting');
    try {
      const e = engineRef.current ?? new CameraEngine();
      engineRef.current = e;
      await e.start(id ? { deviceId: id } : { facing: 'environment' });
      setCams(await CameraEngine.listCameras());
      setDeviceId(e.deviceId ?? '');
      if (linkRef.current?.state === 'open') return setStep('paired');
      if (offerFromUrl && isOfferCode(offerFromUrl) && !linkRef.current) return answer(offerFromUrl);
      scanForOffer();
    } catch (err) {
      setError(cameraErrorMessage(err));
      setStep('start');
    }
  }

  function scanForOffer() {
    const e = engineRef.current!;
    e.mode = 'qr';
    e.onQr = (text) => {
      const code = text.includes('pair=') ? decodeURIComponent(text.split('pair=')[1].split('&')[0]) : text;
      if (isOfferCode(code)) void answer(code);
    };
    setStep('scan');
  }

  async function answer(offer: string) {
    const e = engineRef.current!;
    e.mode = 'paused';
    e.onQr = () => undefined;
    setStep('answering');
    setError('');
    linkRef.current?.close();
    const link = new PeerLink();
    linkRef.current = link;
    link.onState = (s) => {
      if (s === 'open') {
        link.send({ type: 'hello', label: e.label || 'Camera' } satisfies LinkMsg);
        e.mode = 'cards';
        e.onFrame = (f) => {
          link.send({ type: 'reads', reads: f.dets.map((d) => [d.card, d.answer, d.errors]), w: f.w, h: f.h, ms: Math.round(f.ms) } satisfies LinkMsg);
        };
        setStep('paired');
      } else if (s === 'closed') {
        e.onFrame = () => undefined;
        setStep('lost');
      }
    };
    link.onMessage = (raw) => {
      const m = raw as LinkMsg;
      if (m.type === 'mode') {
        e.active = m.active;
        e.allowed = m.allowed;
      }
    };
    try {
      setAnswerCode(await link.answerOffer(offer));
      setStep('answer');
    } catch (err) {
      setError((err as Error).message);
      scanForOffer();
    }
  }

  function testReading() {
    const e = engineRef.current!;
    e.mode = 'cards';
    e.active = true;
    e.allowed = null;
    e.onFrame = () => undefined;
    setStep('test');
  }

  const visible = engine?.last && performance.now() - engine.last.t < 1500 ? engine.last.dets.length : 0;
  const res = engine?.video.videoWidth ? `${engine.video.videoWidth}×${engine.video.videoHeight}` : '';

  return (
    <div class="cam-page stack">
      <div class="row spread">
        <h1 style={{ margin: 0 }}>Camera</h1>
        {step !== 'start' && step !== 'starting' && cams.length > 1 && (
          <select
            aria-label="Camera"
            value={deviceId}
            onChange={(ev) => {
              const id = (ev.target as HTMLSelectElement).value;
              setDeviceId(id);
              void start(id);
            }}
          >
            {cams.map((c, i) => (
              <option value={c.deviceId}>{c.label || `Camera ${i + 1}`}</option>
            ))}
          </select>
        )}
      </div>

      {error && <div class="notice bad">{error}</div>}

      {(step === 'start' || step === 'starting') && (
        <div class="card stack">
          <p>
            Put this phone or iPad on a stand at the front of the room, facing the students. Plug it in: reading cards uses battery.
          </p>
          <button class="btn primary big" disabled={step === 'starting'} onClick={() => start()}>
            {step === 'starting' ? 'Starting camera…' : 'Start camera'}
          </button>
          <p class="small muted">Video stays on this device. Only card numbers and answers are sent to the teacher's laptop.</p>
        </div>
      )}

      {step === 'scan' && (
        <div class="notice">
          <strong>Point this camera at the pairing code on the teacher's laptop.</strong> (On the laptop: Camera → Use a phone or iPad.)
          <div class="row" style={{ marginTop: '0.5rem' }}>
            <button class="btn small" onClick={testReading}>
              Just test card reading
            </button>
          </div>
        </div>
      )}

      {step === 'answering' && <div class="notice">Connecting…</div>}

      {step === 'answer' && (
        <div class="card stack" style={{ textAlign: 'center' }}>
          <h2>Now hold this screen up to the laptop's camera</h2>
          <div>
            <QrImage text={answerCode} size={340} label="Pairing answer code" />
          </div>
          <details class="small">
            <summary>No camera on the laptop?</summary>
            <p>Type or paste this code into the laptop instead:</p>
            <code style={{ wordBreak: 'break-all' }}>{answerCode}</code>
          </details>
        </div>
      )}

      {step === 'paired' && (
        <div class="card row spread">
          <div>
            <div class="cam-status">Connected ✓</div>
            <div class="muted">
              {visible} card{visible === 1 ? '' : 's'} in view · {engine?.fps.toFixed(1)} frames/s · {res}
            </div>
          </div>
          <button class="btn" onClick={() => setHidePreview(true)}>
            Hide picture
          </button>
        </div>
      )}

      {step === 'lost' && (
        <div class="notice bad stack">
          <strong>Disconnected from the laptop.</strong>
          <div class="row">
            <button class="btn primary" onClick={scanForOffer}>
              Pair again
            </button>
          </div>
        </div>
      )}

      {step === 'test' && (
        <div class="notice row spread">
          <span>
            Test mode: {visible} card{visible === 1 ? '' : 's'} in view · {engine?.fps.toFixed(1)} frames/s · {res}. Cards it can read are
            outlined in green.
          </span>
          <button class="btn small" onClick={scanForOffer}>
            Pair with laptop
          </button>
        </div>
      )}

      {engine && step !== 'start' && step !== 'starting' && <CameraPreview engine={engine} />}

      {(step === 'scan' || step === 'lost') && (
        <details class="small">
          <summary>Can't scan the code?</summary>
          <div class="row" style={{ marginTop: '0.5rem' }}>
            <input class="grow" placeholder="Paste the laptop's pairing code" value={manual} onInput={(e) => setManual((e.target as HTMLInputElement).value)} />
            <button class="btn" onClick={() => isOfferCode(manual.trim()) ? void answer(manual.trim()) : setError("That isn't the laptop's pairing code.")}>
              Connect
            </button>
          </div>
        </details>
      )}

      {hidePreview && step === 'paired' && (
        <div class="dark-screen" onClick={() => setHidePreview(false)}>
          <div>
            <div style={{ fontSize: '1.4rem', fontWeight: 700, color: '#d0d0d0' }}>DashCards camera is running</div>
            <div>
              {visible} card{visible === 1 ? '' : 's'} in view. Tap to show the picture.
            </div>
          </div>
        </div>
      )}
    </div>
  );
}
