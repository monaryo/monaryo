import { afterEach, describe, it, mock } from 'node:test';
import assert from 'node:assert/strict';
import { CACHE_TTL_MS, MemoryStorage, Monaryo, isMonaryoError, renderPaywall } from '@monaryo/sdk';
import type { PaywallEvent, PaywallEventInput, PurchaseEvent, PurchaseEventInput } from '@monaryo/sdk';
import { createContainer } from './dom.ts';
import { json, mockFetch, offeringsWithPaywall, offline, type RecordedCall } from './helpers.ts';

const BASE = 'http://localhost:8080';
const UUID_V4 = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;
const QUEUE_KEY = 'monaryo.paywallEvents';

const IMPRESSION: PaywallEventInput = {
  type: 'paywall_impression',
  offeringId: 'default',
  paywallId: 'default',
  paywallVersion: 3,
  experimentId: 'exp_1',
  variant: 'b',
  locale: 'tr-TR',
};

function configure(fetch: ReturnType<typeof mockFetch>['fetch'], extra: Partial<Parameters<typeof Monaryo.configure>[0]> = {}) {
  return Monaryo.configure({
    apiKey: 'mpk_test',
    appUserId: 'user_42',
    baseUrl: BASE,
    fetch,
    storage: new MemoryStorage(),
    retryBaseDelayMs: 1,
    ...extra,
  });
}

function queued(storage: MemoryStorage): PaywallEvent[] {
  const raw = storage.getItem(QUEUE_KEY);
  return raw === null ? [] : JSON.parse(raw);
}

function sentEvents(calls: RecordedCall[]): PaywallEvent[] {
  return calls.filter((c) => c.url.endsWith('/sdk/v1/events')).flatMap((c) => (c.body as { events: PaywallEvent[] }).events);
}

const accepted = (call: RecordedCall) => json(200, { accepted: (call.body as { events: unknown[] }).events.length, duplicates: 0 });

afterEach(() => {
  mock.timers.reset();
});

