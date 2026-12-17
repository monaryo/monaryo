#!/usr/bin/env node
// Derleme öncesi eski `lib` çıktısını siler.
import { rmSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

rmSync(join(dirname(fileURLToPath(import.meta.url)), '..', 'lib'), { recursive: true, force: true });
