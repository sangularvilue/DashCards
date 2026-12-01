import type { ComponentChildren } from 'preact';
import { useEffect, useRef, useState } from 'preact/hooks';
import QRCode from 'qrcode';
import type { CameraEngine } from '../camera';
import { LETTERS } from '../model';

export function Modal(props: { title: string; onClose: () => void; children: ComponentChildren }) {
  useEffect(() => {
    const f = (e: KeyboardEvent) => e.key === 'Escape' && props.onClose();
    window.addEventListener('keydown', f);
    return () => window.removeEventListener('keydown', f);
  }, [props.onClose]);
  return (
    <div class="modal-back" onClick={(e) => e.target === e.currentTarget && props.onClose()}>
      <div class="modal" role="dialog" aria-modal="true" aria-label={props.title}>
        <div class="row spread" style={{ marginBottom: '0.75rem' }}>
          <h2 style={{ margin: 0 }}>{props.title}</h2>
          <button class="btn small" onClick={props.onClose} aria-label="Close">
            Close
          </button>
        </div>
        {props.children}
      </div>
    </div>
  );
}

export function QrImage(props: { text: string; size?: number; label: string }) {
  const [src, setSrc] = useState('');
  useEffect(() => {
    QRCode.toDataURL(props.text, { errorCorrectionLevel: 'L', margin: 2, width: 640 }).then(setSrc, () => setSrc(''));
  }, [props.text]);
  return (
    <div class="qr" style={{ width: `${props.size ?? 280}px`, maxWidth: '100%' }}>
      {src ? <img src={src} alt={props.label} /> : <div style={{ aspectRatio: '1' }} />}
    </div>
  );
}

/** Live camera image with outlines and letters drawn over each card it reads. */
export function CameraPreview(props: { engine: CameraEngine; showOverlay?: boolean }) {
  const host = useRef<HTMLDivElement>(null);
  const canvas = useRef<HTMLCanvasElement>(null);
  useEffect(() => {
    const el = host.current!;
    el.insertBefore(props.engine.video, el.firstChild);
    let raf = 0;
    const draw = () => {
      raf = requestAnimationFrame(draw);
      const c = canvas.current;
      const f = props.engine.last;
      if (!c) return;
      const rect = c.getBoundingClientRect();
      const dpr = window.devicePixelRatio || 1;
      if (c.width !== Math.round(rect.width * dpr)) c.width = Math.round(rect.width * dpr);
      if (c.height !== Math.round(rect.height * dpr)) c.height = Math.round(rect.height * dpr);
      const g = c.getContext('2d')!;
      g.clearRect(0, 0, c.width, c.height);
      if (!f || props.showOverlay === false || props.engine.mode !== 'cards') return;
      if (performance.now() - f.t > 1500) return;
      const sx = c.width / f.w;
      const sy = c.height / f.h;
      g.lineWidth = 3 * dpr;
      g.font = `bold ${16 * dpr}px system-ui, sans-serif`;
      for (const d of f.dets) {
        g.strokeStyle = '#3ddc84';
        g.beginPath();
        d.corners.forEach(([x, y], i) => (i ? g.lineTo(x * sx, y * sy) : g.moveTo(x * sx, y * sy)));
        g.closePath();
        g.stroke();
        const cx = (d.corners.reduce((s, p) => s + p[0], 0) / 4) * sx;
        const cy = (d.corners.reduce((s, p) => s + p[1], 0) / 4) * sy;
        const label = `${d.card} ${LETTERS[d.answer]}`;
        const tw = g.measureText(label).width;
        g.fillStyle = 'rgba(0,0,0,0.7)';
        g.fillRect(cx - tw / 2 - 4 * dpr, cy - 12 * dpr, tw + 8 * dpr, 22 * dpr);
        g.fillStyle = '#fff';
        g.textAlign = 'center';
        g.textBaseline = 'middle';
        g.fillText(label, cx, cy);
      }
    };
    draw();
    return () => {
      cancelAnimationFrame(raf);
      if (props.engine.video.parentElement === el) el.removeChild(props.engine.video);
    };
  }, [props.engine, props.showOverlay]);
  return (
    <div class="preview" ref={host}>
      <canvas ref={canvas} />
    </div>
  );
}

export function useTicker(ms: number): number {
  const [n, set] = useState(0);
  useEffect(() => {
    const t = setInterval(() => set((x) => x + 1), ms);
    return () => clearInterval(t);
  }, [ms]);
  return n;
}

export function fmtDate(ms: number): string {
  return new Date(ms).toLocaleString(undefined, { month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit' });
}

export function pct(n: number, d: number): string {
  return d ? `${Math.round((100 * n) / d)}%` : '–';
}

export function cameraErrorMessage(e: unknown): string {
  const name = (e as { name?: string })?.name;
  if (name === 'NotAllowedError') return 'Camera permission was refused. Allow camera access for this page in the browser settings, then try again.';
  if (name === 'NotFoundError' || name === 'OverconstrainedError') return 'No camera was found.';
  if (name === 'NotReadableError') return 'The camera is busy in another app. Close other apps using it and try again.';
  return (e as Error)?.message || String(e);
}
