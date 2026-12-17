// Derleme çıktısını temizler; platformdan bağımsız çalışır.
import { rmSync } from 'node:fs';

rmSync(new URL('../dist', import.meta.url), { recursive: true, force: true });
