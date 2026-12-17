#!/usr/bin/env node
// Derleme çıktısını (dist/) siler; ek bağımlılık (rimraf) gerektirmez.
import { rmSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const packageRoot = resolve(dirname(fileURLToPath(import.meta.url)), '..');
rmSync(join(packageRoot, 'dist'), { recursive: true, force: true });
