// The teacher laptop's view of "the camera": either this computer's own
// camera, or a phone/iPad paired over the local network.
import { CameraEngine } from './camera';
import { PeerLink, type LinkMsg } from './rtc';

export type HubKind = 'none' | 'local' | 'remote';

type Reads = ReadonlyArray<readonly [number, number]>;

class CameraHub {
  kind: HubKind = 'none';
  engine: CameraEngine | null = null;
  link: PeerLink | null = null;
  remoteLabel = '';
  /** Cards seen in the latest frame. */
  visible = 0;
  fps = 0;
  lastFrameAt = 0;
  private active = false;
  private allowed: number[] | null = null;
  private listeners = new Set<() => void>();
  private readers = new Set<(reads: Reads, t: number) => void>();
  private lastNotify = 0;

  subscribe(f: () => void): () => void {
    this.listeners.add(f);
    return () => void this.listeners.delete(f);
  }

  onReads(f: (reads: Reads, t: number) => void): () => void {
    this.readers.add(f);
    return () => void this.readers.delete(f);
  }

  private notify(force = false) {
    const now = performance.now();
    if (!force && now - this.lastNotify < 250) return;
    this.lastNotify = now;
    this.listeners.forEach((f) => f());
  }

  private deliver(reads: Reads, t: number) {
    const now = performance.now();
    if (this.lastFrameAt) {
      const inst = 1000 / Math.max(1, now - this.lastFrameAt);
      this.fps = this.fps ? this.fps * 0.8 + inst * 0.2 : inst;
    }
    this.lastFrameAt = now;
    this.visible = reads.length;
    this.readers.forEach((f) => f(reads, t));
    this.notify();
  }

  get status(): 'none' | 'starting' | 'live' | 'waiting' | 'lost' {
    if (this.kind === 'none') return 'none';
    if (this.kind === 'remote') {
      const s = this.link?.state;
      if (s === 'open') return 'live';
      if (s === 'closed') return 'lost';
      return 'waiting';
    }
    return this.engine?.stream ? 'live' : 'starting';
  }

  async useLocal(deviceId?: string): Promise<void> {
    this.disconnect();
    const engine = new CameraEngine();
    engine.active = this.active;
    engine.allowed = this.allowed;
    engine.onFrame = (f) => this.deliver(f.dets.map((d) => [d.card, d.answer] as const), f.t);
    this.engine = engine;
    this.kind = 'local';
    this.notify(true);
    try {
      await engine.start(deviceId ? { deviceId } : {});
    } catch (e) {
      this.disconnect();
      throw e;
    }
    this.notify(true);
  }

  /** Begin pairing a phone. Returns the offer code to show as a QR code. */
  async startPairing(): Promise<string> {
    this.disconnect();
    const link = new PeerLink();
    link.onMessage = (raw) => {
      const m = raw as LinkMsg;
      if (m.type === 'reads') this.deliver(m.reads.map((r) => [r[0], r[1]] as const), performance.now());
      else if (m.type === 'hello') {
        this.remoteLabel = m.label;
        link.send({ type: 'mode', active: this.active, allowed: this.allowed });
        this.notify(true);
      }
    };
    link.onState = () => this.notify(true);
    this.link = link;
    this.kind = 'remote';
    const code = await link.createOffer();
    this.notify(true);
    return code;
  }

  async finishPairing(answerCode: string): Promise<void> {
    if (!this.link) throw new Error('Start pairing first.');
    await this.link.acceptAnswer(answerCode);
  }

  /** Tell the camera whether a question is open (it saves battery otherwise) and which cards to look for. */
  setActive(active: boolean, allowed: number[] | null = this.allowed): void {
    this.active = active;
    this.allowed = allowed;
    if (this.engine) {
      this.engine.active = active;
      this.engine.allowed = allowed;
    }
    this.link?.send({ type: 'mode', active, allowed });
  }

  disconnect(): void {
    this.engine?.destroy();
    this.engine = null;
    this.link?.close();
    this.link = null;
    this.kind = 'none';
    this.visible = 0;
    this.fps = 0;
    this.lastFrameAt = 0;
    this.remoteLabel = '';
    this.notify(true);
  }
}

export const hub = new CameraHub();