describe('paywall olayları (POST /sdk/v1/events)', () => {
  it('olayı UUID v4, kimlik ve zamanla gönderir; başarıda kuyruktan siler', async () => {
    mock.timers.enable({ apis: ['Date'], now: Date.parse('2026-12-12T09:30:00Z') });
    const storage = new MemoryStorage();
    const { fetch, calls } = mockFetch(accepted);
    const client = configure(fetch, { storage });
    const event = await client.trackPaywallEvent(IMPRESSION);
    assert.match(event.id, UUID_V4);
    assert.equal(calls.length, 1);
    assert.equal(calls[0]!.method, 'POST');
    assert.equal(calls[0]!.url, `${BASE}/sdk/v1/events`);
    assert.equal(calls[0]!.headers['authorization'], 'Bearer mpk_test');
    assert.deepEqual(calls[0]!.body, {
      events: [
        {
          id: event.id,
          type: 'paywall_impression',
          appUserId: 'user_42',
          occurredAt: '2026-12-12T09:30:00.000Z',
          offeringId: 'default',
          paywallId: 'default',
          paywallVersion: 3,
          experimentId: 'exp_1',
          variant: 'b',
          locale: 'tr-TR',
        },
      ],
    });
    assert.deepEqual(queued(storage), []);
    assert.equal(await client.pendingPaywallEventCount(), 0);
  });

  it('crypto.randomUUID yoksa getRandomValues ile v4 üretir', async () => {
    const original = Object.getOwnPropertyDescriptor(globalThis, 'crypto')!;
    const real = globalThis.crypto;
    Object.defineProperty(globalThis, 'crypto', {
      configurable: true,
      value: { getRandomValues: <T extends ArrayBufferView>(array: T) => real.getRandomValues(array as never) },
    });
    try {
      const { fetch } = mockFetch(accepted);
      const ids = new Set<string>();
      const client = configure(fetch);
      for (let i = 0; i < 5; i++) ids.add((await client.trackPaywallEvent(IMPRESSION)).id);
      assert.equal(ids.size, 5);
      for (const id of ids) assert.match(id, UUID_V4);
    } finally {
      Object.defineProperty(globalThis, 'crypto', original);
    }
  });

  it('girdiyi doğrular: purchase_started packageId ister, zorunlu alanlar ve tür denetlenir', async () => {
    const { fetch, calls } = mockFetch(accepted);
    const client = configure(fetch);
    const invalid = (e: unknown) => isMonaryoError(e) && e.code === 'validation_failed' && e.status === 0;
    await assert.rejects(client.trackPaywallEvent({ ...IMPRESSION, type: 'purchase_started' }), invalid);
    await assert.rejects(client.trackPaywallEvent({ ...IMPRESSION, offeringId: '' }), invalid);
    await assert.rejects(client.trackPaywallEvent({ ...IMPRESSION, paywallId: undefined as unknown as string }), invalid);
    await assert.rejects(client.trackPaywallEvent({ ...IMPRESSION, type: 'paywall_click' as never }), invalid);
    await assert.rejects(client.trackPaywallEvent({ ...IMPRESSION, occurredAt: 'dün' }), invalid);
    await assert.rejects(client.trackPaywallEvent({ ...IMPRESSION, paywallVersion: 1.5 }), invalid);
    assert.equal(calls.length, 0);
    const started = await client.trackPaywallEvent({ type: 'purchase_started', offeringId: 'default', paywallId: 'default', packageId: '$annual' });
    assert.equal(started.packageId, '$annual');
    assert.equal('variant' in started, false, 'verilmeyen isteğe bağlı alanlar eklenmez');
  });

  it('paywall_survey_response surveyOption ister; öteki türlerde surveyOption gönderilmez', async () => {
    const { fetch, calls } = mockFetch(accepted);
    const client = configure(fetch);
    const invalid = (e: unknown) => isMonaryoError(e) && e.code === 'validation_failed' && e.fields?.['surveyOption'] !== undefined;
    const survey: PaywallEventInput = { ...IMPRESSION, type: 'paywall_survey_response' };
    await assert.rejects(client.trackPaywallEvent(survey), invalid);
    await assert.rejects(client.trackPaywallEvent({ ...survey, surveyOption: 'Too-Expensive' }), invalid);
    await assert.rejects(client.trackPaywallEvent({ ...survey, surveyOption: 'a'.repeat(33) }), invalid);
    await assert.rejects(client.trackPaywallEvent({ ...IMPRESSION, surveyOption: 'too_expensive' }), invalid);
    assert.equal(calls.length, 0);
    const event = await client.trackPaywallEvent({ ...survey, surveyOption: 'too_expensive' });
    assert.equal(event.type, 'paywall_survey_response');
    assert.equal(event.surveyOption, 'too_expensive');
    assert.equal(sentEvents(calls)[0]!.surveyOption, 'too_expensive', 'olay JSON gövdesinde surveyOption taşır');
    const impression = await client.trackPaywallEvent(IMPRESSION);
    assert.equal('surveyOption' in impression, false);
  });

  it('çevrimdışında kuyrukta tutar ve bağlantı gelince aynı id ile yeniden gönderir', async () => {
    const storage = new MemoryStorage();
    let online = false;
    const { fetch, calls } = mockFetch((call) => (online ? accepted(call) : offline(call)));
    const client = configure(fetch, { storage });
    const first = await client.trackPaywallEvent(IMPRESSION);
    const second = await client.trackPaywallEvent({ ...IMPRESSION, type: 'paywall_close' });
    assert.deepEqual(queued(storage).map((e) => e.id), [first.id, second.id]);

    online = true;
    const result = await client.flushPaywallEvents();
    assert.deepEqual(result, { sent: 2, dropped: 0, pending: 0 });
    const last = calls.at(-1)!;
    assert.deepEqual((last.body as { events: PaywallEvent[] }).events.map((e) => e.id), [first.id, second.id]);
    assert.deepEqual(queued(storage), []);
  });

  it('kuyruk depolamada kalıcıdır; yeni örnek açılışta bekleyenleri gönderir', async () => {
    const storage = new MemoryStorage();
    const down = mockFetch(offline);
    const event = await configure(down.fetch, { storage }).trackPaywallEvent(IMPRESSION);
    assert.equal(queued(storage).length, 1);

    const up = mockFetch(accepted);
    const client = configure(up.fetch, { storage });
    assert.equal(await client.pendingPaywallEventCount(), 0);
    assert.deepEqual(sentEvents(up.calls).map((e) => e.id), [event.id]);
  });

  it('429 ve 5xx yanıtında olayı tutar; diğer 4xx yanıtında düşürür', async () => {
    for (const status of [429, 503]) {
      const storage = new MemoryStorage();
      const { fetch } = mockFetch(() => json(status, { status, code: 'x' }));
      await configure(fetch, { storage }).trackPaywallEvent(IMPRESSION);
      assert.equal(queued(storage).length, 1, `status ${status}`);
    }
    const originalError = console.error;
    console.error = () => undefined;
    try {
      for (const status of [400, 401, 422]) {
        const storage = new MemoryStorage();
        const { fetch, calls } = mockFetch(() => json(status, { status, code: 'validation_failed' }));
        const client = configure(fetch, { storage });
        await client.trackPaywallEvent(IMPRESSION);
        assert.equal(queued(storage).length, 0, `status ${status}`);
        assert.equal(calls.length, 1, 'kalıcı hata yeniden denenmez');
      }
    } finally {
      console.error = originalError;
    }
  });

  it('kuyrukta en çok 100 olay tutar (en eskiler atılır) ve 50şerlik gruplar halinde gönderir', async () => {
    const storage = new MemoryStorage();
    let online = false;
    const { fetch, calls } = mockFetch((call) => (online ? accepted(call) : offline(call)));
    const client = configure(fetch, { storage });
    const ids: string[] = [];
    for (let i = 0; i < 105; i++) ids.push((await client.trackPaywallEvent(IMPRESSION)).id);
    const pending = queued(storage);
    assert.equal(pending.length, 100);
    assert.deepEqual(pending.map((e) => e.id), ids.slice(5));

    online = true;
    const before = calls.length;
    const result = await client.flushPaywallEvents();
    assert.deepEqual(result, { sent: 100, dropped: 0, pending: 0 });
    const batches = calls.slice(before).map((c) => (c.body as { events: unknown[] }).events.length);
    assert.deepEqual(batches, [50, 50]);
  });

  it('30 günlük sınıra yaklaşan eski olayları göndermeden düşürür', async () => {
    mock.timers.enable({ apis: ['Date'], now: Date.parse('2026-12-12T09:30:00Z') });
    const storage = new MemoryStorage();
    let online = false;
    const { fetch, calls } = mockFetch((call) => (online ? accepted(call) : offline(call)));
    const client = configure(fetch, { storage });
    const fresh = await client.trackPaywallEvent(IMPRESSION);
    // Önceki oturumdan kalmış 31 günlük olay kuyruğa doğrudan yazılır.
    const old = { ...fresh, id: '0b7f4d1e-6a3c-4e1b-9d2a-1f0c8e5b7a21', occurredAt: '2026-11-11T09:30:00.000Z' };
    storage.setItem(QUEUE_KEY, JSON.stringify([old, fresh]));
    online = true;
    const result = await client.flushPaywallEvents();
    assert.deepEqual(result, { sent: 1, dropped: 1, pending: 0 });
    assert.deepEqual(sentEvents(calls.slice(-1)).map((e) => e.id), [fresh.id], 'eski olay hiç gönderilmez');
  });

  it('renderPaywall gerçek istemciyle impression ve purchase_started gönderir', async () => {
    const { fetch, calls } = mockFetch((call) => (call.url.includes('/offerings') ? json(200, offeringsWithPaywall()) : accepted(call)));
    const client = configure(fetch);
    const offering = (await client.getOfferings()).current!;
    const { container, element } = createContainer();
    renderPaywall(element, offering, { monaryo: client });
    container.children[0]!.byClass('monaryo-paywall__cta')[0]!.click();
    await client.flushPaywallEvents();
    const events = sentEvents(calls);
    assert.deepEqual(events.map((e) => e.type), ['paywall_impression', 'purchase_started']);
    assert.equal(events[1]!.packageId, '$annual');
    assert.equal(events[0]!.paywallVersion, 3);
    assert.equal(events[0]!.locale, 'tr');
  });
});

