// Pairs the camera device with the teacher's laptop over the local network,
// with no server: the laptop shows a QR code (its connection offer), the phone
// scans it and shows a QR code back (its answer), and the laptop's webcam reads
// that. Only card numbers and answers ever travel over the link.

const PREFIX = 'DC1';

interface Parts {
  type: 'offer' | 'answer';
  ufrag: string;
  pwd: string;
  fp: string;
  setup: string;
  mid: string;
  cands: [string, string, string][];
}

function hexToB64url(hex: string): string {
  const bytes = hex.split(':').map((h) => parseInt(h, 16));
  let s = '';
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

function b64urlToHex(s: string): string {
  const bin = atob(s.replace(/-/g, '+').replace(/_/g, '/'));
  const out: string[] = [];
  for (let i = 0; i < bin.length; i++) out.push(bin.charCodeAt(i).toString(16).toUpperCase().padStart(2, '0'));
  return out.join(':');
}

export function encodeDescription(desc: RTCSessionDescriptionInit): string {
  const sdp = desc.sdp ?? '';
  const get = (re: RegExp) => sdp.match(re)?.[1] ?? '';
  const ufrag = get(/a=ice-ufrag:(\S+)/);
  const pwd = get(/a=ice-pwd:(\S+)/);
  const fpHex = get(/a=fingerprint:sha-256 (\S+)/i);
  const setup = get(/a=setup:(\S+)/);
  const mid = get(/a=mid:(\S+)/) || '0';
  if (!ufrag || !pwd || !fpHex) throw new Error('Unexpected connection description.');
  const cands: string[] = [];
  const re = /a=candidate:\S+ (\d+) (\S+) \d+ (\S+) (\d+) typ (\S+)/g;
  let m: RegExpExecArray | null;
  while ((m = re.exec(sdp))) {
    if (m[1] !== '1' || m[2].toLowerCase() !== 'udp') continue;
    cands.push(`${m[3]},${m[4]},${m[5]}`);
  }
  const s = { actpass: 'x', active: 'a', passive: 'p' }[setup] ?? 'x';
  return [PREFIX, desc.type === 'offer' ? 'o' : 'a', ufrag, pwd, hexToB64url(fpHex), s, mid, cands.join(';')].join('|');
}

export function decodeDescription(code: string): RTCSessionDescriptionInit {
  const parts = code.trim().split('|');
  if (parts.length < 8 || parts[0] !== PREFIX) throw new Error("That isn't a DashCards pairing code.");
  const p: Parts = {
    type: parts[1] === 'o' ? 'offer' : 'answer',
    ufrag: parts[2],
    pwd: parts[3],
    fp: b64urlToHex(parts[4]),
    setup: { x: 'actpass', a: 'active', p: 'passive' }[parts[5]] ?? 'actpass',
    mid: parts[6],
    cands: parts[7] ? parts[7].split(';').map((c) => c.split(',') as [string, string, string]) : [],
  };
  const lines = [
    'v=0',
    'o=- 4611731400430051336 2 IN IP4 127.0.0.1',
    's=-',
    't=0 0',
    `a=group:BUNDLE ${p.mid}`,
    'a=msid-semantic: WMS',
    'm=application 9 UDP/DTLS/SCTP webrtc-datachannel',
    'c=IN IP4 0.0.0.0',
    ...p.cands.map(([ip, port, typ], i) => `a=candidate:${i + 1} 1 udp ${2122260223 - i} ${ip} ${port} typ ${typ} generation 0`),
    'a=end-of-candidates',
    `a=ice-ufrag:${p.ufrag}`,
    `a=ice-pwd:${p.pwd}`,
    `a=fingerprint:sha-256 ${p.fp}`,
    `a=setup:${p.setup}`,
    `a=mid:${p.mid}`,
    'a=sctp-port:5000',
    'a=max-message-size:262144',
  ];
  return { type: p.type, sdp: lines.join('\r\n') + '\r\n' };
}

export function isOfferCode(code: string): boolean {
  return code.startsWith(`${PREFIX}|o|`);
}
export function isAnswerCode(code: string): boolean {
  return code.startsWith(`${PREFIX}|a|`);
}

function gathered(pc: RTCPeerConnection, timeoutMs = 3000): Promise<void> {
  return new Promise((resolve) => {
    if (pc.iceGatheringState === 'complete') return resolve();
    const done = () => {
      if (pc.iceGatheringState === 'complete') resolve();
    };
    pc.addEventListener('icegatheringstatechange', done);
    setTimeout(resolve, timeoutMs);
  });
}

export type LinkState = 'waiting' | 'connecting' | 'open' | 'closed';

/** One end of the camera link: JSON messages over a WebRTC data channel. */
export class PeerLink {
  pc: RTCPeerConnection;
  channel: RTCDataChannel | null = null;
  state: LinkState = 'waiting';
  onMessage: (msg: unknown) => void = () => undefined;
  onState: (s: LinkState) => void = () => undefined;

  constructor() {
    this.pc = new RTCPeerConnection({ iceServers: [] });
    this.pc.addEventListener('connectionstatechange', () => {
      const s = this.pc.connectionState;
      if (s === 'failed' || s === 'closed' || s === 'disconnected') this.setState('closed');
      else if (s === 'connecting') this.setState('connecting');
    });
  }

  private setState(s: LinkState) {
    if (this.state === s) return;
    this.state = s;
    this.onState(s);
  }

  private attach(ch: RTCDataChannel) {
    this.channel = ch;
    ch.onopen = () => this.setState('open');
    ch.onclose = () => this.setState('closed');
    ch.onmessage = (e) => {
      try {
        this.onMessage(JSON.parse(String(e.data)));
      } catch {
        /* ignore malformed */
      }
    };
    if (ch.readyState === 'open') this.setState('open');
  }

  /** Laptop side: make the offer to show as a QR code. */
  async createOffer(): Promise<string> {
    this.attach(this.pc.createDataChannel('cards', { ordered: true }));
    await this.pc.setLocalDescription(await this.pc.createOffer());
    await gathered(this.pc);
    return encodeDescription(this.pc.localDescription!);
  }

  /** Laptop side: finish with the phone's answer code. */
  async acceptAnswer(code: string): Promise<void> {
    if (!isAnswerCode(code)) throw new Error("That isn't the camera's answer code.");
    this.setState('connecting');
    await this.pc.setRemoteDescription(decodeDescription(code));
  }

  /** Camera side: answer the laptop's offer; returns the code to show back. */
  async answerOffer(code: string): Promise<string> {
    if (!isOfferCode(code)) throw new Error("That isn't the laptop's pairing code.");
    this.pc.addEventListener('datachannel', (e) => this.attach(e.channel));
    await this.pc.setRemoteDescription(decodeDescription(code));
    await this.pc.setLocalDescription(await this.pc.createAnswer());
    await gathered(this.pc);
    return encodeDescription(this.pc.localDescription!);
  }

  send(msg: unknown): boolean {
    if (this.channel?.readyState !== 'open') return false;
    this.channel.send(JSON.stringify(msg));
    return true;
  }

  close() {
    this.channel?.close();
    this.pc.close();
    this.setState('closed');
  }
}

// ---- Messages over the link ----

/** Camera -> laptop: what one processed frame saw. [card, answer, errors] */
export interface ReadsMsg {
  type: 'reads';
  reads: [number, number, number][];
  w: number;
  h: number;
  ms: number;
}
export interface HelloMsg {
  type: 'hello';
  label: string;
}
/** Laptop -> camera: whether a question is open (the camera slows down otherwise). */
export interface ModeMsg {
  type: 'mode';
  active: boolean;
  /** Card numbers on the class roster (only these are matched); null = all. */
  allowed: number[] | null;
}
export type LinkMsg = ReadsMsg | HelloMsg | ModeMsg;
