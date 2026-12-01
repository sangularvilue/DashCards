import { useEffect, useState } from 'preact/hooks';
import {
  backupFolderState,
  chooseBackupFolder,
  downloadBackup,
  folderBackupSupported,
  hasPassphrase,
  lastBackupAt,
  reconnectBackupFolder,
  restoreBackup,
  setPassphrase,
  type FolderState,
} from '../../backup';
import { replaceAll } from '../../store';
import { fmtDate } from '../common';

export function SettingsView() {
  const [hasPass, setHasPass] = useState<boolean | null>(null);
  const [folder, setFolder] = useState<FolderState>('none');
  const [last, setLast] = useState<number | null>(null);
  const [p1, setP1] = useState('');
  const [p2, setP2] = useState('');
  const [msg, setMsg] = useState<{ kind: 'good' | 'bad'; text: string } | null>(null);
  const [file, setFile] = useState<File | null>(null);
  const [rp, setRp] = useState('');

  const refresh = async () => {
    setHasPass(await hasPassphrase());
    setFolder(folderBackupSupported ? await backupFolderState() : 'none');
    setLast(await lastBackupAt());
  };
  useEffect(() => void refresh(), []);

  const run = async (f: () => Promise<unknown>, ok: string) => {
    setMsg(null);
    try {
      await f();
      setMsg({ kind: 'good', text: ok });
    } catch (e) {
      if ((e as Error).name !== 'AbortError') setMsg({ kind: 'bad', text: (e as Error).message });
    }
    await refresh();
  };

  return (
    <div class="stack" style={{ maxWidth: '760px' }}>
      {msg && <div class={`notice ${msg.kind}`}>{msg.text}</div>}
      <div class="card stack">
        <h1>Backups</h1>
        <p class="muted">
          Your classes, questions and results live only in this browser on this computer. Back them up so a lost or wiped laptop doesn't
          lose them. Backups are encrypted with a passphrase you choose; nobody, including us, can open them without it.
        </p>
        <p class="small">{last ? `Last backup: ${fmtDate(last)}` : 'No backup made yet.'}</p>

        <h2>1. Passphrase</h2>
        {hasPass && <p class="small">A passphrase is set. You'll need it to restore a backup on another computer.</p>}
        <div class="row" style={{ alignItems: 'flex-end' }}>
          <label class="field">
            {hasPass ? 'New passphrase' : 'Passphrase'}
            <input type="password" value={p1} onInput={(e) => setP1((e.target as HTMLInputElement).value)} autocomplete="new-password" />
          </label>
          <label class="field">
            Type it again
            <input type="password" value={p2} onInput={(e) => setP2((e.target as HTMLInputElement).value)} autocomplete="new-password" />
          </label>
          <button
            class="btn"
            disabled={!p1}
            onClick={() =>
              run(async () => {
                if (p1 !== p2) throw new Error("The two passphrases don't match.");
                await setPassphrase(p1);
                setP1('');
                setP2('');
              }, 'Passphrase saved. Write it down somewhere safe.')
            }
          >
            Save passphrase
          </button>
        </div>

        <h2>2. Where to back up</h2>
        {folderBackupSupported ? (
          <>
            <p class="small muted">Pick a folder (for example one your computer already syncs, like Google Drive or OneDrive). A backup is saved there automatically after every change.</p>
            <div class="row">
              <button class="btn" disabled={!hasPass} onClick={() => run(chooseBackupFolder, 'Backup folder chosen and first backup saved.')}>
                {folder === 'none' ? 'Choose backup folder' : 'Change folder'}
              </button>
              {folder === 'ready' && <span class="small">✓ Automatic backups on</span>}
              {folder === 'needs-permission' && (
                <button class="btn primary" onClick={() => run(reconnectBackupFolder, 'Automatic backups are back on.')}>
                  Allow backups again (the browser asks after a restart)
                </button>
              )}
            </div>
          </>
        ) : (
          <p class="small muted">This browser can't save to a folder automatically (Chrome and Edge can). Use "Download a backup now" regularly instead.</p>
        )}
        <div>
          <button class="btn" disabled={!hasPass} onClick={() => run(downloadBackup, 'Backup downloaded.')}>
            Download a backup now
          </button>
        </div>

        <h2>Restore</h2>
        <p class="small muted">Replaces everything in this browser with the backup.</p>
        <div class="row" style={{ alignItems: 'flex-end' }}>
          <input type="file" accept=".json,application/json" onChange={(e) => setFile((e.target as HTMLInputElement).files?.[0] ?? null)} />
          <label class="field">
            Backup passphrase
            <input type="password" value={rp} onInput={(e) => setRp((e.target as HTMLInputElement).value)} />
          </label>
          <button
            class="btn"
            disabled={!file || !rp}
            onClick={() =>
              run(async () => {
                if (!confirm('Replace all data in this browser with the backup?')) throw Object.assign(new Error(''), { name: 'AbortError' });
                await restoreBackup(await file!.text(), rp);
                setRp('');
              }, 'Backup restored.')
            }
          >
            Restore
          </button>
        </div>
      </div>

      <div class="card stack">
        <h2>Privacy</h2>
        <ul class="small" style={{ margin: 0 }}>
          <li>No accounts, no tracking, no servers. This page talks only to your own camera device.</li>
          <li>The camera device reads cards and sends only card numbers and answers. Video never leaves it, and it never looks for faces.</li>
          <li>The projector view never shows who has or hasn't answered.</li>
        </ul>
        <p class="small muted" style={{ margin: 0 }}>
          DashCards is free software under the GNU AGPL-3.0. <a href="https://github.com/sangularvilue/DashCards">Source code</a>
        </p>
      </div>

      <div class="card stack">
        <h2>Delete everything</h2>
        <p class="small muted">Removes all classes, questions and history from this browser. Backups you saved are not touched.</p>
        <div>
          <button
            class="btn danger"
            onClick={() =>
              confirm('Delete ALL classes, questions and history from this browser?') &&
              run(() => replaceAll({ classes: [], sets: [], sessions: [] }), 'All data deleted from this browser.')
            }
          >
            Delete all data
          </button>
        </div>
      </div>
    </div>
  );
}
