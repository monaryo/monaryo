import { MemoryStorage } from '@monaryo/sdk';

import { MonaryoError } from '../errors';
import { MonaryoClient } from '../MonaryoClient';
import type { MonaryoConfiguration } from '../types';
import { MonaryoWeb, toMonaryoError } from '../web';
import customerInfoFixture from './fixtures/customerInfo.json';
import flowExample from '../../../../contracts/examples/flow-v1.example.json';

const API_KEY = 'mpk_ornek_test_anahtari'; // örnek anahtar; gerçek değil

interface Call {
  url: string;
  method: string;
  headers: Record<string, string>;
  body: unknown;
}

function json(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });
}

function subscriber(appUserId: string, overrides: Record<string, unknown> = {}) {
  return { subscriber: { ...customerInfoFixture, appUserId, ...overrides } };
}

/** İstekleri kaydeden ve yol/yönteme göre yanıt üreten sahte fetch. */
function fakeApi(handler: (call: Call) => Response) {
  const calls: Call[] = [];
  const fetch = async (input: string, init: RequestInit): Promise<Response> => {
    const headers: Record<string, string> = {};
    new Headers(init.headers).forEach((value, key) => {
      headers[key] = value;
    });
    const call: Call = {
      url: input,
      method: init.method ?? 'GET',
      headers,
      body: typeof init.body === 'string' ? (JSON.parse(init.body) as unknown) : undefined,
    };
    calls.push(call);
    return handler(call);
  };
  return { fetch, calls };
}

function defaultHandler(call: Call): Response {
  const url = new URL(call.url);
  if (call.method === 'GET' && url.pathname.startsWith('/sdk/v1/subscribers/')) {
    return json(200, subscriber(decodeURIComponent(url.pathname.split('/')[4] ?? '')));
  }
  if (call.method === 'GET' && url.pathname === '/sdk/v1/offerings') {
    return json(200, {
      currentOfferingId: 'default',
      offerings: [
        {
          identifier: 'default',
          description: 'Standart teklif',
          metadata: { theme: 'dark' },
          packages: [{ identifier: '$annual', platformProductIds: { apple: 'com.acme.premium.annual', google: 'premium_annual:annual-base' } }],
        },
      ],
    });
  }
  if (call.method === 'POST' && url.pathname.endsWith('/identify')) {
    const newAppUserId = (call.body as { newAppUserId: string }).newAppUserId;
    return json(200, { ...subscriber(newAppUserId), created: true });
  }
  if (call.method === 'POST' && url.pathname.endsWith('/attributes')) {
    return json(200, { updated: 2, deleted: 1, ignored: [] });
  }
  return json(404, { status: 404, code: 'not_found', title: 'Not Found', detail: '', trace_id: 't-404' });
}

async function setup(
  handler: (call: Call) => Response = defaultHandler,
  appUserId?: string,
  extra: Pick<MonaryoConfiguration, 'entitlementVerification' | 'useTestStore'> = {},
) {
  const api = fakeApi(handler);
  const web = new MonaryoWeb({ fetch: api.fetch, storage: new MemoryStorage() });
  const client = new MonaryoClient(web, 'web');
  await client.configure({ apiKey: API_KEY, appUserId, baseUrl: 'http://localhost:8080', ...extra });
  return { client, web, api };
}

const OFFERS_BODY = {
  offers: [
    {
      store: 'google',
      kind: 'offer_code',
      productId: 'premium_annual',
      offerIdentifier: 'SPRING',
      displayName: 'Bahar kodu',
      eligible: true,
      requiresSignature: false,
      code: 'SPRING2026',
      redemptionUrl: 'https://play.google.com/redeem?code=SPRING2026',
    },
    { store: 'apple', kind: 'promotional', productId: 'com.acme.premium.annual', offerIdentifier: 'p1', displayName: '', eligible: false, requiresSignature: true },
  ],
};