describe('satın alma denemesi olayları (sözleşme 3.6.1)', () => {
  const FAILED: PurchaseEventInput = {
    type: 'purchase_failed',
    store: 'google',
    productId: 'premium_annual',
    errorCode: 'store_unavailable',
    storeCode: 'SERVICE_UNAVAILABLE(2)',
    offeringId: 'default',
    packageId: '$annual',
    paywallId: 'default',
    placement: 'onboarding',
    locale: 'tr-TR',
  };

  it('sözleşmedeki örnek olayı geçerli kimlikle gönderir', async () => {
    mock.timers.enable({ apis: ['Date'], now: Date.parse('2026-12-14T10:00:00Z') });
    const { fetch, calls } = mockFetch(accepted);
    const client = configure(fetch);
    const event: PurchaseEvent = await client.trackPaywallEvent(FAILED);
    assert.match(event.id, UUID_V4);
    assert.deepEqual(calls[0]!.body, {
      events: [
        {
          id: event.id,
          type: 'purchase_failed',
          appUserId: 'user_42',
          occurredAt: '2026-12-14T10:00:00.000Z',
          store: 'google',
          productId: 'premium_annual',
          errorCode: 'store_unavailable',
          storeCode: 'SERVICE_UNAVAILABLE(2)',
          offeringId: 'default',
          packageId: '$annual',
          paywallId: 'default',
          placement: 'onboarding',
          locale: 'tr-TR',
        },
      ],
    });
  });

  it('paywall bağlamı isteğe bağlıdır; restore_* ürün kimliği taşımaz', async () => {
    const { fetch, calls } = mockFetch(accepted);
    const client = configure(fetch);
    await client.trackPaywallEvent({ type: 'purchase_completed', store: 'stripe', productId: 'premium_monthly' });
    await client.trackPaywallEvent({ type: 'purchase_cancelled', store: 'apple', productId: 'com.acme.premium.annual', storeCode: 'StoreKitError.userCancelled' });
    await client.trackPaywallEvent({ type: 'purchase_pending', store: 'iyzico', productId: 'p'.repeat(255) });
    await client.trackPaywallEvent({ type: 'restore_completed', store: 'amazon' });
    await client.trackPaywallEvent({ type: 'restore_failed', store: 'test', errorCode: 'network_error' });
    const events = sentEvents(calls) as unknown as PurchaseEvent[];
    assert.deepEqual(events.map((event) => event.type), ['purchase_completed', 'purchase_cancelled', 'purchase_pending', 'restore_completed', 'restore_failed']);
    assert.deepEqual(Object.keys(events[0]!).sort(), ['appUserId', 'id', 'occurredAt', 'productId', 'store', 'type']);
    assert.equal(events[1]!.storeCode, 'StoreKitError.userCancelled');
    assert.equal('productId' in events[3]!, false);
    assert.equal(events[4]!.errorCode, 'network_error');
  });

  it('girdiyi sözleşmedeki store, productId, errorCode ve storeCode kurallarıyla doğrular', async () => {
    const { fetch, calls } = mockFetch(accepted);
    const client = configure(fetch);
    const base = { type: 'purchase_completed', store: 'stripe', productId: 'premium_monthly' } as const;
    const invalid: Array<[string, unknown]> = [
      ['store', { ...base, store: undefined }],
      ['store', { ...base, store: 'paypal' }],
      ['productId', { type: 'purchase_completed', store: 'stripe' }],
      ['productId', { ...base, productId: '' }],
      ['productId', { ...base, productId: 'p'.repeat(256) }],
      ['productId', { type: 'restore_completed', store: 'test', productId: 'premium_monthly' }],
      ['productId', { type: 'restore_failed', store: 'test', productId: 'premium_monthly', errorCode: 'network_error' }],
      ['errorCode', { ...base, type: 'purchase_failed' }],
      ['errorCode', { type: 'restore_failed', store: 'test' }],
      ['errorCode', { ...base, errorCode: 'store_problem' }],
      ['errorCode', { ...base, type: 'purchase_cancelled', errorCode: 'cancelled' }],
      ['errorCode', { type: 'restore_completed', store: 'test', errorCode: 'network_error' }],
      ['errorCode', { ...base, type: 'purchase_failed', errorCode: 'Store Problem' }],
      ['errorCode', { ...base, type: 'purchase_failed', errorCode: 'x' }],
      ['errorCode', { ...base, type: 'purchase_failed', errorCode: `a${'b'.repeat(48)}` }],
      ['errorCode', { ...base, type: 'purchase_failed', errorCode: 7 }],
      ['storeCode', { ...base, storeCode: 'a'.repeat(81) }],
      ['storeCode', { ...base, storeCode: 'ödeme reddedildi' }],
      ['storeCode', { ...base, storeCode: 'satır\nsonu' }],
      ['storeCode', { ...base, storeCode: '' }],
      ['paywallVersion', { ...base, paywallVersion: 1.5 }],
      ['packageId', { ...base, packageId: '' }],
      ['occurredAt', { ...base, occurredAt: 'dün' }],
    ];
    for (const [field, input] of invalid) {
      await assert.rejects(
        client.trackPaywallEvent(input as PurchaseEventInput),
        (e: unknown) => isMonaryoError(e) && e.code === 'validation_failed' && e.status === 0 && e.fields?.[field] !== undefined,
        `${field}: ${JSON.stringify(input)}`,
      );
    }
    assert.equal(calls.length, 0, 'geçersiz olay kuyruğa alınmaz');
    await client.trackPaywallEvent({ ...base, type: 'purchase_failed', errorCode: `a${'b'.repeat(47)}`, storeCode: 'a'.repeat(80) });
    assert.equal(calls.length, 1);
  });

  it('kuyrukta paywall olaylarıyla birlikte kalıcıdır', async () => {
    const storage = new MemoryStorage();
    const down = mockFetch(offline);
    const client = configure(down.fetch, { storage });
    await client.trackPaywallEvent(IMPRESSION);
    const event = await client.trackPaywallEvent(FAILED);
    assert.equal(await client.pendingPaywallEventCount(), 2);

    const up = mockFetch(accepted);
    const next = configure(up.fetch, { storage });
    assert.deepEqual(await next.flushPaywallEvents(), { sent: 0, dropped: 0, pending: 0 });
    const sent = sentEvents(up.calls);
    assert.deepEqual(sent.map((item) => item.type), ['paywall_impression', 'purchase_failed']);
    assert.deepEqual(sent[1], event);
  });
});

