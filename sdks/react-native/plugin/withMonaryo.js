// Monaryo Expo config plugin'i.
//
// Android: Play Billing için `com.android.vending.BILLING` iznini manifeste açıkça ekler. Billing
// kütüphanesi bu izni manifest birleştirmeyle de getirir; açık ekleme, uygulamanın izinleri
// kısıtladığı (ör. `blockedPermissions`) yapılandırmalarda iznin kaybolmasını önler.
//
// Amazon Appstore (isteğe bağlı): `amazon: { publicKeyPath }` verilirse `monaryoAmazon=true` Gradle özelliği yazılır ve
// Amazon açık anahtarı (AppstoreAuthenticationKey.pem) uygulamanın assets klasörüne kopyalanır.
//
// iOS: StoreKit 2 ile uygulama içi satın alma için entitlement gerekmez (Xcode'daki "In-App
// Purchase" yeteneği App ID'de varsayılan olarak açıktır). Eklenti yalnız dağıtım hedefinin
// MonaryoSwift'in desteklediği en düşük sürümün (iOS 15.0) altında olmadığını doğrular.

const fs = require('node:fs');
const path = require('node:path');

let configPlugins;
try {
  configPlugins = require('expo/config-plugins');
} catch {
  configPlugins = require('@expo/config-plugins');
}
const { AndroidConfig, createRunOncePlugin, withAndroidManifest, withDangerousMod, withGradleProperties, withPodfileProperties } = configPlugins;

const pkg = require('../package.json');

const BILLING_PERMISSION = 'com.android.vending.BILLING';
const MIN_IOS_VERSION = '15.0';
const AMAZON_PROPERTY = 'monaryoAmazon';
const AMAZON_KEY_FILE = 'AppstoreAuthenticationKey.pem';

function compareVersions(a, b) {
  const left = String(a).split('.').map((part) => Number.parseInt(part, 10) || 0);
  const right = String(b).split('.').map((part) => Number.parseInt(part, 10) || 0);
  for (let index = 0; index < Math.max(left.length, right.length); index += 1) {
    const difference = (left[index] ?? 0) - (right[index] ?? 0);
    if (difference !== 0) return difference;
  }
  return 0;
}

/** Manifestte BILLING izni yoksa ekler; `tools:node="remove"` ile kaldırılmışsa açık hata verir. */
function ensureBillingPermission(androidManifest) {
  const manifest = androidManifest.manifest;
  const permissions = manifest['uses-permission'] ?? [];
  const existing = permissions.find((item) => item.$ && item.$['android:name'] === BILLING_PERMISSION);
  if (existing && existing.$['tools:node'] === 'remove') {
    throw new Error(
      `[@monaryo/react-native] ${BILLING_PERMISSION} izni manifestten kaldırılmış (tools:node="remove"). Play Billing bu izin olmadan çalışmaz.`,
    );
  }
  if (!existing) {
    AndroidConfig.Permissions.ensurePermission(androidManifest, BILLING_PERMISSION);
  }
  return androidManifest;
}

/** Podfile özelliklerindeki dağıtım hedefi MonaryoSwift için yeterli mi? */
function assertDeploymentTarget(properties) {
  const target = properties['ios.deploymentTarget'];
  if (target && compareVersions(target, MIN_IOS_VERSION) < 0) {
    throw new Error(
      `[@monaryo/react-native] iOS dağıtım hedefi ${target}; MonaryoSwift (StoreKit 2) en az iOS ${MIN_IOS_VERSION} gerektirir.`,
    );
  }
  return properties;
}

/** Eklenti seçeneğini doğrular; Amazon istenmediyse `null`. */
function amazonKeyPath(props) {
  if (props?.amazon === undefined || props.amazon === null || props.amazon === false) return null;
  const keyPath = props.amazon.publicKeyPath;
  if (typeof keyPath !== 'string' || keyPath.trim().length === 0) {
    throw new Error(
      `[@monaryo/react-native] amazon.publicKeyPath, Amazon Developer Console'dan indirdiğiniz ${AMAZON_KEY_FILE} dosyasının proje köküne göre yolu olmalıdır.`,
    );
  }
  return keyPath;
}

/** `monaryoAmazon` özelliğini isteğe göre yazar ya da kaldırır; böylece seçenek kaldırılınca Amazon bağımlılığı da gider. */
function setAmazonProperty(properties, enabled) {
  const rest = properties.filter((item) => !(item.type === 'property' && item.key === AMAZON_PROPERTY));
  return enabled ? [...rest, { type: 'property', key: AMAZON_PROPERTY, value: 'true' }] : rest;
}

/** Amazon açık anahtarını `app/src/main/assets` altına kopyalar; dosya yoksa derlemeyi açık hatayla durdurur. */
function copyAmazonKey(projectRoot, platformProjectRoot, keyPath) {
  const source = path.resolve(projectRoot, keyPath);
  if (!fs.existsSync(source)) throw new Error(`[@monaryo/react-native] Amazon açık anahtarı bulunamadı: ${source}`);
  const assets = path.join(platformProjectRoot, 'app', 'src', 'main', 'assets');
  fs.mkdirSync(assets, { recursive: true });
  fs.copyFileSync(source, path.join(assets, AMAZON_KEY_FILE));
}

const withMonaryo = (config, props) => {
  const keyPath = amazonKeyPath(props);
  config = withAndroidManifest(config, (modConfig) => {
    modConfig.modResults = ensureBillingPermission(modConfig.modResults);
    return modConfig;
  });
  config = withGradleProperties(config, (modConfig) => {
    modConfig.modResults = setAmazonProperty(modConfig.modResults, keyPath !== null);
    return modConfig;
  });
  if (keyPath !== null) {
    config = withDangerousMod(config, [
      'android',
      (modConfig) => {
        copyAmazonKey(modConfig.modRequest.projectRoot, modConfig.modRequest.platformProjectRoot, keyPath);
        return modConfig;
      },
    ]);
  }
  config = withPodfileProperties(config, (modConfig) => {
    modConfig.modResults = assertDeploymentTarget(modConfig.modResults);
    return modConfig;
  });
  return config;
};

module.exports = createRunOncePlugin(withMonaryo, pkg.name, pkg.version);
module.exports.ensureBillingPermission = ensureBillingPermission;
module.exports.assertDeploymentTarget = assertDeploymentTarget;
module.exports.compareVersions = compareVersions;
module.exports.setAmazonProperty = setAmazonProperty;
module.exports.copyAmazonKey = copyAmazonKey;