/** Teklif ve Test Store uçlarını da yanıtlayan sahte API. */
function handler11(call: Call): Response {
  const url = new URL(call.url);
  if (call.method === 'GET' && url.pathname === '/sdk/v1/offers') return json(200, OFFERS_BODY);
  if (call.method === 'POST' && url.pathname === '/sdk/v1/test-store/purchases') {
    const body = call.body as { appUserId: string; productId: string };
    return json(200, {
      ...subscriber(body.appUserId, {
        subscriptions: [{ productId: body.productId, store: 'test', status: 'active', periodType: 'normal', purchasedAt: '2026-12-12T10:00:00Z', originalPurchasedAt: '2026-12-12T10:00:00Z', expiresAt: '2027-12-12T10:00:00Z', willRenew: true, isSandbox: true, priceMicros: null, currency: null }],
      }),
      transaction: {
        store: 'test',
        environment: 'sandbox',
        productId: body.productId,
        productType: 'subscription',
        transactionId: 'test_Q2x1',
        originalTransactionId: 'test_Q2x1',
        status: 'active',
        purchasedAt: '2026-12-12T10:00:00Z',
        expiresAt: '2027-12-12T10:00:00Z',
        revokedAt: null,
        willRenew: true,
        priceMicros: null,
        currency: null,
      },
    });
  }
  return defaultHandler(call);
}

