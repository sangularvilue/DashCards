// Runs card detection (and QR reading for pairing) off the main thread.
import jsQR from 'jsqr';
import { detect, rgbaToGray } from './detect';

export type WorkerRequest =
  | { kind: 'cards'; id: number; buf: ArrayBuffer; w: number; h: number; allowed?: number[] | null }
  | { kind: 'qr'; id: number; buf: ArrayBuffer; w: number; h: number };

const ctx = self as unknown as { onmessage: (e: MessageEvent<WorkerRequest>) => void; postMessage(m: unknown, t?: Transferable[]): void };

ctx.onmessage = (e) => {
  const req = e.data;
  const t0 = performance.now();
  const px = new Uint8ClampedArray(req.buf);
  if (req.kind === 'cards') {
    const gray = rgbaToGray(px, req.w, req.h);
    const dets = detect(gray, req.w, req.h, { allowed: req.allowed ? new Set(req.allowed) : null });
    ctx.postMessage({ kind: 'cards', id: req.id, dets, ms: performance.now() - t0, w: req.w, h: req.h, buf: req.buf }, [req.buf]);
  } else {
    const code = jsQR(px, req.w, req.h, { inversionAttempts: 'dontInvert' });
    ctx.postMessage({ kind: 'qr', id: req.id, text: code?.data ?? null, ms: performance.now() - t0, buf: req.buf }, [req.buf]);
  }
};
