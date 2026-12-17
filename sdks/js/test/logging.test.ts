import { afterEach, describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { MemoryStorage, Monaryo, MonaryoError, isMonaryoError, renderPaywall } from '@monaryo/sdk';
import type { LogLevel } from '@monaryo/sdk';
import { createContainer } from './dom.ts';
import { json, mockFetch, offeringsWithPaywall, subscriberFor } from './helpers.ts';

type Line = [level: string, message: string];
const METHODS = ['error', 'warn', 'info', 'debug'] as const;
const originals = Object.fromEntries(METHODS.map((method) => [method, console[method]]));

/** Konsol çağrılarını düzeyiyle kaydeder; testten sonra geri alınır. */
function captureConsole(): Line[] {
  const lines: Line[] = [];
  for (const method of METHODS) console[method] = (...args: unknown[]) => void lines.push([method, String(args[0])]);
  return lines;
}

afterEach(() => {
  for (const method of METHODS) console[method] = originals[method]!;
  Monaryo.logLevel = 'warn';
});

function configure(fetch: ReturnType<typeof mockFetch>['fetch'], extra: Partial<Parameters<typeof Monaryo.configure>[0]> = {}) {
  return Monaryo.configure({
    apiKey: 'mpk_test', appUserId: 'user_42', baseUrl: 'http://localhost:8080', fetch, storage: new MemoryStorage(), retryBaseDelayMs: 1,
    entitlementVerification: 'disabled', ...extra,
  });
}

/**
 * Sırasıyla şu satırları yazdırır: hata (dinleyici), ayrıntı (olay kuyruğa alındı), hata (olay ucu reddetti) ve uyarı
 * (ürün kimliği sınırı aştığı için olay kaydedilemedi).
 */
async function exercise(level?: LogLevel): Promise<Line[]> {
  const { fetch } = mockFetch((call) => {
    if (call.url.endsWith('/sdk/v1/events')) return json(400, { status: 400, code: 'validation_failed' });
    const subscriber = (subscriberFor('user_42') as { subscriber: unknown }).subscriber;
    return json(200, {
      subscriber,
      transaction: {
        store: 'test', environment: 'sandbox', productId: 'premium_annual', productType: 'subscription', transactionId: 'test_abc',
        originalTransactionId: 'test_abc', status: 'active', purchasedAt: '2026-12-12T09:30:00Z', expiresAt: '2027-12-12T09:30:00Z', revokedAt: null,
        willRenew: true, priceMicros: null, currency: null,
      },
    });
  });
  const client = configure(fetch, { useTestStore: true, ...(level === undefined ? {} : { logLevel: level }) });
  const lines = captureConsole();
  client.subscribe(() => {
    throw new Error('dinleyici hatası');
  });
  await client.purchase({ identifier: '$annual', packageType: 'annual', offeringIdentifier: 'default', platformProductIds: { google: 'premium_annual' } });
  await client.flushPaywallEvents();
  await client.purchase({ identifier: '$annual', packageType: 'annual', offeringIdentifier: 'default', platformProductIds: { google: 'p'.repeat(256) } });
  await client.flushPaywallEvents();
  return lines;
}

describe('günlük düzeyi', () => {
  it('varsayılan warn: hata ve uyarı yazılır, ayrıntı yazılmaz', async () => {
    assert.equal(Monaryo.logLevel, 'warn');
    const lines = await exercise();
    assert.deepEqual(lines.map(([level]) => level), ['error', 'error', 'warn']);
    assert.match(lines[0]![1], /CustomerInfo dinleyicisi/);
    assert.match(lines[1]![1], /olaylar sunucu tarafından reddedildi/);
    assert.equal(lines[2]![1], 'Monaryo: purchase_completed olayı kaydedilemedi');
  });

  it('none hiçbir şey yazmaz; error yalnız hataları, debug ayrıntıyı da yazar', async () => {
    assert.deepEqual(await exercise('none'), []);
    assert.equal(Monaryo.logLevel, 'none');
    assert.deepEqual((await exercise('error')).map(([level]) => level), ['error', 'error']);
    const debug = await exercise('debug');
    assert.deepEqual(debug.map(([level]) => level), ['error', 'debug', 'error', 'warn']);
    assert.equal(debug[1]![1], 'Monaryo: purchase_completed olayı kuyruğa alındı');
    // Günlük satırlarında kimlik ya da anahtar yoktur.
    for (const [, message] of debug) assert.doesNotMatch(message, /user_42|mpk_test/);
  });

  it('configure düzeyi ayarlar; verilmezse geçerli düzey korunur; Monaryo.logLevel sonradan değiştirir', () => {
    const { fetch } = mockFetch(json(200, subscriberFor('user_42')));
    configure(fetch, { logLevel: 'debug' });
    assert.equal(Monaryo.logLevel, 'debug');
    configure(fetch);
    assert.equal(Monaryo.logLevel, 'debug');
    Monaryo.logLevel = 'info';
    assert.equal(Monaryo.logLevel, 'info');
  });

  it('bilinmeyen düzey configuration_error fırlatır ve geçerli düzeyi değiştirmez', () => {
    const { fetch } = mockFetch(json(200, {}));
    const invalid = (e: unknown) => isMonaryoError(e) && e.code === 'configuration_error';
    assert.throws(() => configure(fetch, { logLevel: 'verbose' as never }), invalid);
    assert.throws(() => {
      Monaryo.logLevel = 'trace' as never;
    }, invalid);
    assert.equal(Monaryo.logLevel, 'warn');
  });

  it('hazır çiziciler de aynı ayara bağlıdır', async () => {
    const { fetch } = mockFetch(json(200, offeringsWithPaywall()));
    const offering = (await configure(fetch).getOfferings()).current!;
    const click = () => {
      const { container, element } = createContainer();
      renderPaywall(element, offering, {
        onPurchase: () => {
          throw new Error('boom');
        },
      });
      container.children[0]!.byClass('monaryo-paywall__cta')[0]!.click();
    };
    const lines = captureConsole();
    click();
    assert.equal(lines.length, 1);
    Monaryo.logLevel = 'none';
    click();
    assert.equal(lines.length, 1);
  });
});

describe('hata nedeni alanları', () => {
  it('failureReason ve storeCode isteğe bağlıdır; verilmezse null', () => {
    const plain = new MonaryoError({ code: 'network_error', status: 0 });
    assert.equal(plain.failureReason, null);
    assert.equal(plain.storeCode, null);
    const store = new MonaryoError({ code: 'store_error', status: 0, failureReason: 'store_unavailable', storeCode: 'SERVICE_UNAVAILABLE(2)' });
    assert.equal(store.code, 'store_error');
    assert.equal(store.failureReason, 'store_unavailable');
    assert.equal(store.storeCode, 'SERVICE_UNAVAILABLE(2)');
  });
});