describe('MonaryoWeb (@monaryo/sdk ile)', () => {
  it('CustomerInfo değerini API\'den alır ve sözleşme başlıklarını gönderir', async () => {
    const { client, api } = await setup(defaultHandler, 'user_42');
    const info = await client.getCustomerInfo();
    expect(info.appUserId).toBe('user_42');
    expect(Object.keys(info.activeEntitlements)).toEqual(['premium']);
    const call = api.calls[0];
    expect(call?.url).toBe('http://localhost:8080/sdk/v1/subscribers/user_42');
    expect(call?.headers.authorization).toBe(`Bearer ${API_KEY}`);
    expect(call?.headers['x-monaryo-platform']).toBe('web');
  });

  it('anonim kimlik üretir ve logIn ile gerçek kimliğe bağlar', async () => {
    const { client, api } = await setup();
    expect(await client.isAnonymous()).toBe(true);
    const anonymous = await client.getAppUserId();
    expect(anonymous.startsWith('$anon:')).toBe(true);
    const result = await client.logIn('user_99');
    expect(result.created).toBe(true);
    expect(result.customerInfo.appUserId).toBe('user_99');
    expect(api.calls.at(-1)?.url).toContain(`/sdk/v1/subscribers/${encodeURIComponent(anonymous)}/identify`);
    expect(await client.getAppUserId()).toBe('user_99');
    const info = await client.logOut();
    expect(info.appUserId.startsWith('$anon:')).toBe(true);
  });

  it('web fiyatı olmayan paketi listelemez', async () => {
    const { client } = await setup(defaultHandler, 'user_42');
    const offerings = await client.getOfferings();
    expect(offerings.current?.identifier).toBe('default');
    expect(offerings.current?.metadata).toEqual({ theme: 'dark' });
    expect(offerings.current?.availablePackages).toEqual([]);
  });

  it('web fiyatı olmayan paket store_not_available verir; geri yükleme sunucudan yeniler', async () => {
    const { client } = await setup(defaultHandler, 'user_42');
    const pkg = { identifier: '$annual', offeringIdentifier: 'default' } as never;
    await expect(client.purchasePackage(pkg)).rejects.toMatchObject({ code: 'store_not_available' });
    await expect(client.restorePurchases()).resolves.toMatchObject({ appUserId: 'user_42' });
    await expect(client.resumeCheckout()).resolves.toBeNull();
    await expect(client.syncPurchases()).resolves.toMatchObject({ appUserId: 'user_42' });
  });

  it('öznitelikleri yazar ve sonucu döndürür', async () => {
    const { client, api } = await setup(defaultHandler, 'user_42');
    const result = await client.setAttributes({ $email: 'ayse@example.com', plan_hint: null });
    expect(result).toEqual({ updated: 2, deleted: 1, ignored: [] });
    expect(api.calls.at(-1)?.body).toEqual({ attributes: { $email: 'ayse@example.com', plan_hint: null } });
  });

  it('sunucu hatasını status, traceId ve fields ile tek tip hataya çevirir', async () => {
    const { client } = await setup(
      () => json(401, { status: 401, code: 'invalid_api_key', title: 'Unauthorized', detail: 'anahtar iptal', trace_id: 't-1' }),
      'user_42',
    );
    const error = (await client.getCustomerInfo().catch((e: unknown) => e)) as MonaryoError;
    expect(error).toBeInstanceOf(MonaryoError);
    expect(error).toMatchObject({ code: 'invalid_api_key', status: 401, traceId: 't-1', detail: 'anahtar iptal' });
  });

  it('CustomerInfo değişimini olay olarak yayar', async () => {
    const { client } = await setup(defaultHandler, 'user_42');
    const listener = jest.fn();
    client.addCustomerInfoUpdateListener(listener);
    await client.getCustomerInfo({ forceRefresh: true });
    expect(listener).toHaveBeenCalledTimes(1);
    expect(listener.mock.calls[0]?.[0]).toMatchObject({ appUserId: 'user_42' });
  });

  it('getFlow akışı @monaryo/sdk ile indirir; yayında değilse flow_not_found verir', async () => {
    // Sözleşmedeki örnek belge; her test kendi kopyasını kullanır.
    const document = JSON.parse(JSON.stringify(flowExample)) as Record<string, unknown>;
    const { client, api } = await setup((call) => {
      const url = new URL(call.url);
      if (call.method === 'GET' && url.pathname === '/sdk/v1/flows/onboarding') return json(200, { flow: { id: 'onboarding', version: 3, document } });
      if (call.method === 'GET' && url.pathname === '/sdk/v1/flows/missing') {
        return json(404, { status: 404, code: 'flow_not_found', title: 'Not Found', detail: 'Akış yayında değil.', trace_id: 't-flow' });
      }
      return defaultHandler(call);
    }, 'user_42');
    const flow = await client.getFlow('onboarding');
    expect(flow.id).toBe('onboarding');
    expect(flow.version).toBe(3);
    expect(flow.document.defaultLocale).toBe(document.defaultLocale);
    expect(Array.isArray(flow.document.screens)).toBe(true);
    expect(api.calls.at(-1)?.url).toBe('http://localhost:8080/sdk/v1/flows/onboarding');
    await expect(client.getFlow('missing')).rejects.toMatchObject({ code: 'flow_not_found', status: 404 });
  });

  it('yapılandırılmadan çağrılırsa not_configured verir', async () => {
    const web = new MonaryoWeb({ storage: new MemoryStorage() });
    await expect(web.getAppUserId()).rejects.toMatchObject({ code: 'not_configured' });
  });

  it('toMonaryoError bilinmeyen değerleri unknown_error yapar', () => {
    expect(toMonaryoError('x').code).toBe('unknown_error');
    const own = new MonaryoError({ code: 'network_error', message: 'ağ' });
    expect(toMonaryoError(own)).toBe(own);
  });

  it('CustomerInfo.verification değerini @monaryo/sdk\'dan taşır', async () => {
    const disabled = await setup(defaultHandler, 'user_42', { entitlementVerification: 'disabled' });
    expect((await disabled.client.getCustomerInfo()).verification).toBe('notRequested');
    expect(disabled.api.calls[0]?.headers['x-monaryo-nonce']).toBeUndefined();

    // İmza başlığı olmayan yanıt `informational` kipte `failed` olur, haklar yine döner.
    const informational = await setup(defaultHandler, 'user_42');
    const info = await informational.client.getCustomerInfo();
    expect(informational.api.calls[0]?.headers['x-monaryo-nonce']).toEqual(expect.any(String));
    expect(info.verification).toBe('failed');
    expect(Object.keys(info.activeEntitlements)).toEqual(['premium']);

    const enforced = await setup(defaultHandler, 'user_42', { entitlementVerification: 'enforced' });
    await expect(enforced.client.getCustomerInfo()).rejects.toMatchObject({ code: 'signature_verification_failed' });
  });

  it('teklifleri sözleşme biçiminde döndürür ve teklif kodunu sunucudan yeniden okuyarak açar', async () => {
    const { client, api } = await setup(handler11, 'user_42', { entitlementVerification: 'disabled' });
    const offers = await client.getOffers({ productId: 'premium_annual' });
    expect(api.calls.at(-1)?.url).toBe('http://localhost:8080/sdk/v1/offers?appUserId=user_42&productId=premium_annual');
    expect(offers[0]).toMatchObject({ kind: 'offer_code', isEligible: true, code: 'SPRING2026' });
    expect(offers[1]).toMatchObject({ kind: 'promotional', isEligible: false, requiresSignature: true });
    // Node'da pencere olmadığı için adres açılmaz; teklif yeniden okunur ve doğrulanır.
    await expect(client.presentOfferCodeRedemption({ offer: offers[0]! })).resolves.toBeUndefined();
    expect(api.calls.at(-1)?.url).toContain('/sdk/v1/offers?appUserId=user_42&productId=premium_annual');
    await expect(client.presentOfferCodeRedemption({ offer: { ...offers[0]!, offerIdentifier: 'YOK' } })).rejects.toMatchObject({
      code: 'offer_not_found',
    });
    await expect(client.presentOfferCodeRedemption()).rejects.toMatchObject({ code: 'validation_failed' });
  });

  it('Test Store açıkken fiyatsız paketleri döndürür, satın alır ve geri yükler', async () => {
    const { client, api } = await setup(handler11, 'user_42', { entitlementVerification: 'disabled', useTestStore: true });
    const listener = jest.fn();
    client.addCustomerInfoUpdateListener(listener);
    const pkg = (await client.getOfferings()).current?.annual;
    expect(pkg?.product).toEqual({
      identifier: 'com.acme.premium.annual',
      title: 'com.acme.premium.annual',
      description: '',
      price: 0,
      priceString: '',
      priceMicros: 0,
      currencyCode: null,
      subscriptionPeriod: 'P1Y',
      basePlanId: null,
      isTestStoreProduct: true,
      hasPrice: false,
    });
    const result = await client.purchasePackage(pkg!);
    expect(api.calls.at(-1)?.body).toEqual({ appUserId: 'user_42', productId: 'com.acme.premium.annual', presentedOfferingId: 'default', period: 'P1Y' });
    expect(result.transactionIdentifier).toBe('test_Q2x1');
    expect(result.customerInfo.subscriptions[0]?.store).toBe('test');
    expect(listener).toHaveBeenCalled();
    await expect(client.purchasePackage(pkg!, { offer: (await client.getOffers())[1]! })).rejects.toMatchObject({ code: 'offer_not_supported' });
    await expect(client.purchasePackage({ ...pkg!, identifier: '$weekly' })).rejects.toMatchObject({ code: 'product_not_available' });
    const restored = await client.restorePurchases();
    expect(restored.appUserId).toBe('user_42');
    expect(api.calls.at(-1)?.url).toBe('http://localhost:8080/sdk/v1/subscribers/user_42');
  });

  it('belge olmayan ortamda paywall ve Customer Center sonucu presentation_unavailable olur', async () => {
    const { client } = await setup(defaultHandler, 'user_42', { entitlementVerification: 'disabled' });
    const paywall = await client.presentPaywall();
    expect(paywall.result).toBe('error');
    expect(paywall.error?.code).toBe('presentation_unavailable');
    const center = await client.presentCustomerCenter();
    expect(center.error?.code).toBe('presentation_unavailable');
  });
});

