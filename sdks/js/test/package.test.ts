import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';

const require = createRequire(import.meta.url);

describe('paket çıktıları', () => {
  it('CommonJS girişleri require ile yüklenir', () => {
    const client = require('@monaryo/sdk');
    const server = require('@monaryo/sdk/server');
    assert.equal(typeof client.Monaryo.configure, 'function');
    assert.equal(typeof client.MonaryoError, 'function');
    assert.equal(typeof server.MonaryoServer, 'function');
    assert.equal(typeof server.verifyWebhook, 'function');
    assert.equal(client.SDK_VERSION, '1.4.0');
  });

  it('paywall dışa aktarımları iki çıktıda da bulunur', async () => {
    const esm = await import('@monaryo/sdk');
    const cjs = require('@monaryo/sdk');
    for (const entry of [esm, cjs]) {
      for (const name of [
        'renderPaywall',
        'buildPaywallModel',
        'parsePaywallDocument',
        'selectPaywallLocale',
        'resolvePaywallString',
        'fillPaywallPlaceholders',
        'isRtlLocale',
        'normalizeLocaleTag',
        'paletteCssVariables',
      ]) {
        assert.equal(typeof entry[name], 'function', name);
      }
      assert.equal(entry.PAYWALL_SCHEMA_VERSION, 1);
      assert.deepEqual(entry.RTL_LANGUAGES, ['ar', 'fa', 'he', 'ur', 'ps', 'sd', 'yi', 'dv', 'ug']);
      assert.deepEqual([...entry.PAYWALL_PLACEHOLDERS], ['price', 'period', 'pricePerMonth', 'trialDays', 'productName']);
      assert.deepEqual([...entry.PAYWALL_REQUIRED_STRING_KEYS], ['legal.terms', 'legal.privacy', 'legal.restore', 'close']);
      assert.equal(entry.PAYWALL_FEATURE_ICONS.length, 10);
      assert.equal(entry.MAX_QUEUED_PAYWALL_EVENTS, 100);
      assert.equal(entry.MAX_EVENTS_PER_REQUEST, 50);
      assert.equal(typeof entry.Monaryo.prototype.trackPaywallEvent, 'function');
      assert.equal(typeof entry.Monaryo.prototype.flushPaywallEvents, 'function');
      assert.equal(typeof entry.Monaryo.prototype.pendingPaywallEventCount, 'function');
    }
  });

  it('1.1.0 dışa aktarımları iki çıktıda da bulunur', async () => {
    const esm = await import('@monaryo/sdk');
    const cjs = require('@monaryo/sdk');
    for (const entry of [esm, cjs]) {
      for (const name of [
        'renderCustomerCenter',
        'buildCustomerCenterModel',
        'selectCustomerCenterLocale',
        'subscriptionStatusLabel',
        'customerCenterCssVariables',
        'verifyResponseSignature',
        'buildSignatureMessage',
        'computeSigningKeyId',
        'isEd25519Supported',
        'offerRedemptionUrl',
        'testStoreProductId',
        'testStorePeriod',
      ]) {
        assert.equal(typeof entry[name], 'function', name);
      }
      for (const method of ['getOffers', 'openOfferCodeRedemption', 'purchase', 'restorePurchases', 'getWallet', 'getWalletTransactions', 'spendCurrency']) {
        assert.equal(typeof entry.Monaryo.prototype[method], 'function', method);
      }
      assert.equal(entry.SIGNATURE_VERSION, 'monaryo-sdk-signature-v1');
      assert.equal(entry.SIGNATURE_MAX_CLOCK_SKEW_MS, 300_000);
      assert.deepEqual(Object.keys(entry.CUSTOMER_CENTER_STRINGS).sort(), ['en', 'tr']);
    }
    const server = require('@monaryo/sdk/server');
    assert.equal(server.verifyResponseSignature, undefined, 'sunucu girişinde yanıt imzası doğrulaması yok (msk_ yanıtları imzasız)');
  });

  it('karşılama akışı dışa aktarımları iki çıktıda da bulunur', async () => {
    const esm = await import('@monaryo/sdk');
    const cjs = require('@monaryo/sdk');
    for (const entry of [esm, cjs]) {
      for (const name of ['renderFlow', 'presentFlow', 'parseFlowDocument', 'FlowSession']) assert.equal(typeof entry[name], 'function', name);
      for (const method of ['getFlow', 'trackFlowEvent']) assert.equal(typeof entry.Monaryo.prototype[method], 'function', method);
      assert.equal(entry.FLOW_SCHEMA_VERSION, 1);
    }
  });

  it('istemci girişinde gizli anahtar ucu ve sunucuya özel cüzdan yöntemi yok', async () => {
    const client = await import('@monaryo/sdk');
    for (const method of ['grantCurrency', 'revokeCurrency']) assert.equal(method in client.Monaryo.prototype, false, method);
    // index.js'ten ulaşılan bütün modüller taranır.
    const seen = new Set<string>();
    const visit = (file: string) => {
      if (seen.has(file)) return;
      seen.add(file);
      const source = readFileSync(new URL(`../dist/esm/${file}`, import.meta.url), 'utf8');
      for (const match of source.matchAll(/from '\.\/([^']+)'/g)) visit(match[1]!);
    };
    visit('index.js');
    assert.ok(seen.has('wallet.js'));
    assert.equal(seen.has('server-client.js'), false);
    assert.equal(seen.has('webhook.js'), false);
  });

  it('ESM girişleri import ile yüklenir', async () => {
    const client = await import('@monaryo/sdk');
    const server = await import('@monaryo/sdk/server');
    assert.equal(typeof client.Monaryo.configure, 'function');
    assert.equal(typeof server.verifyWebhook, 'function');
  });

  it('SDK sürümü package.json ile aynı', async () => {
    const pkg = JSON.parse(readFileSync(new URL('../package.json', import.meta.url), 'utf8'));
    const { SDK_VERSION } = await import('@monaryo/sdk');
    assert.equal(SDK_VERSION, pkg.version);
  });

  it('tarayıcı girişi node:crypto içermez', () => {
    for (const file of [
      'monaryo.js',
      'http.js',
      'identity.js',
      'storage.js',
      'parse.js',
      'errors.js',
      'index.js',
      'attributes.js',
      'events.js',
      'paywall-document.js',
      'paywall-model.js',
      'paywall-render.js',
      'signature.js',
      'offers.js',
      'test-store.js',
      'wallet.js',
      'customer-center-model.js',
      'customer-center-render.js',
      'flow-document.js',
      'flow-session.js',
      'flow-render.js',
      'overlay.js',
    ]) {
      const source = readFileSync(new URL(`../dist/esm/${file}`, import.meta.url), 'utf8');
      assert.ok(!source.includes('node:'), file);
    }
  });
});
