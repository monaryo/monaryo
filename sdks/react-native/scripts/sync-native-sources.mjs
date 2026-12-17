#!/usr/bin/env node
// Yerel Monaryo SDK kaynaklarını (sdks/swift ve sdks/android) bu pakete aynalar. Android'de Kotlin
// kaynaklarının yanında modal sunum etkinliğinin (MonaryoPresentationActivity) bildirimi için
// AndroidManifest.xml ve tema kaynakları (res/values*/monaryo_themes.xml) da aynalanır.
//
// Neden kopya? CocoaPods, podspec klasörü dışındaki kaynak dosyaları derleyemez ve npm paketi
// monorepo dışına yayımlandığında ../swift ya da ../android klasörleri bulunmaz. Bu yüzden tek
// doğruluk kaynağı sdks/swift ve sdks/android olarak kalır; buradaki `vendor` klasörleri yalnız
// üretilmiş, değiştirilmemiş aynalardır (git'e eklenmez). `--check` aynaların kaynakla birebir
// aynı olduğunu doğrular; fark varsa sıfır olmayan çıkış koduyla biter.
import { createHash } from 'node:crypto';
import { cpSync, existsSync, mkdirSync, readFileSync, readdirSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { dirname, join, relative, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const packageRoot = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const sdksRoot = resolve(packageRoot, '..');

const MIRRORS = [
  {
    name: 'MonaryoSwift',
    source: join(sdksRoot, 'swift', 'Sources', 'MonaryoSwift'),
    target: join(packageRoot, 'ios', 'vendor', 'MonaryoSwift'),
    extensions: ['.swift', '.xcprivacy'],
  },
  {
    name: 'com.monaryo (Kotlin)',
    source: join(sdksRoot, 'android', 'monaryo', 'src', 'main', 'kotlin'),
    target: join(packageRoot, 'android', 'vendor', 'monaryo', 'kotlin'),
    extensions: ['.kt'],
  },
  {
    name: 'com.monaryo (res)',
    source: join(sdksRoot, 'android', 'monaryo', 'src', 'main', 'res'),
    target: join(packageRoot, 'android', 'vendor', 'monaryo', 'res'),
    extensions: ['.xml'],
  },
  {
    name: 'com.monaryo (AndroidManifest.xml)',
    source: join(sdksRoot, 'android', 'monaryo', 'src', 'main'),
    target: join(packageRoot, 'android', 'vendor', 'monaryo', 'manifest'),
    extensions: ['AndroidManifest.xml'],
    // Yalnız kök klasördeki bildirim dosyası; kotlin/ ve res/ ayrı aynalardır.
    recursive: false,
  },
  // İsteğe bağlı Amazon Appstore desteği; yalnız uygulama `monaryoAmazon=true` verirse derlenir.
  {
    name: 'com.monaryo.amazon (Kotlin)',
    source: join(sdksRoot, 'android', 'monaryo-amazon', 'src', 'main', 'kotlin'),
    target: join(packageRoot, 'android', 'vendor', 'monaryo-amazon', 'kotlin'),
    extensions: ['.kt'],
  },
  {
    name: 'com.monaryo.amazon (AndroidManifest)',
    source: join(sdksRoot, 'android', 'monaryo-amazon', 'src', 'main'),
    target: join(packageRoot, 'android', 'vendor', 'monaryo-amazon', 'manifest'),
    extensions: ['AndroidManifest.xml'],
    recursive: false,
  },
  {
    name: 'com.monaryo.amazon (ProGuard)',
    source: join(sdksRoot, 'android', 'monaryo-amazon'),
    target: join(packageRoot, 'android', 'vendor', 'monaryo-amazon', 'proguard'),
    extensions: ['consumer-rules.pro'],
    recursive: false,
  },
];

const MANIFEST_NAME = '.monaryo-mirror.json';

function listFiles(root, extensions, recursive = true) {
  const result = [];
  const walk = (dir) => {
    for (const entry of readdirSync(dir).sort()) {
      const full = join(dir, entry);
      if (statSync(full).isDirectory()) {
        if (recursive) walk(full);
      } else if (extensions.some((ext) => entry.endsWith(ext))) result.push(relative(root, full));
    }
  };
  walk(root);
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

function sync(mirror) {
  const files = listFiles(mirror.source, mirror.extensions, mirror.recursive);
  if (files.length === 0) throw new Error(`${mirror.name}: kaynakta dosya bulunamadı (${mirror.source})`);
  rmSync(mirror.target, { recursive: true, force: true });
  for (const file of files) {
    const destination = join(mirror.target, file);
    mkdirSync(dirname(destination), { recursive: true });
    cpSync(join(mirror.source, file), destination);
  }
  const manifest = { source: relative(packageRoot, mirror.source), files: files.length, sha256: digest(mirror.source, files) };
  writeFileSync(join(mirror.target, MANIFEST_NAME), `${JSON.stringify(manifest, null, 2)}\n`);
  console.log(`[monaryo] ${mirror.name}: ${files.length} dosya aynalandı.`);
}

function check(mirror) {
  if (!existsSync(mirror.target)) return `${mirror.name}: ayna yok (${relative(packageRoot, mirror.target)}). 'npm run sync-native' çalıştırın.`;
  const sourceFiles = listFiles(mirror.source, mirror.extensions, mirror.recursive);
  const targetFiles = listFiles(mirror.target, mirror.extensions, mirror.recursive);
  if (JSON.stringify(sourceFiles) !== JSON.stringify(targetFiles)) return `${mirror.name}: dosya listesi kaynakla aynı değil.`;
  if (digest(mirror.source, sourceFiles) !== digest(mirror.target, targetFiles)) return `${mirror.name}: dosya içerikleri kaynakla aynı değil.`;
  return null;
}

const checkOnly = process.argv.includes('--check');
const available = MIRRORS.filter((mirror) => existsSync(mirror.source));

if (available.length !== MIRRORS.length) {
  // Paket monorepo dışında kurulduysa (npm kayıt defterinden) aynalar zaten pakette gelir.
  const missingTargets = MIRRORS.filter((mirror) => !existsSync(mirror.target));
  if (missingTargets.length > 0) {
    console.error(`[monaryo] Yerel SDK kaynakları ve aynaları bulunamadı: ${missingTargets.map((m) => m.name).join(', ')}`);
    process.exit(1);
  }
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
