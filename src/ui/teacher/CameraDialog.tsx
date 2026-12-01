import { useEffect, useRef, useState } from 'preact/hooks';
import { CameraEngine } from '../../camera';
import { hub } from '../../camera-hub';
import { isAnswerCode } from '../../rtc';
import { CameraPreview, Modal, QrImage, cameraErrorMessage, useTicker } from '../common';

export function useHub() {
  const [, set] = useState(0);
  useEffect(() => hub.subscribe(() => set((n) => n + 1)), []);
  return hub;
}

export function cameraSummary(): { text: string; dot: string } {
  switch (hub.status) {
    case 'live':
      return { text: `${hub.kind === 'remote' ? 'Phone camera' : 'Camera'} · ${hub.visible} card${hub.visible === 1 ? '' : 's'} in view`, dot: 'live' };
    case 'starting':
      return { text: 'Camera starting…', dot: 'warn' };
    case 'waiting':
      return { text: 'Waiting for phone…', dot: 'warn' };
    case 'lost':
      return { text: 'Camera disconnected', dot: 'bad' };
    default:
      return { text: 'No camera', dot: '' };
  }
}

export function CameraDialog(props: { onClose: () => void }) {
  useHub();
  useTicker(500);
  const [mode, setMode] = useState<'choose' | 'local' | 'phone'>(hub.kind === 'local' ? 'local' : hub.kind === 'remote' ? 'phone' : 'choose');
  const [error, setError] = useState('');
  const [cams, setCams] = useState<MediaDeviceInfo[]>([]);
  const [offer, setOffer] = useState('');
  const [manual, setManual] = useState('');
  const scanner = useRef<CameraEngine | null>(null);
  const [scanning, setScanning] = useState(false);

  useEffect(() => () => scanner.current?.destroy(), []);

  async function useLocal(deviceId?: string) {
    setError('');
    setMode('local');
    try {
      await hub.useLocal(deviceId);
      setCams(await CameraEngine.listCameras());
    } catch (e) {
      setError(cameraErrorMessage(e));
    }
  }

  async function pairPhone() {
    setError('');
    setMode('phone');
    try {
      const code = await hub.startPairing();
      setOffer(code);
      await startScanner();
    } catch (e) {
      setError((e as Error).message);
    }
  }

  async function startScanner() {
    scanner.current?.destroy();
    const s = new CameraEngine();
    scanner.current = s;
    s.mode = 'qr';
    s.onQr = (text) => {
      if (isAnswerCode(text)) void finish(text);
    };
    try {
      await s.start({ facing: 'user' });
      setScanning(true);
    } catch {
      setScanning(false); // no webcam: the typed code still works
    }
  }

  async function finish(code: string) {
    try {
      await hub.finishPairing(code.trim());
      scanner.current?.destroy();
      scanner.current = null;
      setScanning(false);
    } catch (e) {
      setError((e as Error).message);
    }
  }

  const pairUrl = offer ? `${location.origin}${location.pathname}#/camera?pair=${encodeURIComponent(offer)}` : '';
  const live = hub.status === 'live';

  return (
    <Modal title="Camera" onClose={props.onClose}>
      <div class="stack">
        {error && <div class="notice bad">{error}</div>}
        {mode === 'choose' && (
          <>
            <p class="muted">Where is the camera that will read the cards?</p>
            <div class="choice">
              <button class="card stack" style={{ textAlign: 'left', cursor: 'pointer' }} onClick={pairPhone}>
                <strong>A phone or iPad on a stand</strong>
                <span class="muted small">Recommended. Pairs over Wi-Fi; only card numbers and answers come to this laptop.</span>
              </button>
              <button class="card stack" style={{ textAlign: 'left', cursor: 'pointer' }} onClick={() => useLocal()}>
                <strong>This computer's camera</strong>
                <span class="muted small">A webcam (built-in or USB) pointed at the class.</span>
              </button>
            </div>
          </>
        )}

        {mode === 'local' && hub.engine && (
          <>
            <div class="row spread">
              <span class="muted">Check that every seat is visible. Cards the camera can read get a green outline.</span>
              {cams.length > 1 && (
                <select aria-label="Camera" value={hub.engine.deviceId} onChange={(e) => useLocal((e.target as HTMLSelectElement).value)}>
                  {cams.map((c, i) => (
                    <option value={c.deviceId}>{c.label || `Camera ${i + 1}`}</option>
                  ))}
                </select>
              )}
            </div>
            <CameraPreview engine={hub.engine} />
          </>
        )}

        {mode === 'phone' && !live && offer && (
          <div class="stack">
            <div class="row" style={{ alignItems: 'flex-start', gap: '1.25rem' }}>
              <QrImage text={pairUrl} size={300} label="Pairing code for the camera" />
              <ol class="grow" style={{ margin: 0, paddingLeft: '1.2rem' }}>
                <li>
                  On the phone or iPad, open the <strong>Camera app</strong> and point it at this code. Tap the link that appears.
                </li>
                <li>Tap <strong>Start camera</strong> on the phone and allow camera access.</li>
                <li>
                  The phone then shows its own code. <strong>Hold the phone's screen up to this laptop's camera.</strong>
                </li>
              </ol>
            </div>
            {scanning && scanner.current && (
              <div style={{ maxWidth: '260px' }}>
                <div class="small muted">This laptop's camera, looking for the phone's code:</div>
                <CameraPreview engine={scanner.current} showOverlay={false} />
              </div>
            )}
            <details class="small">
              <summary>No camera on this laptop, or the phone can't scan?</summary>
              <p>
                Phone's code:{' '}
                <input style={{ width: '100%' }} placeholder="Paste or type the code the phone shows" value={manual} onInput={(e) => setManual((e.target as HTMLInputElement).value)} />
              </p>
              <button class="btn small" onClick={() => finish(manual)}>
                Connect
              </button>
              <p>Laptop's code for the phone (paste it under "Can't scan the code?" on the phone):</p>
              <code style={{ wordBreak: 'break-all' }}>{offer}</code>
              <p class="muted">
                Both devices must be on the same Wi-Fi network. If your school network blocks devices from talking to each other, turn on the
                phone's Personal Hotspot and join it from this laptop.
              </p>
            </details>
          </div>
        )}

        {mode === 'phone' && live && (
          <div class="notice good">
            Phone camera connected{hub.remoteLabel ? ` (${hub.remoteLabel})` : ''}. {hub.visible} card{hub.visible === 1 ? '' : 's'} in view right now.
          </div>
        )}
        {mode === 'phone' && hub.status === 'lost' && (
          <div class="notice bad">
            The phone disconnected. <button class="btn small" onClick={pairPhone}>Pair again</button>
          </div>
        )}

        {mode !== 'choose' && (
          <div class="row spread">
            <button
              class="btn danger"
              onClick={() => {
                hub.disconnect();
                scanner.current?.destroy();
                setMode('choose');
                setOffer('');
              }}
            >
              Disconnect
            </button>
            <button class="btn primary" onClick={props.onClose}>
              Done
            </button>
          </div>
        )}
      </div>
    </Modal>
  );
}
