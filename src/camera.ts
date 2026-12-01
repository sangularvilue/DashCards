// Grabs camera frames and sends them to the detection worker.
import type { Detection } from './detector/detect';

export interface CardFrame {
  /** performance.now() when the frame was captured. */
  t: number;
  dets: Detection[];
  ms: number;
  /** Size the frame was processed at (corner coordinates use this). */
  w: number;
  h: number;
}

export type EngineMode = 'cards' | 'qr' | 'paused';

export class CameraEngine {
  readonly video: HTMLVideoElement;
  stream: MediaStream | null = null;
  mode: EngineMode = 'cards';
  /** True while a question is open: process frames as fast as possible. */
  active = true;
  /** Card numbers to look for (the class roster); null = all cards. */
  allowed: number[] | null = null;
  /** Largest side processed, in pixels. Bigger reads farther but is slower. */
  maxSide = 2560;
  last: CardFrame | null = null;
  fps = 0;
  onFrame: (f: CardFrame) => void = () => undefined;
  onQr: (text: string) => void = () => undefined;

  private worker: Worker;
  private canvas = document.createElement('canvas');
  private ctx: CanvasRenderingContext2D;
  private busy = false;
  private running = false;
  private timer: ReturnType<typeof setTimeout> | undefined;
  private captureAt = 0;
  private prevDone = 0;

  constructor() {
    const v = document.createElement('video');
    v.muted = true;
    v.playsInline = true;
    v.autoplay = true;
    v.setAttribute('playsinline', '');
    this.video = v;
    this.worker = new Worker(new URL('./detector/worker.ts', import.meta.url), { type: 'module' });
    this.worker.onmessage = (e) => this.handle(e.data);
    this.ctx = this.canvas.getContext('2d', { willReadFrequently: true })!;
  }

  static async listCameras(): Promise<MediaDeviceInfo[]> {
    if (!navigator.mediaDevices?.enumerateDevices) return [];
    return (await navigator.mediaDevices.enumerateDevices()).filter((d) => d.kind === 'videoinput');
  }

  async start(opts: { deviceId?: string; facing?: 'user' | 'environment' } = {}): Promise<void> {
    this.stopStream();
    if (!navigator.mediaDevices?.getUserMedia) {
      throw new Error('This browser can only use the camera on a secure (https) page.');
    }
    const video: MediaTrackConstraints = { width: { ideal: 3840 }, height: { ideal: 2160 }, frameRate: { ideal: 30 } };
    if (opts.deviceId) video.deviceId = { exact: opts.deviceId };
    else if (opts.facing) video.facingMode = { ideal: opts.facing };
    this.stream = await navigator.mediaDevices.getUserMedia({ video, audio: false });
    this.video.srcObject = this.stream;
    await this.video.play().catch(() => undefined);
    this.running = true;
    this.schedule(0);
  }

  get deviceId(): string | undefined {
    return this.stream?.getVideoTracks()[0]?.getSettings().deviceId;
  }

  get label(): string {
    return this.stream?.getVideoTracks()[0]?.label ?? '';
  }

  private stopStream() {
    this.running = false;
    clearTimeout(this.timer);
    this.stream?.getTracks().forEach((t) => t.stop());
    this.stream = null;
    this.video.srcObject = null;
    this.busy = false;
  }

  stop(): void {
    this.stopStream();
  }

  destroy(): void {
    this.stopStream();
    this.worker.terminate();
  }

  private schedule(ms: number) {
    clearTimeout(this.timer);
    this.timer = setTimeout(() => this.tick(), ms);
  }

  private tick() {
    if (!this.running) return;
    const v = this.video;
    if (this.busy || this.mode === 'paused' || v.readyState < 2 || !v.videoWidth) {
      this.schedule(60);
      return;
    }
    const cap = this.mode === 'qr' ? 1280 : this.maxSide;
    const scale = Math.min(1, cap / Math.max(v.videoWidth, v.videoHeight));
    const w = Math.round(v.videoWidth * scale);
    const h = Math.round(v.videoHeight * scale);
    if (this.canvas.width !== w || this.canvas.height !== h) {
      this.canvas.width = w;
      this.canvas.height = h;
    }
    this.ctx.drawImage(v, 0, 0, w, h);
    const img = this.ctx.getImageData(0, 0, w, h);
    this.busy = true;
    this.captureAt = performance.now();
    const buf = img.data.buffer;
    this.worker.postMessage({ kind: this.mode === 'qr' ? 'qr' : 'cards', id: 0, buf, w, h, allowed: this.allowed }, [buf]);
  }

  private handle(m: { kind: 'cards' | 'qr'; dets?: Detection[]; text?: string | null; ms: number; w?: number; h?: number }) {
    this.busy = false;
    const now = performance.now();
    if (this.prevDone) {
      const inst = 1000 / Math.max(1, now - this.prevDone);
      this.fps = this.fps ? this.fps * 0.8 + inst * 0.2 : inst;
    }
    this.prevDone = now;
    if (m.kind === 'cards' && this.mode === 'cards') {
      const f: CardFrame = { t: this.captureAt, dets: m.dets ?? [], ms: m.ms, w: m.w!, h: m.h! };
      this.last = f;
      this.onFrame(f);
    } else if (m.kind === 'qr' && m.text) {
      this.onQr(m.text);
    }
    if (!this.running) return;
    const interval = this.mode === 'qr' ? 150 : this.active ? 50 : 400;
    this.schedule(Math.max(0, interval - (now - this.captureAt)));
  }
}
