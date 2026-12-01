// In-memory copy of the teacher's data, written through to IndexedDB.
import { useEffect, useState } from 'preact/hooks';
import { db } from './db';
import type { AppData, ClassRoom, QuestionSet, Session } from './model';

let data: AppData = { classes: [], sets: [], sessions: [] };
const subs = new Set<() => void>();
const changeHooks = new Set<() => void>();

function emit() {
  data = { ...data };
  subs.forEach((f) => f());
  changeHooks.forEach((f) => f());
}

export async function loadStore(): Promise<void> {
  const [classes, sets, sessions] = await Promise.all([
    db.all<ClassRoom>('classes'),
    db.all<QuestionSet>('sets'),
    db.all<Session>('sessions'),
  ]);
  classes.sort((a, b) => a.createdAt - b.createdAt);
  sets.sort((a, b) => a.createdAt - b.createdAt);
  sessions.sort((a, b) => a.startedAt - b.startedAt);
  data = { classes, sets, sessions };
  subs.forEach((f) => f());
}

export function getData(): AppData {
  return data;
}

export function useData(): AppData {
  const [, set] = useState(0);
  useEffect(() => {
    const f = () => set((n) => n + 1);
    subs.add(f);
    return () => void subs.delete(f);
  }, []);
  return data;
}

/** Called after every change (used for automatic backups). */
export function onDataChanged(f: () => void): () => void {
  changeHooks.add(f);
  return () => void changeHooks.delete(f);
}

function upsert<T extends { id: string }>(list: T[], item: T): T[] {
  const i = list.findIndex((x) => x.id === item.id);
  if (i < 0) return [...list, item];
  const copy = list.slice();
  copy[i] = item;
  return copy;
}

export async function saveClass(c: ClassRoom) {
  await db.put('classes', c);
  data.classes = upsert(data.classes, c);
  emit();
}
export async function deleteClass(id: string) {
  await db.del('classes', id);
  data.classes = data.classes.filter((c) => c.id !== id);
  emit();
}
export async function saveSet(s: QuestionSet) {
  await db.put('sets', s);
  data.sets = upsert(data.sets, s);
  emit();
}
export async function deleteSet(id: string) {
  await db.del('sets', id);
  data.sets = data.sets.filter((s) => s.id !== id);
  emit();
}
export async function saveSession(s: Session) {
  await db.put('sessions', s);
  data.sessions = upsert(data.sessions, s);
  emit();
}
export async function deleteSession(id: string) {
  await db.del('sessions', id);
  data.sessions = data.sessions.filter((s) => s.id !== id);
  emit();
}

/** Replace everything (used when restoring a backup). */
export async function replaceAll(next: AppData) {
  await Promise.all([db.clear('classes'), db.clear('sets'), db.clear('sessions')]);
  for (const c of next.classes) await db.put('classes', c);
  for (const s of next.sets) await db.put('sets', s);
  for (const s of next.sessions) await db.put('sessions', s);
  await loadStore();
  emit();
}
