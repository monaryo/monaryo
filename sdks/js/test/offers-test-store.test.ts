import { afterEach, describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { MemoryStorage, Monaryo, isMonaryoError, offerRedemptionUrl, renderPaywall, testStorePeriod, testStoreProductId } from '@monaryo/sdk';
import type { CustomerInfo, PurchaseEvent, PurchaseResult, StoreOffer } from '@monaryo/sdk';
import { createContainer, type FakeElement } from './dom.ts';
import { fixture, json, mockFetch, offeringsWithPaywall, subscriberFor } from './helpers.ts';

const BASE = 'http://localhost:8080';
type Fetch = ReturnType<typeof mockFetch>['fetch'];

function configure(fetch: Fetch, extra: Partial<Parameters<typeof Monaryo.configure>[0]> = {}) {
  return Monaryo.configure({
    apiKey: 'mpk_test',
    baseUrl: BASE,
    appUserId: 'user_42',
    fetch,
    storage: new MemoryStorage(),
    retryBaseDelayMs: 1,
    entitlementVerification: 'disabled',
    ...extra,
  });
}

const OFFERS = {
  offers: [
    { store: 'apple', kind: 'promotional', productId: 'com.acme.premium.annual', offerIdentifier: 'comeback50', displayName: 'Geri dön %50', eligible: true, requiresSignature: true },
    { store: 'google', kind: 'offer_code', productId: 'premium_annual', offerIdentifier: 'basin', displayName: 'Basın', eligible: true, requiresSignature: false, code: 'BASIN2026', redemptionUrl: 'https://play.google.com/redeem?code=BASIN2026' },
    { store: 'apple', kind: 'future_kind', productId: 'com.acme.x', offerIdentifier: 'x', displayName: 'X', eligible: false, requiresSignature: false },
  ],
};

function purchaseResponse(productId: string, overrides: Record<string, unknown> = {}) {
  const body = subscriberFor('user_42') as any;
  return {
    subscriber: body.subscriber,
    transaction: {
      store: 'test', environment: 'sandbox', productId, productType: 'subscription', transactionId: 'test_abc',
      originalTransactionId: 'test_abc', status: 'active', purchasedAt: '2026-12-12T09:30:00Z', expiresAt: '2027-12-12T09:30:00Z',
      revokedAt: null, willRenew: true, priceMicros: null, currency: null, ...overrides,
    },
  };
}

const originalWindow = (globalThis as any).window;
const originalOpen = (globalThis as any).open;
afterEach(() => {
  (globalThis as any).window = originalWindow;
  (globalThis as any).open = originalOpen;
});

describe('teklifler (getOffers)', () => {
  it('GET /sdk/v1/offers geçerli kimlik ve isteğe bağlı productId ile çağrılır, StoreOffer çözülür', async () => {
    const { fetch, calls } = mockFetch(json(200, OFFERS));
    const client = configure(fetch);
    const offers = await client.getOffers();
    assert.equal(calls[0]!.url, `${BASE}/sdk/v1/offers?appUserId=user_42`);
    assert.equal(offers.length, 3);
    assert.deepEqual(offers[0], {
      store: 'apple', kind: 'promotional', productId: 'com.acme.premium.annual', offerIdentifier: 'comeback50',
      displayName: 'Geri dön %50', isEligible: true, requiresSignature: true, code: null, redemptionUrl: null,
    });
    assert.equal(offers[1]!.code, 'BASIN2026');
    assert.equal(offers[2]!.kind, 'future_kind', 'bilinmeyen tür ileriye uyumlu olarak metin kalır');
    await client.getOffers('premium_annual');
    assert.equal(calls[1]!.url, `${BASE}/sdk/v1/offers?appUserId=user_42&productId=premium_annual`);
  });

  it('boş productId istemcide reddedilir; sunucu hata kodları taşınır', async () => {
    const { fetch } = mockFetch(json(409, { status: 409, code: 'test_store_disabled' }));
    const client = configure(fetch);
    await assert.rejects(client.getOffers(' '), (e: unknown) => isMonaryoError(e) && e.code === 'validation_failed');
    await assert.rejects(client.getOffers(), (e: unknown) => isMonaryoError(e) && e.code === 'test_store_disabled' && e.status === 409);
  });

  it('teklif kodu kullanım adresi: redemptionUrl, Google kodu yedeği, uygun değil ve tür hataları', async () => {
    const { fetch } = mockFetch(json(200, OFFERS));
    const client = configure(fetch);
    const offers = await client.getOffers();
    const code = offers[1]!;
    assert.equal(client.openOfferCodeRedemption(code, { open: false }), 'https://play.google.com/redeem?code=BASIN2026');
    const noUrl: StoreOffer = { ...code, redemptionUrl: null, code: 'A B' };
    assert.equal(offerRedemptionUrl(noUrl), 'https://play.google.com/redeem?code=A%20B');
    assert.equal(offerRedemptionUrl({ ...code, redemptionUrl: 'javascript:alert(1)', store: 'apple' }), null);
    assert.throws(() => client.openOfferCodeRedemption(offers[0]!), (e: unknown) => isMonaryoError(e) && e.code === 'validation_failed');
    assert.throws(
      () => client.openOfferCodeRedemption({ ...code, isEligible: false }),
      (e: unknown) => isMonaryoError(e) && e.code === 'offer_not_eligible',
    );
  });

  it('tarayıcıda adresi yeni sekmede noopener ile açar', async () => {
    const opened: unknown[][] = [];
    (globalThis as any).window = {};
    (globalThis as any).open = (...args: unknown[]) => opened.push(args);
    const { fetch } = mockFetch(json(200, OFFERS));
    const client = configure(fetch);
    const url = client.openOfferCodeRedemption((await client.getOffers())[1]!);
    assert.deepEqual(opened, [[url, '_blank', 'noopener,noreferrer']]);
  });
});

describe('Test Store', () => {
  it('yardımcılar: ürün kimliği ve dönem eşlemesi', () => {
    assert.equal(testStoreProductId({ apple: 'com.acme.a', google: 'g:base' }), 'com.acme.a');
    assert.equal(testStoreProductId({ google: 'premium_annual:annual-base' }), 'premium_annual');
    assert.equal(testStoreProductId({ google: 'lifetime' }), 'lifetime');
    assert.equal(testStoreProductId({ stripe: 'price_1' }), null);
    const expected: Record<string, string | null> = {
      $annual: 'P1Y', $six_month: 'P6M', $three_month: 'P3M', $two_month: 'P2M', $monthly: 'P1M', $weekly: 'P1W', $lifetime: null, custom: null,
    };
    for (const [id, period] of Object.entries(expected)) assert.equal(testStorePeriod(id), period, id);
  });

  it('kapalıyken offerings değişmez, purchase store_not_available fırlatır', async () => {
    const { fetch, calls } = mockFetch(json(200, fixture('offerings.json')));
    const client = configure(fetch);
    assert.equal(client.usesTestStore, false);
    const offerings = await client.getOfferings();
    assert.equal(offerings.current!.packages[0]!.product, undefined);
    await assert.rejects(client.purchase(offerings.current!.packages[0]!), (e: unknown) => isMonaryoError(e) && e.code === 'store_not_available');
    assert.equal(calls.length, 1);
  });

  it('açıkken paketler fiyatsız Test Store ürünleriyle döner; ürünü çözülemeyen paket atlanır', async () => {
    const body = fixture('offerings.json');
    body.offerings[0].packages.push({ identifier: '$weekly', platformProductIds: { stripe: 'price_1' } });
    const { fetch } = mockFetch(json(200, body));
    const client = configure(fetch, { useTestStore: true });
    const offerings = await client.getOfferings();
    const packages = offerings.current!.packages;
    assert.deepEqual(packages.map((p) => p.identifier), ['$annual', '$monthly']);
    assert.deepEqual(packages[0]!.product, {
      identifier: 'com.acme.premium.annual', title: 'com.acme.premium.annual', description: '', price: null, priceMicros: null,
      currency: null, displayPrice: null, subscriptionPeriod: 'P1Y', isTestStoreProduct: true,
    });
    assert.equal(offerings.all['black_friday']!.packages[0]!.product!.subscriptionPeriod, null);
    assert.equal(offerings.current, offerings.all['default']);
    // Önbellekten dönüşte de aynı eşleme uygulanır.
    const cached = await client.getOfferings();
    assert.equal(cached.current!.packages[0]!.product!.isTestStoreProduct, true);
  });

  it('purchase: POST /sdk/v1/test-store/purchases, dönem eşlemesi, önbellek ve dinleyici', async () => {
    const { fetch, calls } = mockFetch(json(200, fixture('offerings.json')), (call) =>
      json(200, purchaseResponse((call.body as any).productId)),
    );
    const client = configure(fetch, { useTestStore: true });
    const seen: CustomerInfo[] = [];
    client.subscribe((info) => seen.push(info));
    const pkg = (await client.getOfferings()).current!.packages[0]!;
    const result = await client.purchase(pkg);
    const call = calls[1]!;
    assert.equal(call.method, 'POST');
    assert.equal(call.url, `${BASE}/sdk/v1/test-store/purchases`);
    assert.deepEqual(call.body, { appUserId: 'user_42', productId: 'com.acme.premium.annual', presentedOfferingId: 'default', period: 'P1Y' });
    assert.match(call.headers['idempotency-key']!, /^[0-9a-f-]{36}$/);
    assert.equal(result.productIdentifier, 'com.acme.premium.annual');
    assert.equal(result.transaction.store, 'test');
    assert.equal(result.transaction.transactionId, 'test_abc');
    assert.equal(result.customerInfo.verification, 'notRequested');
    assert.equal(seen.length, 1);
    // Önbelleğe yazıldığı için sonraki okuma ağa gitmez.
    assert.equal((await client.getCustomerInfo()).appUserId, 'user_42');
    assert.equal(calls.length, 2);
  });

  it('purchase: ömür boyu pakette dönem gönderilmez; Google kimliğinin temel plan eki atılır', async () => {
    const { fetch, calls } = mockFetch((call) => json(200, purchaseResponse((call.body as any).productId, { productType: 'non_subscription' })));
    const client = configure(fetch, { useTestStore: true });
    await client.purchase({ identifier: 'bf_lifetime', packageType: 'custom', offeringIdentifier: 'black_friday', platformProductIds: { google: 'lifetime' } });
    assert.deepEqual(calls[0]!.body, { appUserId: 'user_42', productId: 'lifetime', presentedOfferingId: 'black_friday' });
    await client.purchase({ identifier: '$monthly', packageType: 'monthly', offeringIdentifier: 'default', platformProductIds: { google: 'premium_monthly:monthly-base' } });
    assert.deepEqual(calls[1]!.body, { appUserId: 'user_42', productId: 'premium_monthly', presentedOfferingId: 'default', period: 'P1M' });
  });

  it('purchase: ürün kimliği yoksa product_not_available; sunucu kapalıysa test_store_disabled', async () => {
    const { fetch } = mockFetch(json(409, { status: 409, code: 'test_store_disabled', title: 'Conflict' }));
    const client = configure(fetch, { useTestStore: true });
    await assert.rejects(
      client.purchase({ identifier: 'x', packageType: 'custom', offeringIdentifier: 'default', platformProductIds: { stripe: 'p' } }),
      (e: unknown) => isMonaryoError(e) && e.code === 'product_not_available',
    );
    await assert.rejects(
      client.purchase({ identifier: '$annual', packageType: 'annual', offeringIdentifier: 'default', platformProductIds: { apple: 'a' } }),
      (e: unknown) => isMonaryoError(e) && e.code === 'test_store_disabled' && e.status === 409,
    );
  });

  it('restorePurchases CustomerInfo değerini sunucudan zorla yeniler', async () => {
    const { fetch, calls } = mockFetch(json(200, subscriberFor('user_42')));
    const client = configure(fetch, { useTestStore: true });
    await client.getCustomerInfo();
    await client.restorePurchases();
    assert.equal(calls.length, 2);
  });

  it('satın alma ve geri yükleme sonucu store: test ile bildirilir (sözleşme 3.6.1)', async () => {
    let disabled = false;
    const { fetch, calls } = mockFetch((call) => {
      if (call.url.endsWith('/sdk/v1/events')) return json(200, { accepted: 1, duplicates: 0 });
      if (call.url.includes('/subscribers/')) return json(200, subscriberFor('user_42'));
      if (disabled) return json(409, { status: 409, code: 'test_store_disabled', title: 'Conflict' });
      return json(200, purchaseResponse((call.body as any).productId));
    });
    const client = configure(fetch, { useTestStore: true });
    const pkg = { identifier: '$annual', packageType: 'annual', offeringIdentifier: 'default', platformProductIds: { google: 'premium_annual:annual-base' } } as const;
    await client.purchase(pkg);
    disabled = true;
    await assert.rejects(client.purchase(pkg), (e: unknown) => isMonaryoError(e) && e.code === 'test_store_disabled' && e.failureReason === null);
    await client.restorePurchases();
    // Ürünü çözülemeyen paket denemeye dönüşmez; olay da yoktur.
    await assert.rejects(
      client.purchase({ identifier: 'x', packageType: 'custom', offeringIdentifier: 'default', platformProductIds: { stripe: 'p' } }),
      (e: unknown) => isMonaryoError(e) && e.code === 'product_not_available' && e.failureReason === 'product_not_available',
    );
    await client.flushPaywallEvents();

    const events = calls.filter((call) => call.url.endsWith('/sdk/v1/events')).flatMap((call) => (call.body as { events: PurchaseEvent[] }).events);
    assert.deepEqual(
      events.map(({ id: _id, occurredAt: _occurredAt, ...event }) => event),
      [
        { type: 'purchase_completed', appUserId: 'user_42', store: 'test', productId: 'premium_annual', offeringId: 'default', packageId: '$annual' },
        { type: 'purchase_failed', appUserId: 'user_42', store: 'test', productId: 'premium_annual', errorCode: 'test_store_disabled', offeringId: 'default', packageId: '$annual' },
        { type: 'restore_completed', appUserId: 'user_42', store: 'test' },
      ],
    );
  });

  it('useTestStore boolean değilse reddedilir', () => {
    const { fetch } = mockFetch(json(200, {}));
    assert.throws(() => configure(fetch, { useTestStore: 'yes' as never }), (e: unknown) => isMonaryoError(e) && e.code === 'configuration_error');
  });
});

describe('paywall CTA ile Test Store satın alması', () => {
  async function setup(extra: Record<string, unknown> = {}) {
    const { fetch, calls } = mockFetch(json(200, offeringsWithPaywall()), (call) => {
      if (call.url.includes('/events')) return json(200, { accepted: 1, duplicates: 0 });
      if (call.url.includes('/test-store/')) return json(200, purchaseResponse((call.body as any).productId));
      return json(200, subscriberFor('user_42'));
    });
    const client = configure(fetch, { useTestStore: true, ...extra });
    const offering = (await client.getOfferings()).current!;
    return { client, offering, calls };
  }
  const settle = () => new Promise((resolve) => setTimeout(resolve, 10));
  const cta = (root: FakeElement) => root.byClass('monaryo-paywall__cta')[0]!;
  const restore = (root: FakeElement) => root.byClass('monaryo-paywall__restore')[0]!;

  it('purchaseWithTestStore açıkken CTA seçili paketi satın alır ve onPurchaseCompleted çağrılır', async () => {
    const { client, offering, calls } = await setup();
    const { container, element } = createContainer();
    const results: PurchaseResult[] = [];
    const restored: CustomerInfo[] = [];
    renderPaywall(element, offering, {
      monaryo: client,
      purchaseWithTestStore: true,
      onPurchaseCompleted: (result) => results.push(result),
      onRestoreCompleted: (info) => restored.push(info),
    });
    cta(container).click();
    // İşlem sürerken düğmeler devre dışı; ikinci basış yeni satın alma başlatmaz.
    assert.equal(cta(container).hasAttribute('disabled'), true);
    cta(container).click();
    await settle();
    const purchases = calls.filter((c) => c.url.includes('/test-store/purchases'));
    assert.equal(purchases.length, 1);
    assert.equal((purchases[0]!.body as any).productId, 'com.acme.premium.annual');
    assert.equal(results.length, 1);
    assert.equal(cta(container).hasAttribute('disabled'), false);
    restore(container).click();
    await settle();
    assert.equal(restored.length, 1);
  });

  it('seçenek verilmezse CTA önizlemedir; onPurchase verilirse önceliklidir', async () => {
    const { client, offering, calls } = await setup();
    const preview = createContainer();
    renderPaywall(preview.element, offering, { monaryo: client, sendEvents: false });
    cta(preview.container).click();
    const chosen: string[] = [];
    const custom = createContainer();
    renderPaywall(custom.element, offering, { monaryo: client, sendEvents: false, purchaseWithTestStore: true, onPurchase: (id) => chosen.push(id) });
    cta(custom.container).click();
    await settle();
    assert.equal(calls.filter((c) => c.url.includes('/test-store/')).length, 0);
    assert.deepEqual(chosen, ['$annual']);
  });

  it('Test Store kapalı istemcide seçenek etkisizdir; hata onError ile bildirilir', async () => {
    const off = await setup({ useTestStore: false });
    const first = createContainer();
    renderPaywall(first.element, off.offering, { monaryo: off.client, sendEvents: false, purchaseWithTestStore: true });
    cta(first.container).click();
    await settle();
    assert.equal(off.calls.filter((c) => c.url.includes('/test-store/')).length, 0);

    const { fetch } = mockFetch(json(200, offeringsWithPaywall()), json(409, { status: 409, code: 'test_store_disabled' }));
    const client = configure(fetch, { useTestStore: true });
    const offering = (await client.getOfferings()).current!;
    const errors: Array<[unknown, string]> = [];
    const second = createContainer();
    renderPaywall(second.element, offering, { monaryo: client, sendEvents: false, purchaseWithTestStore: true, onError: (e, action) => errors.push([e, action]) });
    cta(second.container).click();
    await settle();
    assert.equal(errors.length, 1);
    assert.equal(errors[0]![1], 'purchase');
    assert.ok(isMonaryoError(errors[0]![0]) && errors[0]![0].code === 'test_store_disabled');
  });
});
