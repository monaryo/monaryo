const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const { AndroidConfig } = require('@expo/config-plugins');

const withMonaryo = require('../../app.plugin');
const { assertDeploymentTarget, compareVersions, copyAmazonKey, ensureBillingPermission, setAmazonProperty } = withMonaryo;

function manifest(permissions = []) {
  return { manifest: { $: { 'xmlns:android': 'http://schemas.android.com/apk/res/android' }, 'uses-permission': permissions } };
}

describe('withMonaryo config plugin', () => {
  it('BILLING iznini bir kez ekler', () => {
    const result = ensureBillingPermission(ensureBillingPermission(manifest()));
    const names = AndroidConfig.Permissions.getPermissions(result);
    expect(names.filter((name) => name === 'com.android.vending.BILLING')).toHaveLength(1);
  });

  it('kaldırılmış BILLING iznini açık hatayla bildirir', () => {
    const removed = manifest([{ $: { 'android:name': 'com.android.vending.BILLING', 'tools:node': 'remove' } }]);
    expect(() => ensureBillingPermission(removed)).toThrow(/tools:node="remove"/);
  });

  it('iOS 15.0 altındaki dağıtım hedefini reddeder', () => {
    expect(() => assertDeploymentTarget({ 'ios.deploymentTarget': '14.0' })).toThrow(/iOS 15.0/);
    expect(assertDeploymentTarget({ 'ios.deploymentTarget': '15.1' })).toEqual({ 'ios.deploymentTarget': '15.1' });
    expect(assertDeploymentTarget({})).toEqual({});
    expect(compareVersions('16.0', '15.4.1')).toBeGreaterThan(0);
  });

  it('Expo yapılandırmasına Android ve iOS değiştiricilerini ekler', () => {
    const config = withMonaryo({ name: 'ornek', slug: 'ornek' });
    expect(config.mods?.android?.manifest).toEqual(expect.any(Function));
    expect(config.mods?.ios?.podfileProperties).toEqual(expect.any(Function));
    expect(config._internal?.pluginHistory?.['@monaryo/react-native']).toBeDefined();
  });

  it('Amazon desteğini yalnız istenince açar ve kaldırılınca kapatır', () => {
    const base = [{ type: 'property', key: 'android.useAndroidX', value: 'true' }];
    const enabled = setAmazonProperty(setAmazonProperty(base, true), true);
    expect(enabled).toEqual([...base, { type: 'property', key: 'monaryoAmazon', value: 'true' }]);
    expect(setAmazonProperty(enabled, false)).toEqual(base);
    expect(withMonaryo({ name: 'ornek', slug: 'ornek' }).mods?.android?.dangerous).toBeUndefined();
    const config = withMonaryo({ name: 'ornek', slug: 'ornek' }, { amazon: { publicKeyPath: './anahtar.pem' } });
    expect(config.mods?.android?.gradleProperties).toEqual(expect.any(Function));
    expect(config.mods?.android?.dangerous).toEqual(expect.any(Function));
    expect(() => withMonaryo({ name: 'ornek', slug: 'ornek' }, { amazon: true })).toThrow(/publicKeyPath/);
  });

  it('Amazon açık anahtarını assets klasörüne kopyalar, yoksa durur', () => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'monaryo-amazon-'));
    try {
      fs.writeFileSync(path.join(root, 'anahtar.pem'), 'ornek');
      copyAmazonKey(root, path.join(root, 'android'), './anahtar.pem');
      expect(fs.readFileSync(path.join(root, 'android/app/src/main/assets/AppstoreAuthenticationKey.pem'), 'utf8')).toBe('ornek');
      expect(() => copyAmazonKey(root, path.join(root, 'android'), './yok.pem')).toThrow(/bulunamadı/);
    } finally {
      fs.rmSync(root, { recursive: true, force: true });
    }
  });
});
