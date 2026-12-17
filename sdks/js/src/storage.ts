/**
 * Kalıcı depolama soyutlaması. Senkron (`localStorage`) ve asenkron
 * (ör. React Native `AsyncStorage`) uygulamaların ikisi de desteklenir.
 */
export interface MonaryoStorage {
  getItem(key: string): string | null | Promise<string | null>;
  setItem(key: string, value: string): void | Promise<void>;
  removeItem(key: string): void | Promise<void>;
}

/** Süreç belleğinde tutulan depolama; sayfa yenilenince silinir. */
export class MemoryStorage implements MonaryoStorage {
  private readonly items = new Map<string, string>();

  getItem(key: string): string | null {
    return this.items.get(key) ?? null;
  }

  setItem(key: string, value: string): void {
    this.items.set(key, value);
  }

  removeItem(key: string): void {
    this.items.delete(key);
  }
}

interface WebStorageLike {
  getItem(key: string): string | null;
  setItem(key: string, value: string): void;
  removeItem(key: string): void;
}

/**
 * `localStorage` sarmalayıcısı. Kota dolması ya da gizli gezinme kısıtı gibi durumlarda
 * yazma hatası SDK akışını bozmasın diye değer bellekteki yedeğe yazılır ve oradan okunur.
 */
export class LocalStorageAdapter implements MonaryoStorage {
  private readonly fallback = new MemoryStorage();

  constructor(private readonly storage: WebStorageLike) {}

  getItem(key: string): string | null {
    const memory = this.fallback.getItem(key);
    if (memory !== null) return memory;
    try {
      return this.storage.getItem(key);
    } catch {
      return null;
    }
  }

  setItem(key: string, value: string): void {
    try {
      this.storage.setItem(key, value);
      this.fallback.removeItem(key);
    } catch {
      this.fallback.setItem(key, value);
    }
  }

  removeItem(key: string): void {
    this.fallback.removeItem(key);
    try {
      this.storage.removeItem(key);
    } catch {
      // Kalıcı kopya silinemezse bellekteki yedek zaten temizlendi; okuma kalıcı kopyaya düşer.
    }
  }
}

function probeLocalStorage(): WebStorageLike | null {
  try {
    const candidate = (globalThis as { localStorage?: WebStorageLike }).localStorage;
    if (!candidate) return null;
    const probe = '__monaryo_probe__';
    candidate.setItem(probe, probe);
    candidate.removeItem(probe);
    return candidate;
  } catch {
    return null;
  }
}

/** Varsayılan depolama: kullanılabiliyorsa `localStorage`, değilse bellek. */
export function createDefaultStorage(): MonaryoStorage {
  const local = probeLocalStorage();
  return local ? new LocalStorageAdapter(local) : new MemoryStorage();
}
