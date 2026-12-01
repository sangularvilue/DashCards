// Minimal IndexedDB wrapper. All teacher data lives here, in this browser only.
const DB_NAME = 'dashcards';
const VERSION = 1;
export type StoreName = 'classes' | 'sets' | 'sessions' | 'meta';

let dbp: Promise<IDBDatabase> | null = null;

function open(): Promise<IDBDatabase> {
  if (dbp) return dbp;
  dbp = new Promise((resolve, reject) => {
    const req = indexedDB.open(DB_NAME, VERSION);
    req.onupgradeneeded = () => {
      const db = req.result;
      for (const s of ['classes', 'sets', 'sessions']) {
        if (!db.objectStoreNames.contains(s)) db.createObjectStore(s, { keyPath: 'id' });
      }
      if (!db.objectStoreNames.contains('meta')) db.createObjectStore('meta');
    };
    req.onsuccess = () => resolve(req.result);
    req.onerror = () => reject(req.error);
  });
  return dbp;
}

function tx<T>(store: StoreName, mode: IDBTransactionMode, fn: (s: IDBObjectStore) => IDBRequest<T> | void): Promise<T> {
  return open().then(
    (db) =>
      new Promise<T>((resolve, reject) => {
        const t = db.transaction(store, mode);
        const s = t.objectStore(store);
        const r = fn(s);
        let result: T;
        if (r) r.onsuccess = () => (result = r.result);
        t.oncomplete = () => resolve(result);
        t.onerror = () => reject(t.error);
        t.onabort = () => reject(t.error);
      }),
  );
}

export const db = {
  all<T>(store: StoreName): Promise<T[]> {
    return tx<T[]>(store, 'readonly', (s) => s.getAll() as IDBRequest<T[]>);
  },
  put<T>(store: StoreName, value: T): Promise<void> {
    return tx<void>(store, 'readwrite', (s) => {
      s.put(value);
    });
  },
  del(store: StoreName, id: string): Promise<void> {
    return tx<void>(store, 'readwrite', (s) => {
      s.delete(id);
    });
  },
  clear(store: StoreName): Promise<void> {
    return tx<void>(store, 'readwrite', (s) => {
      s.clear();
    });
  },
  getMeta<T>(key: string): Promise<T | undefined> {
    return tx<T>('meta', 'readonly', (s) => s.get(key) as IDBRequest<T>);
  },
  setMeta(key: string, value: unknown): Promise<void> {
    return tx<void>('meta', 'readwrite', (s) => {
      s.put(value, key);
    });
  },
  delMeta(key: string): Promise<void> {
    return tx<void>('meta', 'readwrite', (s) => {
      s.delete(key);
    });
  },
};