describe('MonaryoWeb: 1.2.0 yüzeyi', () => {
  it('yerleşimi sorguya koyar ve yerleşim teklifinin paketini bulur', async () => {
    const { client, api } = await setup((call) => {
      const url = new URL(call.url);
      if (url.pathname !== '/sdk/v1/offerings') return defaultHandler(call);
      const placement = url.searchParams.get('placement');
      const identifier = placement ?? 'default';
      return json(200, {
        currentOfferingId: identifier,
        offerings: [{ identifier, description: '', metadata: {}, packages: [{ identifier: '$annual', platformProductIds: { apple: 'com.acme.premium.annual' } }] }],
      });
    }, 'user_42', { entitlementVerification: 'disabled', useTestStore: true });
    expect((await client.getOfferings()).current?.identifier).toBe('default');
    expect((await client.getOfferings({ placement: 'onboarding' })).current?.identifier).toBe('onboarding');
    const queries = api.calls.filter((call) => call.url.includes('/offerings')).map((call) => new URL(call.url).searchParams.get('placement'));
    expect(queries).toEqual([null, 'onboarding']);
  });

  it("plan değişimi ve recordPurchase web'de unsupported_platform verir; syncPurchases sunucudan yeniler", async () => {
    const { client } = await setup(defaultHandler, 'user_42', { entitlementVerification: 'disabled' });
    const pkg = { identifier: '$annual', offeringIdentifier: 'default' } as Parameters<MonaryoClient['changeSubscription']>[0];
    await expect(client.changeSubscription(pkg)).rejects.toMatchObject({ code: 'unsupported_platform' });
    await expect(client.recordPurchase({ productId: 'p' })).rejects.toMatchObject({ code: 'unsupported_platform' });
    await expect(client.syncPurchases()).resolves.toMatchObject({ appUserId: 'user_42' });
  });
});

