import { afterEach, describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { MemoryStorage, Monaryo, formatWebPrice, isMonaryoError, renderPaywall, webPaywallPrices } from '@monaryo/sdk';
import type { CustomerInfo, MonaryoStorage, Offering, Package, PaywallEvent, PurchaseEvent, PurchaseResult } from '@monaryo/sdk';
import { MonaryoServer } from '@monaryo/sdk/server';
import { createContainer, type FakeElement } from './dom.ts';
import { fixture, json, mockFetch, offeringsWithPaywall, offline, subscriberFor, type RecordedCall, type Responder } from './helpers.ts';
import { randomSigner, signedJson } from './signing.ts';

const BASE = 'http://localhost:8080';
const PAGE = 'https://app.acme.com/fiyatlar?kampanya=1#paketler';
const CHECKOUT_URL = 'https://checkout.stripe.com/c/pay_1';
const RECORD_KEY = 'monaryo.checkout';

const WEB = { productId: 'premium_monthly', provider: 'stripe', priceMicros: 9990000, currency: 'USD', period: 'P1M', trialPeriod: 'P7D' };
const PKG: Package = {
  identifier: '$monthly',
  packageType: 'monthly',
  offeringIdentifier: 'default',
  platformProductIds: {},
  webProduct: WEB,
};

/** `globalThis.window` yerine geçen küçük tarayıcı; testten sonra geri alınır. */
function installBrowser(href = PAGE, extra: Record<string, unknown> = {}) {
  const assigned: string[] = [];
  const listeners = new Map<string, Set<(event: any) => void>>();
  const channels: FakeChannel[] = [];
  class FakeChannel {
    onmessage: ((event: { data: unknown }) => void) | null = null;
    closed = false;
    constructor() {
      channels.push(this);
    }
    postMessage(data: unknown) {
      for (const other of channels) if (other !== this && !other.closed) other.onmessage?.({ data });
    }
    close() {
      this.closed = true;
    }
  }
  const view: any = {
    location: { href, assign: (url: string) => assigned.push(url) },
    history: { state: { k: 1 }, replaceState: (_s: unknown, _t: string, url: string) => (view.location.href = url) },
    document: { focused: true, hasFocus: () => view.document.focused },
    navigator: { language: 'tr-TR' },
    addEventListener: (type: string, fn: (event: any) => void) => {
      if (!listeners.has(type)) listeners.set(type, new Set());
      listeners.get(type)!.add(fn);
    },
    removeEventListener: (type: string, fn: (event: any) => void) => listeners.get(type)?.delete(fn),
    BroadcastChannel: FakeChannel,
    ...extra,
  };
  (globalThis as any).window = view;
  return { view, assigned, channels, emit: (type: string, event: unknown) => [...(listeners.get(type) ?? [])].forEach((fn) => fn(event)) };
}

function fakePopup() {
  const popup = { closed: false, opener: {} as unknown, location: { href: '' }, close: () => void (popup.closed = true), focus() {} };
  return popup;
}

const originalWindow = (globalThis as any).window;
afterEach(() => {
  (globalThis as any).window = originalWindow;
});

interface FakeSession {
  id: string;
  status: string;
  owner: string;
  key: string;
}

/** Sözleşme 3.11'deki uçları bellekte uygulayan sahte sunucu. */
function checkoutServer(options: { create?: Responder[]; read?: Responder[]; statuses?: string[] } = {}) {
  const sessions: FakeSession[] = [];
  const bodyOf = (session: FakeSession) => ({
    checkout: {
      id: session.id,
      provider: 'stripe',
      status: session.status,
      url: CHECKOUT_URL,
      expiresAt: '2026-12-13T11:00:00Z',
      productId: 'premium_monthly',
      transactionId: session.status === 'completed' ? 'sub_1' : null,
    },
    ...(session.status === 'completed' ? webSubscriber(session.owner) : {}),
  });
  const { fetch, calls } = mockFetch((call) => {
    const url = new URL(call.url);
    if (url.pathname === '/sdk/v1/checkouts' && call.method === 'POST') {
      const override = options.create?.shift();
      const key = call.headers['idempotency-key']!;
      let session = sessions.find((item) => item.key === key);
      if (override) {
        // Yanıt kaybolsa da sunucu oturumu açmış olabilir.
        if (!session && override === offline) sessions.push({ id: `chk_${sessions.length + 1}`, status: 'open', owner: (call.body as any).appUserId, key });
        return override(call);
      }
      if (!session) {
        session = { id: `chk_${sessions.length + 1}`, status: 'open', owner: (call.body as any).appUserId, key };
        sessions.push(session);
      }
      return json(201, bodyOf(session));
    }
    const match = /^\/sdk\/v1\/checkouts\/(.+)$/.exec(url.pathname);
    if (match) {
      const override = options.read?.shift();
      if (override) return override(call);
      const session = sessions.find((item) => item.id === match[1] && item.owner === url.searchParams.get('appUserId'));
      if (!session) return json(404, { status: 404, code: 'checkout_not_found' });
      if (options.statuses?.length) session.status = options.statuses.shift()!;
      return json(200, bodyOf(session));
    }
    if (url.pathname.startsWith('/sdk/v1/subscribers/')) return json(200, subscriberFor(decodeURIComponent(url.pathname.split('/')[4]!)));
    return json(200, { accepted: 1 });
  });
  const of = (method: string) => calls.filter((call) => call.method === method && call.url.includes('/checkouts'));
  return { fetch, calls, sessions, creates: () => of('POST'), reads: () => of('GET') };
}

function webSubscriber(appUserId: string): any {
  const body = subscriberFor(appUserId) as any;
  body.subscriber.requestedAt = '2030-01-01T00:00:00Z';
  body.subscriber.subscriptions = [
    {
      productId: 'premium_monthly', store: 'stripe', status: 'active', periodType: 'trial', purchasedAt: '2026-12-13T10:00:00Z',
      originalPurchasedAt: '2026-12-13T10:00:00Z', expiresAt: '2027-01-13T10:00:00Z', willRenew: true, isSandbox: false, priceMicros: 9990000, currency: 'USD',
    },
  ];
  return body;
}

function configure(fetch: any, extra: Partial<Parameters<typeof Monaryo.configure>[0]> = {}) {
  return Monaryo.configure({
    apiKey: 'mpk_test', baseUrl: BASE, appUserId: 'user_42', fetch, storage: new MemoryStorage(), retryBaseDelayMs: 1,
    entitlementVerification: 'disabled', checkoutPollIntervalMs: 5, checkoutPollTimeoutMs: 2000, country: null, ...extra,
  });
}

const code = (expected: string, detail?: string) => (error: unknown) =>
  isMonaryoError(error) && error.code === expected && (detail === undefined || error.detail === detail);
const settle = (ms = 20) => new Promise((resolve) => setTimeout(resolve, ms));
/** Sunucuya gönderilen olaylar (gönderim sırasıyla). */
const sentEvents = (calls: RecordedCall[]) =>
  calls.filter((call) => call.url.endsWith('/sdk/v1/events')).flatMap((call) => (call.body as { events: Array<PurchaseEvent | PaywallEvent> }).events);
const record = (storage: MonaryoStorage) => JSON.parse((storage.getItem(RECORD_KEY) as string | null) ?? 'null');

function offeringsWithWeb(web: unknown = WEB) {
  const body = fixture('offerings.json');
  body.offerings[0].packages[1].products = { apple: { productId: 'com.acme.premium.monthly' }, google: null, web };
  return body;
}

describe('web ürünü (products.web)', () => {
  it('web fiyatını ve ürününü pakete ekler; web ürünü olmayan paket değişmez', async () => {
    const { fetch } = mockFetch(json(200, offeringsWithWeb()));
    const [annual, monthly] = (await configure(fetch).getOfferings()).current!.packages;
    assert.equal('webProduct' in annual!, false);
    assert.equal(annual!.product, undefined);
    assert.deepEqual(monthly!.webProduct, WEB);
    assert.equal(monthly!.product!.price, 9.99);
    assert.equal(monthly!.product!.identifier, 'premium_monthly');
    assert.equal(monthly!.product!.subscriptionPeriod, 'P1M');
    assert.equal(monthly!.product!.isTestStoreProduct, false);
    assert.match(monthly!.product!.displayPrice!, /9[.,]99/);
  });

  it('null, eksik ya da bozuk web alanı teklifi bozmaz; bilinmeyen sağlayıcı korunur', async () => {
    for (const web of [null, 'x', { productId: 'p' }, { ...WEB, priceMicros: '9' }, { ...WEB, priceMicros: -1 }]) {
      const { fetch } = mockFetch(json(200, offeringsWithWeb(web)));
      assert.equal((await configure(fetch).getOfferings()).current!.packages[1]!.webProduct, undefined, String(JSON.stringify(web)));
    }
    const { fetch } = mockFetch(json(200, offeringsWithWeb({ ...WEB, provider: 'mollie', period: null, trialPeriod: null })));
    const pkg = (await configure(fetch).getOfferings()).current!.packages[1]!;
    assert.equal(pkg.webProduct!.provider, 'mollie');
    assert.equal(pkg.webProduct!.period, null);
  });

  it('abone yanıtındaki yeni ve bilinmeyen mağazalar ayrıştırılır', async () => {
    const body = subscriberFor('user_42') as any;
    body.subscriber.subscriptions = ['stripe', 'paddle', 'iyzico', 'mollie'].map((store) => ({ ...body.subscriber.subscriptions[0], store }));
    const { fetch } = mockFetch(json(200, body));
    assert.deepEqual((await configure(fetch).getCustomerInfo()).subscriptions.map((item) => item.store), ['stripe', 'paddle', 'iyzico', 'mollie']);
  });

  it('paywall fiyat metinleri yerel ayara göre üretilir', () => {
    const offering: Offering = {
      identifier: 'default', description: '', metadata: {},
      packages: [
        { ...PKG, identifier: '$annual', webProduct: { ...WEB, priceMicros: 399990000, currency: 'TRY', period: 'P1Y', trialPeriod: 'P1W' } },
        { ...PKG, webProduct: { ...WEB, trialPeriod: null } },
        { ...PKG, identifier: 'quarter', webProduct: { ...WEB, period: 'P3M', priceMicros: 30000000 } },
        { ...PKG, identifier: '$lifetime', webProduct: { ...WEB, period: null, trialPeriod: null } },
      ],
    };
    const tr = webPaywallPrices(offering, 'tr');
    assert.deepEqual(tr['$annual'], { price: '₺399,99', period: 'yıl', productName: '1 yıl', pricePerMonth: '₺33,33/ay', trialDays: 7 });
    assert.equal(tr['$monthly']!.pricePerMonth, undefined);
    assert.equal(tr['$monthly']!.trialDays, undefined);
    assert.equal(tr['$lifetime']!.period, '');
    const en = webPaywallPrices(offering, 'en');
    assert.equal(en['quarter']!.period, '3 months');
    assert.equal(en['quarter']!.pricePerMonth, '$10.00/month');
    assert.equal(formatWebPrice(1000000, 'JPY', 'en'), '¥1');
    assert.equal(formatWebPrice(1500000, 'geçersiz', 'en'), '1.50 geçersiz');
  });
});

describe('web ödemesi: aynı sekme', () => {
  it('oturum açar, sağlayıcıya gider ve dönüşte resumeCheckout sonucu verir', async () => {
    const storage = new MemoryStorage();
    const server = checkoutServer();
    const browser = installBrowser();
    const controller = new AbortController();
    const purchase = configure(server.fetch, { storage }).purchase(PKG, { signal: controller.signal });
    await settle();
    assert.deepEqual(browser.assigned, [CHECKOUT_URL]);
    const call = server.creates()[0]!;
    assert.deepEqual(call.body, {
      appUserId: 'user_42', productId: 'premium_monthly', presentedOfferingId: 'default', successUrl: PAGE,
      cancelUrl: 'https://app.acme.com/fiyatlar?kampanya=1&monaryo_checkout_result=cancelled#paketler', locale: 'tr-TR',
    });
    assert.equal(record(storage).idempotencyKey, call.headers['idempotency-key']);
    assert.equal(record(storage).checkoutId, 'chk_1');
    controller.abort();
    await assert.rejects(purchase, code('purchase_cancelled'));

    // Sayfa dönüş adresiyle yeniden açılır; bildirim henüz gelmemiştir.
    server.sessions[0]!.status = 'processing';
    const back = installBrowser('https://app.acme.com/fiyatlar?kampanya=1&monaryo_checkout=chk_1#paketler');
    const client = configure(server.fetch, { storage });
    const seen: CustomerInfo[] = [];
    client.subscribe((info) => seen.push(info));
    setTimeout(() => (server.sessions[0]!.status = 'completed'), 15);
    const result = await client.resumeCheckout();
    assert.equal(result!.status, 'completed');
    assert.equal(result!.purchase!.transaction.store, 'stripe');
    assert.equal(result!.purchase!.transaction.transactionId, 'sub_1');
    assert.equal(result!.purchase!.transaction.expiresAt, '2027-01-13T10:00:00Z');
    assert.equal(result!.purchase!.productIdentifier, 'premium_monthly');
    assert.equal(seen.length, 1);
    assert.equal(back.view.location.href, PAGE, 'dönüş parametresi adres çubuğundan kaldırılır');
    assert.equal(record(storage), null);
    const reads = server.reads().length;
    assert.equal(await client.resumeCheckout(), result, 'ikinci çağrı aynı sonucu verir');
    assert.equal(server.reads().length, reads);
  });

  it('dönüş parametresi tek başına başarı sayılmaz', async () => {
    const server = checkoutServer();
    const browser = installBrowser(`${'https://app.acme.com/tamam'}?monaryo_checkout=chk_sahte`);
    const client = configure(server.fetch);
    assert.equal(await client.resumeCheckout(), null);
    assert.equal(browser.view.location.href, 'https://app.acme.com/tamam');
    server.sessions.push({ id: 'chk_1', status: 'open', owner: 'user_42', key: 'k' });
    installBrowser('https://app.acme.com/tamam?monaryo_checkout=chk_1');
    const waiting = await configure(server.fetch, { checkoutPollTimeoutMs: 20 }).resumeCheckout();
    assert.equal(waiting!.status, 'pending');
    assert.equal(waiting!.customerInfo, null);
  });

  it('başka aboneye ait oturum sonuç vermez', async () => {
    const server = checkoutServer();
    server.sessions.push({ id: 'chk_1', status: 'completed', owner: 'user_7', key: 'k' });
    installBrowser('https://app.acme.com/?monaryo_checkout=chk_1');
    assert.equal(await configure(server.fetch).resumeCheckout(), null);
  });

  it('cancelUrl dönüşü: açık oturum vazgeçme, ödenmiş oturum başarıdır', async () => {
    const server = checkoutServer();
    server.sessions.push({ id: 'chk_1', status: 'open', owner: 'user_42', key: 'k' });
    const href = 'https://app.acme.com/?monaryo_checkout=chk_1&monaryo_checkout_result=cancelled';
    const browser = installBrowser(href);
    assert.equal((await configure(server.fetch).resumeCheckout())!.status, 'cancelled');
    assert.equal(browser.view.location.href, 'https://app.acme.com/');
    server.sessions[0]!.status = 'completed';
    installBrowser(href);
    assert.equal((await configure(server.fetch).resumeCheckout())!.status, 'completed');
  });

  it('tarayıcının geri düğmesi (bfcache) bekleyen purchase çağrısını iptal sonucuyla bitirir', async () => {
    const server = checkoutServer();
    const browser = installBrowser();
    const purchase = configure(server.fetch, { checkoutPollIntervalMs: 60_000 }).purchase(PKG);
    const rejected = assert.rejects(purchase, code('purchase_cancelled'));
    await settle();
    browser.emit('pageshow', { persisted: true });
    await rejected;
  });

  it('sekme kapanıp açılınca yarım kalan oturum bir kez sorulur, yeniden satın almada aynı oturum kullanılır', async () => {
    const storage = new MemoryStorage();
    const server = checkoutServer();
    installBrowser();
    const first = new AbortController();
    const abandoned = configure(server.fetch, { storage }).purchase(PKG, { signal: first.signal });
    await settle();
    first.abort();
    await assert.rejects(abandoned, code('purchase_cancelled'));

    const browser = installBrowser();
    const client = configure(server.fetch, { storage });
    assert.equal((await client.resumeCheckout())!.status, 'pending');
    const second = new AbortController();
    const again = client.purchase(PKG, { signal: second.signal });
    await settle();
    assert.equal(server.creates().length, 1, 'ikinci ödeme oturumu açılmaz');
    assert.deepEqual(browser.assigned, [CHECKOUT_URL]);
    second.abort();
    await assert.rejects(again, code('purchase_cancelled'));

    // Bu arada ödeme yapılmışsa yeniden ödeme istenmez.
    server.sessions[0]!.status = 'completed';
    const result = await client.purchase(PKG);
    assert.equal(result.transaction.transactionId, 'sub_1');
    assert.equal(server.creates().length, 1);
    assert.equal(browser.assigned.length, 1);
  });

  it('süresi dolan oturumun yerine yeni anahtarla yeni oturum açılır', async () => {
    const storage = new MemoryStorage();
    const server = checkoutServer();
    installBrowser();
    const client = configure(server.fetch, { storage });
    for (const status of ['expired', 'open']) {
      const controller = new AbortController();
      const purchase = client.purchase(PKG, { signal: controller.signal });
      await settle();
      controller.abort();
      await assert.rejects(purchase, code('purchase_cancelled'));
      server.sessions[0]!.status = status === 'expired' ? 'expired' : server.sessions[0]!.status;
    }
    assert.equal(server.sessions.length, 2);
    const [a, b] = server.creates().map((call) => call.headers['idempotency-key']);
    assert.notEqual(a, b);
  });

  it('Idempotency-Key istekten önce saklanır; ağ hatasında ve sayfa yenilenince aynısı gider', async () => {
    const storage = new MemoryStorage();
    const server = checkoutServer({ create: [offline, offline, offline] });
    installBrowser();
    await assert.rejects(configure(server.fetch, { storage }).purchase(PKG), (error: unknown) => {
      assert.ok(isMonaryoError(error));
      assert.equal(error.code, 'network_error');
      assert.equal(error.idempotencyKey, record(storage).idempotencyKey);
      return true;
    });
    installBrowser();
    const controller = new AbortController();
    const retry = configure(server.fetch, { storage }).purchase(PKG, { signal: controller.signal });
    await settle();
    assert.equal(new Set(server.creates().map((call) => call.headers['idempotency-key'])).size, 1);
    assert.equal(server.sessions.length, 1, 'sunucuda tek oturum vardır');
    controller.abort();
    await assert.rejects(retry, code('purchase_cancelled'));
  });

  it('checkout_in_progress kesin ret değildir: aynı anahtarla yeniden denenir, anahtar korunur', async () => {
    const storage = new MemoryStorage();
    const busy: Responder = () => json(409, { status: 409, code: 'checkout_in_progress' });
    const server = checkoutServer({ create: Array.from({ length: 8 }, () => busy) });
    const browser = installBrowser();
    const client = configure(server.fetch, { storage });
    await assert.rejects(client.purchase(PKG), code('checkout_in_progress'));
    assert.equal(server.creates().length, 6);
    const controller = new AbortController();
    const purchase = client.purchase(PKG, { signal: controller.signal });
    for (let i = 0; i < 200 && browser.assigned.length === 0; i++) await new Promise((resolve) => setTimeout(resolve, 5));
    assert.equal(browser.assigned.length, 1);
    assert.equal(new Set(server.creates().map((call) => call.headers['idempotency-key'])).size, 1);
    controller.abort();
    await assert.rejects(purchase, code('purchase_cancelled'));
  });

  it('tarayıcı dili sunucunun kabul ettiği biçime indirgenir', async () => {
    for (const [language, sent] of [['tr-TR', 'tr-TR'], ['zh-Hans-CN', 'zh-Hans'], ['ca-valencia', 'ca'], ['fil-PH', undefined]] as const) {
      const server = checkoutServer();
      const { view } = installBrowser();
      view.navigator.language = language;
      const controller = new AbortController();
      const purchase = configure(server.fetch).purchase(PKG, { signal: controller.signal });
      await settle();
      assert.equal((server.creates()[0]!.body as any).locale, sent);
      controller.abort();
      await assert.rejects(purchase, code('purchase_cancelled'));
    }
  });

  it('kesin ret kodları taşınır, anahtar bırakılır ve alıcı bilgisi saklanmaz', async () => {
    const storage = new MemoryStorage();
    const reject = (status: number, name: string, fields?: unknown): Responder => () => json(status, { status, code: name, fields });
    const server = checkoutServer({
      create: [reject(422, 'buyer_required', { phone: 'required' }), reject(409, 'already_subscribed'), reject(422, 'return_url_not_allowed'), reject(409, 'web_payments_not_configured')],
    });
    const browser = installBrowser();
    const client = configure(server.fetch, { storage });
    await assert.rejects(client.purchase(PKG), (e: unknown) => isMonaryoError(e) && e.code === 'buyer_required' && e.fields!['phone'] === 'required');
    assert.equal(record(storage), null);
    for (const name of ['already_subscribed', 'return_url_not_allowed', 'web_payments_not_configured']) await assert.rejects(client.purchase(PKG), code(name));
    const controller = new AbortController();
    const purchase = client.purchase(PKG, { signal: controller.signal, buyer: { email: ' ada@example.com ', phone: '' } });
    await settle();
    assert.deepEqual((server.creates().at(-1)!.body as any).buyer, { email: 'ada@example.com' });
    assert.equal(String(storage.getItem(RECORD_KEY)).includes('ada@'), false);
    assert.equal(browser.assigned.length, 1);
    controller.abort();
    await assert.rejects(purchase, code('purchase_cancelled'));
  });

  it('kupon kodunu kırpıp gönderir, boşsa göndermez; kupon hatası coupon_… koduyla döner', async () => {
    const storage = new MemoryStorage();
    const server = checkoutServer({
      create: [() => json(422, { status: 422, code: 'coupon_expired' })],
    });
    installBrowser();
    const client = configure(server.fetch, { storage });
    await assert.rejects(client.purchase(PKG, { couponCode: ' yaz25 ' }), (e: unknown) => isMonaryoError(e) && e.code === 'coupon_expired' && e.status === 422);
    assert.equal((server.creates()[0]!.body as any).couponCode, 'yaz25', 'kırpılır, büyük harfe çevrilmez');
    assert.equal(record(storage), null, 'kupon reddedilince oturum açılmaz ve anahtar bırakılır');

    for (const couponCode of ['   ', '', undefined]) {
      const controller = new AbortController();
      const purchase = client.purchase(PKG, { signal: controller.signal, couponCode });
      await settle();
      assert.equal('couponCode' in (server.creates().at(-1)!.body as any), false);
      controller.abort();
      await assert.rejects(purchase, code('purchase_cancelled'));
    }
    await assert.rejects(client.purchase(PKG, { couponCode: 25 as unknown as string }), code('validation_failed'));
  });

  it('logOut yarım kalan oturumu bırakır', async () => {
    const storage = new MemoryStorage();
    storage.setItem(RECORD_KEY, JSON.stringify({ idempotencyKey: 'k', appUserId: 'user_42', fingerprint: 'f', createdAt: Date.now(), checkoutId: 'chk_1' }));
    const server = checkoutServer();
    server.sessions.push({ id: 'chk_1', status: 'open', owner: 'user_42', key: 'k' });
    const client = configure(server.fetch, { storage });
    await client.logOut();
    assert.equal(record(storage), null);
  });

  it('çıkıştan sonra önceki kullanıcının ödeme sonucu döndürülmez', async () => {
    const server = checkoutServer();
    server.sessions.push({ id: 'chk_1', status: 'completed', owner: 'user_42', key: 'k' });
    installBrowser('https://app.acme.com/?monaryo_checkout=chk_1');
    const client = configure(server.fetch);
    assert.equal((await client.resumeCheckout())!.status, 'completed');
    await client.logOut();
    assert.equal(await client.resumeCheckout(), null);
  });

  it('ödeme sürerken giriş yapılırsa oturum açan kimlikle sorulur, geçerli kimliğin hakları döner', async () => {
    const storage = new MemoryStorage();
    storage.setItem(RECORD_KEY, JSON.stringify({ idempotencyKey: 'k', appUserId: 'user_old', fingerprint: 'f', createdAt: Date.now(), checkoutId: 'chk_1' }));
    const server = checkoutServer();
    server.sessions.push({ id: 'chk_1', status: 'completed', owner: 'user_old', key: 'k' });
    installBrowser('https://app.acme.com/?monaryo_checkout=chk_1');
    const result = await configure(server.fetch, { storage }).resumeCheckout();
    assert.equal(result!.customerInfo!.appUserId, 'user_42');
  });

  it('https olmayan sağlayıcı adresine gidilmez; web fiyatı yoksa store_not_available', async () => {
    const evil: Responder = () =>
      json(201, { checkout: { id: 'chk_1', provider: 'stripe', status: 'open', url: 'javascript:alert(1)', expiresAt: null, productId: 'p', transactionId: null } });
    const server = checkoutServer({ create: [evil] });
    const browser = installBrowser();
    const client = configure(server.fetch);
    await assert.rejects(client.purchase(PKG), code('unexpected_response'));
    assert.equal(browser.assigned.length, 0);
    await assert.rejects(client.purchase({ ...PKG, webProduct: undefined } as never), code('store_not_available'));
    (globalThis as any).window = undefined;
    await assert.rejects(client.purchase(PKG), code('store_not_available'));
    await assert.rejects(configure(server.fetch, { openCheckoutUrl: () => undefined }).purchase(PKG, { successUrl: '/tamam' }), code('validation_failed'));
    assert.throws(() => configure(server.fetch, { checkout: 'modal' as never }), code('configuration_error'));
    installBrowser('file:///app/index.html');
    await assert.rejects(client.purchase(PKG), code('configuration_error'));
  });
});

describe('web ödemesi: yeni pencere ve sistem tarayıcısı', () => {
  it('pencereyi tıklama anında açar, sonucu aynı sayfada bekler ve pencereyi kapatır', async () => {
    const popup = fakePopup();
    const opened: string[] = [];
    const server = checkoutServer({ statuses: ['open', 'processing', 'completed'] });
    const browser = installBrowser(PAGE, { open: (_url: string, name: string) => (opened.push(name), popup) });
    const promise = configure(server.fetch, { checkout: 'popup' }).purchase(PKG);
    assert.equal(opened.length, 1, 'pencere ilk awaitten önce açılır');
    assert.equal(popup.opener, null);
    const result = await promise;
    assert.equal(popup.location.href, CHECKOUT_URL);
    assert.equal(popup.closed, true);
    assert.equal(browser.assigned.length, 0);
    assert.equal(result.customerInfo.appUserId, 'user_42');
    const body = server.creates()[0]!.body as any;
    assert.equal(new URL(body.successUrl).searchParams.get('monaryo_checkout_popup'), '1');
    assert.equal(new URL(body.cancelUrl).searchParams.get('monaryo_checkout_result'), 'cancelled');
  });

  it('popup engellenirse aynı sekmede sürer', async () => {
    const server = checkoutServer();
    const browser = installBrowser(PAGE, { open: () => null });
    const controller = new AbortController();
    const promise = configure(server.fetch).purchase(PKG, { checkout: 'popup', signal: controller.signal });
    await settle();
    assert.deepEqual(browser.assigned, [CHECKOUT_URL]);
    assert.equal((server.creates()[0]!.body as any).successUrl, PAGE);
    controller.abort();
    await assert.rejects(promise, code('purchase_cancelled'));
  });

  it('pencere kapatılırsa vazgeçme; odak bu sayfada değilken kapalı görünen pencere beklenir', async () => {
    const popup = fakePopup();
    const server = checkoutServer();
    const browser = installBrowser(PAGE, { open: () => popup });
    browser.view.document.focused = false;
    const promise = configure(server.fetch, { checkout: 'popup' }).purchase(PKG);
    let finished = false;
    const rejected = assert.rejects(promise, code('purchase_cancelled')).then(() => (finished = true));
    await settle();
    popup.closed = true;
    await settle(40);
    assert.equal(finished, false, 'COOP nedeniyle kapalı görünen pencere vazgeçme sayılmaz');
    browser.view.document.focused = true;
    await rejected;
  });

  it('dönüş sayfası pencerede açılınca açan sayfaya haber verir ve kapanır', async () => {
    const server = checkoutServer();
    const popup = fakePopup();
    const browser = installBrowser(PAGE, { open: () => popup });
    const opener = configure(server.fetch, { checkout: 'popup', checkoutPollIntervalMs: 60_000 });
    const rejected = assert.rejects(opener.purchase(PKG), code('purchase_cancelled'));
    await settle();
    let closed = false;
    const inside = { ...browser.view, location: { href: 'https://app.acme.com/?monaryo_checkout=chk_1&monaryo_checkout_result=cancelled&monaryo_checkout_popup=1', assign() {} }, close: () => (closed = true) };
    (globalThis as any).window = inside;
    configure(server.fetch);
    await rejected;
    assert.equal(closed, true);
  });

  it('aynı anda ikinci ödeme başlatılmaz', async () => {
    const server = checkoutServer();
    installBrowser(PAGE, { open: fakePopup });
    const client = configure(server.fetch, { checkout: 'popup' });
    const controller = new AbortController();
    const first = client.purchase(PKG, { signal: controller.signal });
    await assert.rejects(client.purchase(PKG), code('purchase_in_progress'));
    controller.abort();
    await assert.rejects(first, code('purchase_cancelled'));
  });

  it('openCheckoutUrl: dönüş adresi göndermeden sistem tarayıcısını açar, ağ kesintisinde beklemeyi sürdürür', async () => {
    const server = checkoutServer({ read: [offline, () => json(502, {}), () => json(502, {}), () => json(502, {})], statuses: ['open', 'completed'] });
    const opened: string[] = [];
    const result = await configure(server.fetch, { openCheckoutUrl: (url) => void opened.push(url) }).purchase(PKG);
    assert.deepEqual(opened, [CHECKOUT_URL]);
    assert.deepEqual(server.creates()[0]!.body, { appUserId: 'user_42', productId: 'premium_monthly', presentedOfferingId: 'default' });
    assert.equal(result.transaction.status, 'active');
  });

  it('süre dolarsa payment_pending; başarısız ödeme store_error; dolan oturum purchase_cancelled', async () => {
    const run = (statuses: string[], extra = {}) => configure(checkoutServer({ statuses }).fetch, { openCheckoutUrl: () => undefined, ...extra }).purchase(PKG);
    await assert.rejects(run([], { checkoutPollTimeoutMs: 15 }), code('payment_pending', 'chk_1'));
    await assert.rejects(run(['failed']), code('store_error', 'checkout_failed'));
    await assert.rejects(run(['expired']), code('purchase_cancelled', 'checkout_expired'));
  });
});

describe('web ödemesi: imza doğrulama', () => {
  it('enforced kipte imzasız oturum yanıtı reddedilir, sağlayıcıya gidilmez ve anahtar korunur', async () => {
    const storage = new MemoryStorage();
    const server = checkoutServer();
    const browser = installBrowser();
    const signer = randomSigner();
    const client = configure(server.fetch, { storage, entitlementVerification: 'enforced', signingPublicKeys: [signer.publicKey] });
    await assert.rejects(client.purchase(PKG), code('signature_verification_failed'));
    assert.equal(browser.assigned.length, 0);
    assert.ok(record(storage).idempotencyKey);
    assert.ok(server.creates()[0]!.headers['x-monaryo-nonce']);
  });

  it('imzalı yanıtlarda sonuç verified olur', async () => {
    const signer = randomSigner();
    const server = checkoutServer({ statuses: ['completed'] });
    const signed = async (input: string, init: RequestInit) => {
      const response = await server.fetch(input, init);
      return signedJson(signer, server.calls.at(-1)!, response.status, await response.json());
    };
    const result = await configure(signed, { entitlementVerification: 'enforced', signingPublicKeys: [signer.publicKey], openCheckoutUrl: () => undefined }).purchase(PKG);
    assert.equal(result.customerInfo.verification, 'verified');
  });
});

describe('web ödemesi: hazır paywall', () => {
  const cta = (root: FakeElement) => root.byClass('monaryo-paywall__cta')[0]!;
  async function setup(extra: Record<string, unknown> = {}, server = checkoutServer({ statuses: ['completed'] })) {
    const body = offeringsWithPaywall();
    for (const [index, period, price] of [[0, 'P1Y', 399990000], [1, 'P1M', 49990000]] as const) {
      body.offerings[0].packages[index].products = { web: { ...WEB, productId: 'premium_monthly', currency: 'TRY', priceMicros: price, period, trialPeriod: null } };
    }
    const fetch = (input: string, init: RequestInit) => (input.includes('/offerings') ? Promise.resolve(json(200, body)) : server.fetch(input, init));
    const client = configure(fetch, extra);
    return { client, server, offering: (await client.getOfferings()).current! };
  }

  it('gerçek fiyatı gösterir ve CTA web ödemesini başlatır', async () => {
    const popup = fakePopup();
    installBrowser(PAGE, { open: () => popup });
    const { client, offering, server } = await setup();
    const { container, element } = createContainer();
    const results: PurchaseResult[] = [];
    renderPaywall(element, offering, { monaryo: client, locale: 'tr', purchaseOptions: { checkout: 'popup' }, onPurchaseCompleted: (r) => results.push(r) });
    assert.match(container.textContent, /₺399,99/);
    assert.match(cta(container).textContent, /₺399,99 \/ yıl/);
    cta(container).click();
    await settle(60);
    assert.equal(results.length, 1);
    assert.equal(server.creates().length, 1);
  });

  it('satın alma sonucu paywall bağlamıyla bir kez bildirilir', async () => {
    const popup = fakePopup();
    installBrowser(PAGE, { open: () => popup });
    const { client, offering, server } = await setup();
    const { container, element } = createContainer();
    renderPaywall(element, offering, { monaryo: client, locale: 'tr', purchaseOptions: { checkout: 'popup' } });
    cta(container).click();
    await settle(60);
    await client.flushPaywallEvents();
    const events = sentEvents(server.calls);
    assert.deepEqual(events.map((event) => event.type), ['paywall_impression', 'purchase_started', 'purchase_completed']);
    const { id: _id, occurredAt: _occurredAt, ...completed } = events[2]!;
    assert.deepEqual(completed, {
      type: 'purchase_completed', appUserId: 'user_42', store: 'stripe', productId: 'premium_monthly', offeringId: 'default', packageId: '$annual',
      paywallId: 'default', paywallVersion: 3, experimentId: 'exp_1', variant: 'b', locale: 'tr',
    });

    // Bağlam bir kez kullanılır: paywall dışındaki sonraki satın almaya eklenmez.
    popup.closed = false;
    const again = client.purchase(offering.packages[0]!, { checkout: 'popup' });
    await settle();
    server.sessions.at(-1)!.status = 'completed';
    await again;
    await client.flushPaywallEvents();
    const direct = sentEvents(server.calls).at(-1) as PurchaseEvent;
    assert.equal(direct.type, 'purchase_completed');
    assert.equal(direct.packageId, '$annual');
    assert.equal('paywallId' in direct, false);
    assert.equal('experimentId' in direct, false);
  });

  it('vazgeçme hata sayılmaz, CTA yeniden etkinleşir; paywall kapanınca bekleyiş biter', async () => {
    const popup = fakePopup();
    installBrowser(PAGE, { open: () => popup });
    const { client, offering } = await setup({}, checkoutServer());
    const errors: unknown[] = [];
    const first = createContainer();
    renderPaywall(first.element, offering, { monaryo: client, purchaseOptions: { checkout: 'popup' }, onError: (e) => errors.push(e) });
    cta(first.container).click();
    await settle();
    popup.closed = true;
    await settle(60);
    assert.equal(errors.length, 0);
    assert.equal(cta(first.container).hasAttribute('disabled'), false);

    popup.closed = false;
    const second = createContainer();
    const handle = renderPaywall(second.element, offering, { monaryo: client, purchaseOptions: { checkout: 'popup' } });
    cta(second.container).click();
    await settle();
    handle.destroy();
    await settle();
    assert.equal(popup.closed, true);
  });

  it('onPurchase hazır ödemenin yerine geçer; Test Store açıkken web fiyatı gösterilmez', async () => {
    installBrowser();
    const { client, offering, server } = await setup();
    const chosen: string[] = [];
    const custom = createContainer();
    renderPaywall(custom.element, offering, { monaryo: client, onPurchase: (id) => chosen.push(id), prices: { $annual: { price: 'ÖZEL', period: 'yıl' } } });
    assert.match(custom.container.textContent, /ÖZEL/);
    cta(custom.container).click();
    await settle();
    assert.deepEqual(chosen, ['$annual']);
    assert.equal(server.creates().length, 0);

    const test = await setup({ useTestStore: true });
    const preview = createContainer();
    renderPaywall(preview.element, test.offering, { monaryo: test.client });
    assert.equal(/399/.test(preview.container.textContent), false);
  });
});

describe('web ödemesi: satın alma denemesi olayları (sözleşme 3.6.1)', () => {
  const UUID_V4 = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;
  const external = { openCheckoutUrl: () => undefined };
  const purchaseEvents = (calls: RecordedCall[]) => sentEvents(calls) as PurchaseEvent[];
  const types = (calls: RecordedCall[]) => purchaseEvents(calls).map((event) => event.type);
  /** Önceki sayfa yüklemesinin bıraktığı oturum kaydı. */
  const storedSession = (extra: Record<string, unknown> = {}) =>
    JSON.stringify({
      idempotencyKey: 'k', appUserId: 'user_42', fingerprint: 'f', createdAt: Date.now(), checkoutId: 'chk_1',
      event: { store: 'stripe', productId: 'premium_monthly', offeringId: 'default', packageId: '$monthly', paywallId: 'default', placement: 'onboarding' },
      ...extra,
    });

  async function attempt(statuses: string[], extra: Record<string, unknown> = {}, server = checkoutServer({ statuses })) {
    const client = configure(server.fetch, { ...external, ...extra });
    const error: unknown = await client.purchase(PKG).then(() => null, (e: unknown) => e);
    await client.flushPaywallEvents();
    return { error, events: purchaseEvents(server.calls) };
  }

  it('her deneme tek sonuç olayı üretir; hata nedeni taşır', async () => {
    const done = await attempt(['open', 'completed']);
    assert.equal(done.error, null);
    assert.equal(done.events.length, 1);
    const { id, occurredAt, ...completed } = done.events[0]!;
    assert.match(id, UUID_V4);
    assert.ok(Number.isFinite(Date.parse(occurredAt)));
    assert.deepEqual(completed, {
      type: 'purchase_completed', appUserId: 'user_42', store: 'stripe', productId: 'premium_monthly', offeringId: 'default', packageId: '$monthly',
    });

    const failed = await attempt(['failed']);
    assert.ok(isMonaryoError(failed.error));
    assert.equal(failed.error.code, 'store_error');
    assert.equal(failed.error.failureReason, 'store_problem');
    assert.equal(failed.error.storeCode, null);
    assert.deepEqual(failed.events.map((event) => [event.type, event.errorCode]), [['purchase_failed', 'store_problem']]);
    assert.equal('storeCode' in failed.events[0]!, false);

    const expired = await attempt(['expired']);
    assert.ok(isMonaryoError(expired.error));
    assert.equal(expired.error.code, 'purchase_cancelled');
    assert.equal(expired.error.failureReason, 'cancelled');
    assert.deepEqual(expired.events.map((event) => event.type), ['purchase_cancelled']);
    assert.equal('errorCode' in expired.events[0]!, false);

    const pending = await attempt([], { checkoutPollTimeoutMs: 15 });
    assert.ok(isMonaryoError(pending.error));
    assert.equal(pending.error.code, 'payment_pending');
    assert.equal(pending.error.failureReason, 'pending');
    assert.deepEqual(pending.events.map((event) => event.type), ['purchase_pending']);
  });

  it('oturum açılamazsa sunucunun kodu, Monaryo\'ya ulaşılamazsa network_error bildirilir', async () => {
    const rejected = await attempt([], {}, checkoutServer({ create: [() => json(409, { status: 409, code: 'already_subscribed' })] }));
    assert.ok(isMonaryoError(rejected.error));
    assert.equal(rejected.error.code, 'already_subscribed');
    assert.equal(rejected.error.failureReason, null);
    assert.deepEqual(rejected.events.map((event) => [event.type, event.store, event.errorCode]), [['purchase_failed', 'stripe', 'already_subscribed']]);

    const down = await attempt([], {}, checkoutServer({ create: Array.from({ length: 10 }, () => offline) }));
    assert.ok(isMonaryoError(down.error));
    assert.equal(down.error.code, 'network_error');
    assert.deepEqual(down.events.map((event) => [event.type, event.errorCode]), [['purchase_failed', 'network_error']]);
  });

  it('başlamayan deneme ve bilinmeyen sağlayıcı olay üretmez', async () => {
    const server = checkoutServer();
    const client = configure(server.fetch, external);
    const pay = async (pkg: Package) => {
      const purchase = client.purchase(pkg);
      await settle();
      server.sessions.at(-1)!.status = 'completed';
      return purchase;
    };
    await assert.rejects(client.purchase({ ...PKG, webProduct: undefined }), code('store_not_available'));
    await assert.rejects(client.purchase(PKG, { successUrl: 'ftp://x' }), code('validation_failed'));
    const first = pay(PKG);
    await assert.rejects(client.purchase(PKG), code('purchase_in_progress'));
    await first;
    // Sunucunun ileride ekleyeceği sağlayıcıyı olay ucu tanımaz; böyle bir olay bütün grubu reddettirirdi.
    await pay({ ...PKG, webProduct: { ...WEB, provider: 'yeni_saglayici' } });
    await client.flushPaywallEvents();
    assert.deepEqual(types(server.calls), ['purchase_completed']);
  });

  it('olay gönderilemese de satın alma sonucu değişmez; olay kuyrukta kalır', async () => {
    const storage = new MemoryStorage();
    const server = checkoutServer({ statuses: ['open', 'completed'] });
    let online = false;
    const fetch = (input: string, init: RequestInit) => (!online && input.endsWith('/sdk/v1/events') ? Promise.reject(new TypeError('fetch failed')) : server.fetch(input, init));
    const client = configure(fetch, { storage, ...external });
    const result = await client.purchase(PKG);
    assert.equal(result.productIdentifier, 'premium_monthly');
    assert.deepEqual(await client.flushPaywallEvents(), { sent: 0, dropped: 0, pending: 1 });
    const queued = JSON.parse(storage.getItem('monaryo.paywallEvents') as string) as PurchaseEvent[];
    assert.equal(queued[0]!.type, 'purchase_completed');

    // Yeni örnek kuyruktaki olayı aynı kimlikle gönderir.
    online = true;
    const next = configure(fetch, { storage, ...external });
    assert.deepEqual(await next.flushPaywallEvents(), { sent: 0, dropped: 0, pending: 0 });
    assert.deepEqual(purchaseEvents(server.calls).map((event) => event.id), [queued[0]!.id]);
  });

  it('vazgeçilen deneme ve aynı oturumla yeniden deneme ayrı olaylardır', async () => {
    const storage = new MemoryStorage();
    const server = checkoutServer();
    installBrowser();
    const client = configure(server.fetch, { storage });
    const controller = new AbortController();
    const first = client.purchase(PKG, { signal: controller.signal });
    await settle();
    assert.deepEqual(record(storage).event, { store: 'stripe', productId: 'premium_monthly', offeringId: 'default', packageId: '$monthly' });
    controller.abort();
    await assert.rejects(first, code('purchase_cancelled'));
    assert.equal(record(storage).reported, true);

    server.sessions[0]!.status = 'completed';
    await client.purchase(PKG);
    await client.flushPaywallEvents();
    assert.equal(server.creates().length, 1);
    assert.deepEqual(types(server.calls), ['purchase_cancelled', 'purchase_completed']);
  });

  it('aynı sekme: dönüşteki sonuç saklanan bağlamla bir kez bildirilir', async () => {
    const storage = new MemoryStorage();
    storage.setItem(RECORD_KEY, storedSession());
    const server = checkoutServer();
    server.sessions.push({ id: 'chk_1', status: 'completed', owner: 'user_42', key: 'k' });
    installBrowser('https://app.acme.com/fiyatlar?monaryo_checkout=chk_1');
    const client = configure(server.fetch, { storage });
    assert.equal((await client.resumeCheckout())!.status, 'completed');
    await client.resumeCheckout();
    await client.flushPaywallEvents();
    const events = purchaseEvents(server.calls);
    assert.equal(events.length, 1);
    const { id: _id, occurredAt: _occurredAt, ...event } = events[0]!;
    assert.deepEqual(event, {
      type: 'purchase_completed', appUserId: 'user_42', store: 'stripe', productId: 'premium_monthly', offeringId: 'default', packageId: '$monthly',
      paywallId: 'default', placement: 'onboarding',
    });
  });

  it('aynı sekme: ödemeden dönülmediyse sonuç yoktur; vazgeçme yenilemede yinelenmez, sonradan ödeme ayrıca bildirilir', async () => {
    const storage = new MemoryStorage();
    storage.setItem(RECORD_KEY, storedSession());
    const server = checkoutServer();
    server.sessions.push({ id: 'chk_1', status: 'open', owner: 'user_42', key: 'k' });
    const reload = async (href: string) => {
      installBrowser(href);
      const client = configure(server.fetch, { storage });
      const result = await client.resumeCheckout();
      await client.flushPaywallEvents();
      return result!.status;
    };
    assert.equal(await reload(PAGE), 'pending');
    assert.deepEqual(types(server.calls), []);

    assert.equal(await reload('https://app.acme.com/fiyatlar?monaryo_checkout=chk_1&monaryo_checkout_result=cancelled'), 'cancelled');
    assert.deepEqual(types(server.calls), ['purchase_cancelled']);
    assert.equal(record(storage).reported, true);

    assert.equal(await reload(PAGE), 'pending');
    assert.deepEqual(types(server.calls), ['purchase_cancelled']);

    server.sessions[0]!.status = 'completed';
    assert.equal(await reload(PAGE), 'completed');
    assert.deepEqual(types(server.calls), ['purchase_cancelled', 'purchase_completed']);
  });

  it('ödeme penceresindeki dönüş sayfası sonucu bildirmez; açan sayfa bildirir', async () => {
    const storage = new MemoryStorage();
    storage.setItem(RECORD_KEY, storedSession());
    const server = checkoutServer();
    server.sessions.push({ id: 'chk_1', status: 'completed', owner: 'user_42', key: 'k' });
    const browser = installBrowser('https://app.acme.com/fiyatlar?monaryo_checkout=chk_1&monaryo_checkout_popup=1');
    browser.view.close = () => undefined;
    const client = configure(server.fetch, { storage });
    assert.equal((await client.resumeCheckout())!.status, 'completed');
    await client.flushPaywallEvents();
    assert.deepEqual(types(server.calls), []);
  });

  it('1.4.0 öncesinin yazdığı oturum kaydı bağlamsız da bildirilir', async () => {
    const storage = new MemoryStorage();
    storage.setItem(RECORD_KEY, JSON.stringify({ idempotencyKey: 'k', appUserId: 'user_42', fingerprint: 'f', createdAt: Date.now(), checkoutId: 'chk_1' }));
    const server = checkoutServer();
    server.sessions.push({ id: 'chk_1', status: 'completed', owner: 'user_42', key: 'k' });
    installBrowser('https://app.acme.com/fiyatlar?monaryo_checkout=chk_1');
    const client = configure(server.fetch, { storage });
    await client.resumeCheckout();
    await client.flushPaywallEvents();
    const { id: _id, occurredAt: _occurredAt, ...event } = purchaseEvents(server.calls)[0]!;
    assert.deepEqual(event, { type: 'purchase_completed', appUserId: 'user_42', store: 'stripe', productId: 'premium_monthly' });
  });
});

describe('yönetim oturumu (sunucu)', () => {
  it('gizli anahtarla adres oluşturur; hata kodlarını taşır', async () => {
    const seen: RecordedCall[] = [];
    const { fetch } = mockFetch(
      (call) => (seen.push(call), json(200, { url: 'https://billing.stripe.com/p/session/x', expiresAt: '2026-12-13T11:00:00Z' })),
      json(404, { status: 404, code: 'no_web_subscription' }),
    );
    const server = new MonaryoServer({ secretKey: 'msk_test', baseUrl: BASE, fetch });
    assert.deepEqual(await server.createManagementSession('$anon:x', { returnUrl: 'https://app.acme.com/hesap' }), {
      url: 'https://billing.stripe.com/p/session/x',
      expiresAt: '2026-12-13T11:00:00Z',
    });
    assert.equal(seen[0]!.url, `${BASE}/sdk/v1/subscribers/%24anon%3Ax/management-session`);
    assert.deepEqual(seen[0]!.body, { returnUrl: 'https://app.acme.com/hesap' });
    assert.equal(seen[0]!.headers['authorization'], 'Bearer msk_test');
    await assert.rejects(server.createManagementSession('user_42', { returnUrl: 'https://app.acme.com' }), code('no_web_subscription'));
    await assert.rejects(server.createManagementSession('user_42', { returnUrl: '/hesap' }), code('validation_failed'));
    assert.equal('createManagementSession' in Monaryo.prototype, false, 'istemcide bulunmaz');
  });
});
