#!/usr/bin/env node
// Amazon Appstore köprüsünün Kotlin kaynaklarını sdks/android'den bu pakete aynalar. Tek doğruluk kaynağı sdks/android'dir;
// vendor/ altındaki dosyalar elle değiştirilmez. `--check` aynaların kaynakla birebir aynı olduğunu doğrular.
//
// Kullanım: node tool/sync-native-sources.mjs [--check]
import { createHash } from 'node:crypto';
import { cpSync, existsSync, mkdirSync, readFileSync, readdirSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { dirname, join, relative, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const packageRoot = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const androidSdk = resolve(packageRoot, '..', 'android');
const vendor = join(packageRoot, 'android', 'vendor');

const MIRRORS = [
  {
    name: 'com.monaryo.amazon (ortak)',
    source: join(androidSdk, 'monaryo', 'src', 'main', 'kotlin', 'com', 'monaryo', 'amazon'),
    target: join(vendor, 'core', 'com', 'monaryo', 'amazon'),
    extensions: ['.kt'],
  },
  {
    name: 'com.monaryo.amazon (Kotlin)',
    source: join(androidSdk, 'monaryo-amazon', 'src', 'main', 'kotlin'),
    target: join(vendor, 'amazon', 'kotlin'),
    extensions: ['.kt'],
  },
  {
    name: 'com.monaryo.amazon (AndroidManifest)',
    source: join(androidSdk, 'monaryo-amazon', 'src', 'main'),
    target: join(vendor, 'amazon', 'manifest'),
    extensions: ['AndroidManifest.xml'],
    topLevelOnly: true,
  },
  {
    name: 'com.monaryo.amazon (ProGuard)',
    source: join(androidSdk, 'monaryo-amazon'),
    target: join(vendor, 'amazon', 'proguard'),
    extensions: ['consumer-rules.pro'],
    topLevelOnly: true,
  },
];

const MANIFEST_NAME = '.monaryo-mirror.json';

function listFiles(root, extensions, topLevelOnly = false) {
  const result = [];
  const walk = (dir) => {
    for (const entry of readdirSync(dir).sort()) {
      const full = join(dir, entry);
      if (statSync(full).isDirectory()) {
        if (!topLevelOnly) walk(full);
      } else if (extensions.some((ext) => entry.endsWith(ext))) {
        result.push(relative(root, full));
      }
    }
  };
  if (existsSync(root)) walk(root);
  return result;
}

function digest(root, files) {
  const hash = createHash('sha256');
  for (const file of files) {
    hash.update(file);
    hash.update('\0');
    hash.update(readFileSync(join(root, file)));
    hash.update('\0');
  }
  return hash.digest('hex');
}

/** Hedefte kaynağa karşılığı olmayan dosyaları siler. */
function prune(mirror, keep) {
  for (const file of listFiles(mirror.target, mirror.extensions)) {
    if (!keep.includes(file)) rmSync(join(mirror.target, file));
  }
}

function sync(mirror) {
  const files = listFiles(mirror.source, mirror.extensions, mirror.topLevelOnly);
  if (files.length === 0) throw new Error(`${mirror.name}: kaynakta dosya bulunamadı (${mirror.source})`);
  mkdirSync(mirror.target, { recursive: true });
  prune(mirror, files);
  for (const file of files) {
    const destination = join(mirror.target, file);
    mkdirSync(dirname(destination), { recursive: true });
    cpSync(join(mirror.source, file), destination);
  }
  const manifest = { source: relative(packageRoot, mirror.source), files: files.length, sha256: digest(mirror.source, files) };
  writeFileSync(mirror.manifestPath ?? join(mirror.target, MANIFEST_NAME), `${JSON.stringify(manifest, null, 2)}\n`);
  console.log(`[monaryo] ${mirror.name}: ${files.length} dosya aynalandı.`);
}

function check(mirror) {
  if (!existsSync(mirror.target)) return `${mirror.name}: ayna yok (${relative(packageRoot, mirror.target)}).`;
  const sourceFiles = listFiles(mirror.source, mirror.extensions, mirror.topLevelOnly);
  const targetFiles = listFiles(mirror.target, mirror.extensions);
  if (JSON.stringify(sourceFiles) !== JSON.stringify(targetFiles)) return `${mirror.name}: dosya listesi kaynakla aynı değil.`;
  if (digest(mirror.source, sourceFiles) !== digest(mirror.target, targetFiles)) return `${mirror.name}: dosya içerikleri kaynakla aynı değil.`;
  return null;
}

const checkOnly = process.argv.includes('--check');
const missingSources = MIRRORS.filter((mirror) => !existsSync(mirror.source));

if (missingSources.length > 0) {
  // Paket monorepo dışında kullanılıyorsa (git adresinden kurulum) aynalar zaten pakette gelir.
  const missingTargets = MIRRORS.filter((mirror) => !existsSync(mirror.target));
  if (missingTargets.length > 0) {
    console.error(`[monaryo] Yerel SDK kaynakları ve aynaları bulunamadı: ${missingTargets.map((m) => m.name).join(', ')}`);
    process.exit(1);
  }
  console.log('[monaryo] Yerel SDK kaynakları bu çalışma kopyasında yok; paketteki aynalar kullanılır.');
  process.exit(0);
}

if (checkOnly) {
  const problems = MIRRORS.map(check).filter(Boolean);
  if (problems.length > 0) {
    for (const problem of problems) console.error(`[monaryo] ${problem}`);
    process.exit(1);
  }
  console.log('[monaryo] Yerel SDK aynaları kaynakla birebir aynı.');
} else {
  MIRRORS.forEach(sync);
}