describe('getOfferings: sorgu parametreleri ve önbellek', () => {
  it('configure ile verilen country ve appVersion sorguya eklenir', async () => {
    const { fetch, calls } = mockFetch(json(200, offeringsWithPaywall()));
    await configure(fetch, { country: 'tr', appVersion: ' 1.4.0 ' }).getOfferings();
    assert.equal(calls[0]!.url, `${BASE}/sdk/v1/offerings?appUserId=user_42&country=TR&appVersion=1.4.0`);
  });

  it('çağrı parametresi yapılandırmayı geçersiz kılar; null göndermez', async () => {
    const { fetch, calls } = mockFetch(() => json(200, offeringsWithPaywall()));
    const client = configure(fetch, { country: 'TR', appVersion: '1.4.0' });
    await client.getOfferings({ country: 'DE' });
    await client.getOfferings({ country: null, appVersion: null });
    assert.equal(calls[0]!.url, `${BASE}/sdk/v1/offerings?appUserId=user_42&country=DE&appVersion=1.4.0`);
    assert.equal(calls[1]!.url, `${BASE}/sdk/v1/offerings?appUserId=user_42`);
  });

  it('geçersiz country ya da appVersion validation_failed olur', async () => {
    const { fetch } = mockFetch(json(200, offeringsWithPaywall()));
    assert.throws(() => configure(fetch, { country: 'TUR' }), (e: unknown) => isMonaryoError(e) && e.code === 'validation_failed');
    const client = configure(fetch);
    await assert.rejects(client.getOfferings({ country: '1' }), (e: unknown) => isMonaryoError(e) && e.code === 'validation_failed');
    await assert.rejects(client.getOfferings({ appVersion: '' }), (e: unknown) => isMonaryoError(e) && e.code === 'validation_failed');
  });

  it('tarayıcıda country navigator dil etiketinin bölgesinden alınır; Node ortamında gönderilmez', async () => {
    const node = mockFetch(json(200, offeringsWithPaywall()));
    await configure(node.fetch).getOfferings();
    assert.equal(node.calls[0]!.url, `${BASE}/sdk/v1/offerings?appUserId=user_42`);

    const g = globalThis as Record<string, unknown>;
    const navigatorDescriptor = Object.getOwnPropertyDescriptor(globalThis, 'navigator');
    g['window'] = globalThis;
    g['document'] = {};
    Object.defineProperty(globalThis, 'navigator', { configurable: true, value: { languages: ['tr', 'tr-TR'], language: 'tr' } });
    try {
      const browser = mockFetch(json(200, offeringsWithPaywall()));
      await configure(browser.fetch).getOfferings();
      assert.equal(browser.calls[0]!.url, `${BASE}/sdk/v1/offerings?appUserId=user_42&country=TR`);
      const disabled = mockFetch(json(200, offeringsWithPaywall()));
      await configure(disabled.fetch, { country: null }).getOfferings();
      assert.equal(disabled.calls[0]!.url, `${BASE}/sdk/v1/offerings?appUserId=user_42`);
    } finally {
      delete g['window'];
      delete g['document'];
      if (navigatorDescriptor) Object.defineProperty(globalThis, 'navigator', navigatorDescriptor);
    }
  });

  it('paywall belgesiyle son yanıtı saklar; ağ yoksa (yeni örnekte bile) önbellekten döner', async () => {
    mock.timers.enable({ apis: ['Date'], now: 1_000_000 });
    const storage = new MemoryStorage();
    const online = mockFetch(json(200, offeringsWithPaywall()));
    const first = await configure(online.fetch, { storage }).getOfferings();
    assert.ok(first.current!.paywall!.document);

    mock.timers.tick(CACHE_TTL_MS * 10);
    const down = mockFetch(offline);
    const cached = await configure(down.fetch, { storage }).getOfferings();
    assert.equal(down.calls.length, 1, 'süresi geçmiş önbellek önce ağı dener');
    assert.deepEqual(cached, first);
    const { container, element } = createContainer();
    renderPaywall(element, cached.current!);
    assert.equal(container.children[0]!.byTag('h2')[0]!.textContent, "Premium'a geç");
  });

  it('taze önbellek yalnız aynı country/appVersion sorgusunda kullanılır', async () => {
    const { fetch, calls } = mockFetch(() => json(200, offeringsWithPaywall()));
    const client = configure(fetch, { country: 'TR' });
    await client.getOfferings();
    await client.getOfferings();
    assert.equal(calls.length, 1);
    await client.getOfferings({ country: 'DE' });
    assert.equal(calls.length, 2);
    await client.getOfferings({ country: 'DE' });
    assert.equal(calls.length, 2);
  });
});