describe('MonaryoWeb: web ödemesi (sözleşme 3.11)', () => {
  const WEB = { productId: 'premium_annual', provider: 'stripe', priceMicros: 59990000, currency: 'USD', period: 'P1Y', trialPeriod: 'P7D' };
  const URL_ = 'https://checkout.stripe.com/c/pay_1';

  /** Web fiyatlı teklif ve ödeme oturumu uçlarını yanıtlar; `state.status` oturumun durumudur. */
  function webHandler(state: { status: string; error?: { status: number; code: string; fields?: unknown } }) {
    return (call: Call): Response => {
      const url = new URL(call.url);
      if (url.pathname === '/sdk/v1/offerings') {
        return json(200, {
          currentOfferingId: 'default',
          offerings: [{
            identifier: 'default', description: '', metadata: {},
            packages: [
              { identifier: '$annual', platformProductIds: { apple: 'com.acme.premium.annual' }, products: { web: WEB } },
              { identifier: '$monthly', platformProductIds: { apple: 'com.acme.premium.monthly' }, products: { web: null } },
            ],
          }],
        });
      }
      if (url.pathname.startsWith('/sdk/v1/checkouts')) {
        if (state.error) return json(state.error.status, { title: '', detail: '', trace_id: 't', ...state.error });
        const status = call.method === 'POST' ? 'open' : state.status;
        const done = status === 'completed';
        return json(call.method === 'POST' ? 201 : 200, {
          checkout: { id: 'chk_1', provider: 'stripe', status, url: URL_, expiresAt: null, productId: 'premium_annual', transactionId: done ? 'sub_1' : null },
          ...(done
            ? subscriber('user_42', {
                subscriptions: [{ productId: 'premium_annual', store: 'stripe', status: 'active', periodType: 'normal', purchasedAt: '2026-12-13T10:00:00Z', originalPurchasedAt: '2026-12-13T10:00:00Z', expiresAt: '2027-12-13T10:00:00Z', willRenew: true, isSandbox: false, priceMicros: 59990000, currency: 'USD' }],
              })
            : {}),
        });
      }
      return defaultHandler(call);
    };
  }

  async function configure(state: Parameters<typeof webHandler>[0], web?: MonaryoConfiguration['web'], storage = new MemoryStorage()) {
    const api = fakeApi(webHandler(state));
    const client = new MonaryoClient(new MonaryoWeb({ fetch: api.fetch, storage, checkoutPollIntervalMs: 5 }), 'web');
    await client.configure({ apiKey: API_KEY, appUserId: 'user_42', baseUrl: 'http://localhost:8080', entitlementVerification: 'disabled', web });
    const creates = () => api.calls.filter((call) => call.method === 'POST' && call.url.endsWith('/checkouts'));
    return { client, api, creates };
  }

  function installWindow(href: string) {
    const assigned: string[] = [];
    (globalThis as { window?: unknown }).window = {
      location: { href, assign: (url: string) => assigned.push(url) },
      history: { state: null, replaceState: () => undefined },
      document: { hasFocus: () => true },
      navigator: { language: 'tr' },
      addEventListener: () => undefined,
      removeEventListener: () => undefined,
    };
    return assigned;
  }

  afterEach(() => {
    delete (globalThis as { window?: unknown }).window;
  });

  it('yalnız web fiyatı olan paketi gerçek fiyatla listeler', async () => {
    const { client } = await configure({ status: 'open' });
    const packages = (await client.getOfferings()).current!.availablePackages;
    expect(packages.map((item) => item.identifier)).toEqual(['$annual']);
    expect(packages[0]).toMatchObject({
      product: { identifier: 'premium_annual', price: 59.99, priceMicros: 59990000, currencyCode: 'USD', subscriptionPeriod: 'P1Y', hasPrice: true, isTestStoreProduct: false },
      webProduct: WEB,
    });
    expect(packages[0]!.product.priceString).toContain('59');
  });

  it('openCheckoutUrl ile ödeme adresini açar, sonucu bekler ve mağaza adını taşır', async () => {
    const opened: string[] = [];
    const { client, creates } = await configure({ status: 'completed' }, { openCheckoutUrl: (url) => void opened.push(url) });
    const pkg = (await client.getOfferings()).current!.annual!;
    const result = await client.purchasePackage(pkg, { web: { locale: 'tr', buyer: { email: 'ada@example.com' } } });
    expect(opened).toEqual([URL_]);
    expect(result.transactionIdentifier).toBe('sub_1');
    expect(result.customerInfo.subscriptions[0]?.store).toBe('stripe');
    expect(creates()[0]?.headers['idempotency-key']).toEqual(expect.any(String));
    expect(creates()[0]?.body).toEqual({ appUserId: 'user_42', productId: 'premium_annual', presentedOfferingId: 'default', locale: 'tr', buyer: { email: 'ada@example.com' } });
  });

  it('kupon kodunu kırpıp ödeme oturumu isteğine ekler (purchasePackage ve purchaseOnWeb)', async () => {
    const { client, creates } = await configure({ status: 'completed' }, { openCheckoutUrl: () => undefined });
    const pkg = (await client.getOfferings()).current!.annual!;
    await client.purchasePackage(pkg, { web: { couponCode: ' yaz25 ' } });
    expect(creates()[0]?.body).toMatchObject({ couponCode: 'yaz25' });
    await client.purchaseOnWeb(pkg, 'KIS10');
    expect(creates().at(-1)?.body).toMatchObject({ couponCode: 'KIS10' });
    await client.purchaseOnWeb(pkg, '  ');
    expect(creates().at(-1)?.body).not.toHaveProperty('couponCode');
  });

  it('aynı sekmede gider; dönüşte resumeCheckout sonucu sunucudan verir', async () => {
    const storage = new MemoryStorage();
    const state = { status: 'open' };
    const assigned = installWindow('https://app.acme.com/fiyatlar');
    const { client } = await configure(state, undefined, storage);
    const controller = new AbortController();
    const purchase = client.purchasePackage((await client.getOfferings()).current!.annual!, { web: { signal: controller.signal } });
    await new Promise((resolve) => setTimeout(resolve, 20));
    expect(assigned).toEqual([URL_]);
    controller.abort();
    await expect(purchase).rejects.toMatchObject({ code: 'purchase_cancelled', userCancelled: true });

    state.status = 'completed';
    installWindow('https://app.acme.com/fiyatlar?monaryo_checkout=chk_1');
    const returned = await configure(state, undefined, storage);
    const result = await returned.client.resumeCheckout();
    expect(result).toMatchObject({ status: 'completed', productIdentifier: 'premium_annual', purchase: { transactionIdentifier: 'sub_1' } });
    expect(returned.client.getCachedCustomerInfo()?.subscriptions[0]?.store).toBe('stripe');
  });

  it('sunucu hata kodlarını ve eksik alıcı alanlarını taşır; mağaza teklifi desteklenmez', async () => {
    const state: Parameters<typeof webHandler>[0] = { status: 'open', error: { status: 422, code: 'buyer_required', fields: { phone: 'required' } } };
    const { client } = await configure(state, { openCheckoutUrl: () => undefined });
    const pkg = (await client.getOfferings()).current!.annual!;
    await expect(client.purchasePackage(pkg)).rejects.toMatchObject({ code: 'buyer_required', fields: { phone: 'required' } });
    for (const [status, code] of [[409, 'already_subscribed'], [409, 'web_payments_not_configured'], [422, 'return_url_not_allowed']] as const) {
      state.error = { status, code };
      await expect(client.purchasePackage(pkg)).rejects.toMatchObject({ code });
    }
    const offer = { store: 'google', kind: 'developer_offer', productId: 'p', offerIdentifier: 'o' } as never;
    await expect(client.purchasePackage(pkg, { offer })).rejects.toMatchObject({ code: 'offer_not_supported' });
  });
});
