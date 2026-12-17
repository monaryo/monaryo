#!/usr/bin/env node
// Yerel Monaryo SDK kaynaklarını (sdks/swift ve sdks/android) Unity paketine aynalar.
//
// Neden kopya? UPM paketi git adresinden kurulduğunda paket klasörü dışındaki kaynaklara erişilemez; Xcode
// (UnityFramework) ve Gradle (MonaryoBridge.androidlib) kaynakları paketin içinde bulmalıdır. Tek doğruluk
// kaynağı sdks/swift ve sdks/android olarak kalır; buradaki aynalar değiştirilmeden kopyalanır ve pakette
// yayımlanır. Unity'nin ürettiği .meta dosyaları korunur (GUID'ler değişmez); kaynakta artık olmayan
// dosyalar .meta'larıyla birlikte silinir. `--check` aynaların kaynakla birebir aynı olduğunu SHA-256
// özetiyle doğrular; fark varsa sıfır olmayan çıkış koduyla biter.
//
// Android'de Kotlin kaynaklarının yanında SDK'nın kaynak dosyaları (res: modal sunum teması) ve manifesti
// (MonaryoPresentationActivity, INTERNET izni) da aynalanır; .androidlib modülü bunları vendor/ altından derler.
//
// Kullanım: node "Tools~/sync-native-sources.mjs" [--check]
import { createHash } from 'node:crypto';
import { cpSync, existsSync, mkdirSync, readFileSync, readdirSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { dirname, join, relative, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const packageRoot = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const sdksRoot = resolve(packageRoot, '..');
const androidVendor = join(packageRoot, 'Plugins', 'Android', 'MonaryoBridge.androidlib', 'vendor');

const MIRRORS = [
  {
    name: 'MonaryoSwift',
    source: join(sdksRoot, 'swift', 'Sources', 'MonaryoSwift'),
    target: join(packageRoot, 'Plugins', 'iOS', 'MonaryoSwift'),
    extensions: ['.swift', '.xcprivacy'],
  },
  {
    name: 'com.monaryo (Kotlin)',
    source: join(sdksRoot, 'android', 'monaryo', 'src', 'main', 'kotlin'),
    target: join(androidVendor, 'kotlin'),
    extensions: ['.kt'],
  },
  {
    name: 'com.monaryo (res)',
    source: join(sdksRoot, 'android', 'monaryo', 'src', 'main', 'res'),
    target: join(androidVendor, 'res'),
    extensions: ['.xml'],
    // Kaynak birleştirici res/ altında yalnız kaynak klasörleri bekler; özet dosyası klasörün yanına yazılır.
    manifestPath: join(androidVendor, '.monaryo-mirror-res.json'),
  },
  {
    name: 'com.monaryo (AndroidManifest)',
    source: join(sdksRoot, 'android', 'monaryo', 'src', 'main'),
    target: join(androidVendor, 'manifest'),
    extensions: ['AndroidManifest.xml'],
    topLevelOnly: true,
  },
  // İsteğe bağlı Amazon Appstore desteği; yalnız uygulama `monaryoAmazon=true` verirse derlenir.
  {
    name: 'com.monaryo.amazon (Kotlin)',
    source: join(sdksRoot, 'android', 'monaryo-amazon', 'src', 'main', 'kotlin'),
    target: join(androidVendor, 'amazon', 'kotlin'),
    extensions: ['.kt'],
  },
  {
    name: 'com.monaryo.amazon (AndroidManifest)',
    source: join(sdksRoot, 'android', 'monaryo-amazon', 'src', 'main'),
    target: join(androidVendor, 'amazon', 'manifest'),
    extensions: ['AndroidManifest.xml'],
    topLevelOnly: true,
  },
  {
    name: 'com.monaryo.amazon (ProGuard)',
    source: join(sdksRoot, 'android', 'monaryo-amazon'),
    target: join(androidVendor, 'amazon', 'proguard'),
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

/** Hedefte kaynağa karşılığı olmayan dosyaları, .meta'larını ve boşalan klasörleri siler. */
function prune(mirror, keep) {
  const keepSet = new Set(keep);
  const walk = (dir) => {
    for (const entry of readdirSync(dir)) {
      const full = join(dir, entry);
      const rel = relative(mirror.target, full);
      if (statSync(full).isDirectory()) {
        walk(full);
        const remaining = readdirSync(full).filter((name) => name !== `${entry}.meta`);
        if (remaining.length === 0) {
          rmSync(full, { recursive: true, force: true });
          rmSync(`${full}.meta`, { force: true });
        }
      } else if (mirror.extensions.some((ext) => entry.endsWith(ext)) && !keepSet.has(rel)) {
        rmSync(full, { force: true });
        rmSync(`${full}.meta`, { force: true });
      } else if (entry.endsWith('.meta')) {
        const owner = full.slice(0, -'.meta'.length);
        if (!existsSync(owner)) rmSync(full, { force: true });
      }
    }
  };
  if (existsSync(mirror.target)) walk(mirror.target);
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
