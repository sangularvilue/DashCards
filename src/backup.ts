// Encrypted backups. The key is derived from a passphrase the teacher chooses
// and stored in this browser as a non-extractable key, so automatic backups
// don't need the passphrase again. Restoring on another computer does.
import { db } from './db';
import { getData, onDataChanged, replaceAll } from './store';
import type { AppData } from './model';

const ITERATIONS = 310_000;
const enc = new TextEncoder();
const dec = new TextDecoder();

interface KeyRecord {
  salt: string;
  key: CryptoKey;
}

interface BackupFile {
  format: 'dashcards-backup';
  version: 1;
  kdf: { name: 'PBKDF2'; hash: 'SHA-256'; iterations: number; salt: string };
  iv: string;
  data: string;
}

function b64(bytes: Uint8Array): string {
  let s = '';
  for (let i = 0; i < bytes.length; i++) s += String.fromCharCode(bytes[i]);
  return btoa(s);
}

function unb64(s: string): Uint8Array<ArrayBuffer> {
  const bin = atob(s);
  const a = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) a[i] = bin.charCodeAt(i);
  return a;
}

async function deriveKey(pass: string, salt: Uint8Array<ArrayBuffer>, iterations = ITERATIONS): Promise<CryptoKey> {
  const base = await crypto.subtle.importKey('raw', enc.encode(pass), 'PBKDF2', false, ['deriveKey']);
  return crypto.subtle.deriveKey(
    { name: 'PBKDF2', salt, iterations, hash: 'SHA-256' },
    base,
    { name: 'AES-GCM', length: 256 },
    false,
    ['encrypt', 'decrypt'],
  );
}

export async function setPassphrase(pass: string): Promise<void> {
  if (pass.length < 8) throw new Error('Use at least 8 characters.');
  const salt = crypto.getRandomValues(new Uint8Array(16));
  const key = await deriveKey(pass, salt);
  await db.setMeta('backupKey', { salt: b64(salt), key } satisfies KeyRecord);
}

export async function hasPassphrase(): Promise<boolean> {
  return !!(await db.getMeta<KeyRecord>('backupKey'));
}

export async function makeBackupBlob(): Promise<Blob> {
  const rec = await db.getMeta<KeyRecord>('backupKey');
  if (!rec) throw new Error('Set a backup passphrase first.');
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const plain = enc.encode(JSON.stringify({ app: 'dashcards', savedAt: Date.now(), data: getData() }));
  const ct = new Uint8Array(await crypto.subtle.encrypt({ name: 'AES-GCM', iv }, rec.key, plain));
  const file: BackupFile = {
    format: 'dashcards-backup',
    version: 1,
    kdf: { name: 'PBKDF2', hash: 'SHA-256', iterations: ITERATIONS, salt: rec.salt },
    iv: b64(iv),
    data: b64(ct),
  };
  return new Blob([JSON.stringify(file)], { type: 'application/json' });
}

export function backupFileName(): string {
  const d = new Date();
  const pad = (n: number) => String(n).padStart(2, '0');
  return `dashcards-backup-${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}.json`;
}

export async function downloadBackup(): Promise<void> {
  const blob = await makeBackupBlob();
  const a = document.createElement('a');
  a.href = URL.createObjectURL(blob);
  a.download = backupFileName();
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 5000);
  await db.setMeta('lastBackupAt', Date.now());
}

export async function readBackup(text: string, pass: string): Promise<AppData> {
  let file: BackupFile;
  try {
    file = JSON.parse(text);
  } catch {
    throw new Error("That file isn't a DashCards backup.");
  }
  if (file.format !== 'dashcards-backup') throw new Error("That file isn't a DashCards backup.");
  const key = await deriveKey(pass, unb64(file.kdf.salt), file.kdf.iterations);
  let plain: ArrayBuffer;
  try {
    plain = await crypto.subtle.decrypt({ name: 'AES-GCM', iv: unb64(file.iv) }, key, unb64(file.data));
  } catch {
    throw new Error('Wrong passphrase, or the file is damaged.');
  }
  const parsed = JSON.parse(dec.decode(plain));
  return parsed.data as AppData;
}

export async function restoreBackup(text: string, pass: string): Promise<void> {
  const data = await readBackup(text, pass);
  await replaceAll(data);
  // Keep backing up with the passphrase that protected this file.
  await setPassphrase(pass);
}

// ---- Automatic backups to a folder (Chrome, Edge and other Chromium browsers) ----

type DirHandle = FileSystemDirectoryHandle & {
  queryPermission(o: { mode: 'readwrite' }): Promise<PermissionState>;
  requestPermission(o: { mode: 'readwrite' }): Promise<PermissionState>;
};

export const folderBackupSupported = typeof window !== 'undefined' && 'showDirectoryPicker' in window;

export async function chooseBackupFolder(): Promise<void> {
  const pick = (window as unknown as { showDirectoryPicker(o: object): Promise<DirHandle> }).showDirectoryPicker;
  const dir = await pick({ mode: 'readwrite', id: 'dashcards-backup' });
  await db.setMeta('backupDir', dir);
  await backupToFolder();
}

export type FolderState = 'none' | 'ready' | 'needs-permission';

export async function backupFolderState(): Promise<FolderState> {
  const dir = await db.getMeta<DirHandle>('backupDir');
  if (!dir) return 'none';
  return (await dir.queryPermission({ mode: 'readwrite' })) === 'granted' ? 'ready' : 'needs-permission';
}

/** Browsers ask again after a restart; this must run from a click. */
export async function reconnectBackupFolder(): Promise<boolean> {
  const dir = await db.getMeta<DirHandle>('backupDir');
  if (!dir) return false;
  const ok = (await dir.requestPermission({ mode: 'readwrite' })) === 'granted';
  if (ok) await backupToFolder();
  return ok;
}

export async function backupToFolder(): Promise<boolean> {
  if (!(await hasPassphrase())) return false;
  const dir = await db.getMeta<DirHandle>('backupDir');
  if (!dir || (await dir.queryPermission({ mode: 'readwrite' })) !== 'granted') return false;
  const blob = await makeBackupBlob();
  const fh = await dir.getFileHandle(backupFileName(), { create: true });
  const w = await fh.createWritable();
  await w.write(blob);
  await w.close();
  await db.setMeta('lastBackupAt', Date.now());
  return true;
}

export async function lastBackupAt(): Promise<number | null> {
  return (await db.getMeta<number>('lastBackupAt')) ?? null;
}

let started = false;
export function startAutoBackup(): void {
  if (started || !folderBackupSupported) return;
  started = true;
  let timer: ReturnType<typeof setTimeout> | undefined;
  onDataChanged(() => {
    clearTimeout(timer);
    timer = setTimeout(() => void backupToFolder().catch(() => undefined), 5000);
  });
}
