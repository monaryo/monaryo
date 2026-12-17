import { MonaryoError } from '../errors';
import { MonaryoClient } from '../MonaryoClient';
import { parseCustomerInfo, parseOfferings } from '../parse';
import type { Package, StoreOffer } from '../types';
import { asPlugin, createFakePlugin, customerInfoJson, nativeError, offeringsJson, type FakePlugin } from './fakePlugin';

const API_KEY = 'mpk_ornek_test_anahtari'; // örnek anahtar; gerçek değil
// contracts/examples/sdk-signature-v1.vectors.json içindeki test açık anahtarı (gizli değildir).
const SAMPLE_PUBLIC_KEY = 'ebVWLo/mVPlAeLES6KmLp5AfhTrmlb7X4OORC60ElmQ=';

async function configured(platform: 'ios' | 'android' | 'web' = 'ios'): Promise<{ client: MonaryoClient; native: FakePlugin }> {
  const native = createFakePlugin();
  const client = new MonaryoClient(asPlugin(native), platform);
  await client.configure({ apiKey: API_KEY });
  return { client, native };
}

async function expectCode(promise: Promise<unknown>, code: string): Promise<MonaryoError> {
  const error = (await promise.then(
    () => {
      throw new Error(`${code} hatası bekleniyordu`);
    },
    (e: unknown) => e,
  )) as MonaryoError;
  expect(error).toBeInstanceOf(MonaryoError);
  expect(error.code).toBe(code);
  return error;
}

describe('configure 1.1.0 seçenekleri', () => {
  it('imza doğrulama kipini, gömülü anahtarları ve Test Store bayrağını iletir', async () => {
    const native = createFakePlugin();
    const client = new MonaryoClient(asPlugin(native), 'ios');
    await client.configure({
      apiKey: API_KEY,
      entitlementVerification: 'enforced',
      signingPublicKeys: [SAMPLE_PUBLIC_KEY, ` ${SAMPLE_PUBLIC_KEY} `],
      useTestStore: true,
    });
    expect(native.configure).toHaveBeenCalledWith(
      expect.objectContaining({ entitlementVerification: 'enforced', signingPublicKeys: [SAMPLE_PUBLIC_KEY], useTestStore: true }),
    );
  });

  it.each([
    [{ entitlementVerification: 'strict' }],
    [{ signingPublicKeys: ['kisa'] }],
    [{ signingPublicKeys: 'A6EHv' }],
    [{ useTestStore: 'evet' }],
  ])('geçersiz seçeneği yerel katmana iletmeden reddeder: %p', async (extra) => {
    const native = createFakePlugin();
    const client = new MonaryoClient(asPlugin(native), 'ios');
    await expectCode(client.configure({ apiKey: API_KEY, ...(extra as object) }), 'configuration_error');
    expect(native.configure).not.toHaveBeenCalled();
  });
});

describe('CustomerInfo.verification ve Test Store modeli', () => {
  it('doğrulama sonucunu taşır; alan yoksa ya da bilinmiyorsa notRequested olur', () => {
    expect(parseCustomerInfo(customerInfoJson({ verification: 'verified' })).verification).toBe('verified');
    expect(parseCustomerInfo(customerInfoJson({ verification: 'failed' })).verification).toBe('failed');
    expect(parseCustomerInfo(customerInfoJson()).verification).toBe('notRequested');
    expect(parseCustomerInfo(customerInfoJson({ verification: 'yeni_deger' })).verification).toBe('notRequested');
  });

  it('test mağazasını tanır', () => {
    const info = parseCustomerInfo(
      customerInfoJson({
        subscriptions: [{ productId: 'com.acme.premium.annual', store: 'test', status: 'active', isSandbox: true }],
      }),
    );
    expect(info.subscriptions[0]?.store).toBe('test');
  });

  it('Test Store paketini fiyatsız ürün olarak temsil eder', () => {
    const offerings = parseOfferings(
      JSON.stringify({
        currentOfferingId: 'default',
        offerings: [
          {
            identifier: 'default',
            availablePackages: [
              {
                identifier: '$annual',
                product: { identifier: 'com.acme.premium.annual', title: '', price: 0, priceString: '', priceMicros: 0, subscriptionPeriod: 'P1Y', isTestStoreProduct: true },
              },
            ],
          },
        ],
      }),
    );
    expect(offerings.current?.annual?.product).toEqual({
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
  });

  it('mağaza ürününde hasPrice true ve isTestStoreProduct false olur', () => {
    const product = parseOfferings(offeringsJson).current?.annual?.product;
    expect(product).toMatchObject({ hasPrice: true, isTestStoreProduct: false, priceString: '₺599,99' });
  });
});

describe('getOffers', () => {
  it('teklifleri sözleşme biçiminden ayrıştırır ve bilinmeyen türü korur', async () => {
    const { client, native } = await configured();
    const offers = await client.getOffers();
    expect(native.getOffers).toHaveBeenCalledWith({ productId: null });
    expect(offers).toHaveLength(3);
    expect(offers[0]).toEqual({
      store: 'apple',
      kind: 'promotional',
      productId: 'com.acme.premium.annual',
      offerIdentifier: 'winback_50',
      displayName: 'Geri dönüş indirimi',
      isEligible: true,
      requiresSignature: true,
      code: null,
      redemptionUrl: null,
    });
    expect(offers[1]).toMatchObject({ kind: 'offer_code', code: 'SPRING2026' });
    expect(offers[2]).toMatchObject({ kind: 'future_kind', isEligible: false, displayName: '' });
  });

  it('ürün kimliğini iletir ve boş kimliği reddeder', async () => {
    const { client, native } = await configured();
    await client.getOffers({ productId: ' premium_annual ' });
    expect(native.getOffers).toHaveBeenLastCalledWith({ productId: 'premium_annual' });
    await expectCode(client.getOffers({ productId: '  ' }), 'validation_failed');
  });

  it('sunucunun teklif hatalarını tanır', async () => {
    const { client, native } = await configured();
    native.getOffers.mockRejectedValueOnce(nativeError('offer_not_found', 'yok', { code: 'offer_not_found', status: 404 }));
    const error = await expectCode(client.getOffers(), 'offer_not_found');
    expect(error.status).toBe(404);
  });
});

describe('teklifle satın alma ve teklif kodu', () => {
  async function offersOf(client: MonaryoClient): Promise<StoreOffer[]> {
    return client.getOffers();
  }

  it('teklifin yalnız kimliğini yerel tarafa iletir', async () => {
    const { client, native } = await configured();
    const pkg = (await client.getOfferings()).current?.annual as Package;
    const [promotional] = await offersOf(client);
    await client.purchasePackage(pkg, { offer: promotional as StoreOffer });
    expect(native.purchasePackage).toHaveBeenCalledWith({
      offeringIdentifier: 'default',
      packageIdentifier: '$annual',
      offer: { store: 'apple', kind: 'promotional', productId: 'com.acme.premium.annual', offerIdentifier: 'winback_50' },
    });
  });

  it('teklif kodunu satın almada reddeder ve bozuk teklifi kabul etmez', async () => {
    const { client, native } = await configured();
    const pkg = (await client.getOfferings()).current?.annual as Package;
    const offers = await offersOf(client);
    await expectCode(client.purchasePackage(pkg, { offer: offers[1] as StoreOffer }), 'offer_not_supported');
    await expectCode(client.purchasePackage(pkg, { offer: { kind: 'promotional' } as never }), 'validation_failed');
    expect(native.purchasePackage).not.toHaveBeenCalled();
  });

  it('yerel teklif hatalarını eşler', async () => {
    const { client, native } = await configured();
    const pkg = (await client.getOfferings()).current?.annual as Package;
    const [promotional] = await offersOf(client);
    native.purchasePackage.mockRejectedValueOnce(nativeError('offer_not_supported', 'desteklenmiyor'));
    await expectCode(client.purchasePackage(pkg, { offer: promotional as StoreOffer }), 'offer_not_supported');
    native.purchasePackage.mockRejectedValueOnce(nativeError('signature_verification_failed', 'imza'));
    await expectCode(client.purchasePackage(pkg), 'signature_verification_failed');
    native.purchasePackage.mockRejectedValueOnce(nativeError('test_store_disabled', 'kapalı', { code: 'test_store_disabled', status: 409 }));
    await expectCode(client.purchasePackage(pkg), 'test_store_disabled');
  });

  it("iOS'ta kod kullanım ekranı teklifsiz açılır; teklif verilirse offer_code olmalıdır", async () => {
    const { client, native } = await configured('ios');
    await client.presentOfferCodeRedemption();
    expect(native.presentOfferCodeRedemption).toHaveBeenLastCalledWith({});
    const offers = await offersOf(client);
    await client.presentOfferCodeRedemption({ offer: offers[1] as StoreOffer });
    expect(native.presentOfferCodeRedemption).toHaveBeenLastCalledWith({
      offer: { store: 'apple', kind: 'offer_code', productId: 'com.acme.premium.annual', offerIdentifier: 'SPRING' },
    });
    await expectCode(client.presentOfferCodeRedemption({ offer: offers[0] as StoreOffer }), 'validation_failed');
  });

  it("Android'de teklif zorunludur ve sunum hatası eşlenir", async () => {
    const { client, native } = await configured('android');
    await expectCode(client.presentOfferCodeRedemption(), 'validation_failed');
    expect(native.presentOfferCodeRedemption).not.toHaveBeenCalled();
    native.presentOfferCodeRedemption.mockRejectedValueOnce(nativeError('presentation_unavailable', 'pencere yok'));
    const offers = await offersOf(client);
    await expectCode(client.presentOfferCodeRedemption({ offer: offers[1] as StoreOffer }), 'presentation_unavailable');
  });
});

describe('presentPaywall ve presentCustomerCenter', () => {
  it('satın alma sonucunu ayrıştırır ve dinleyicilere iletir', async () => {
    const { client, native } = await configured();
    const listener = jest.fn();
    client.addCustomerInfoUpdateListener(listener);
    const result = await client.presentPaywall({ offeringId: 'default' });
    expect(native.presentPaywall).toHaveBeenCalledWith({ offeringId: 'default', placement: null });
    expect(result.result).toBe('purchased');
    expect(result.customerInfo?.appUserId).toBe('user_42');
    expect(listener).toHaveBeenCalledTimes(1);
  });

  it('teklif verilmezse geçerli teklif için null gönderir; iptal sonucunda abone bilgisi yoktur', async () => {
    const { client, native } = await configured();
    native.presentPaywall.mockResolvedValueOnce({ value: JSON.stringify({ result: 'cancelled' }) });
    await expect(client.presentPaywall()).resolves.toEqual({ result: 'cancelled' });
    expect(native.presentPaywall).toHaveBeenCalledWith({ offeringId: null, placement: null });
  });

  it('hata sonucunu tek tip MonaryoError olarak taşır', async () => {
    const { client, native } = await configured();
    native.presentPaywall.mockResolvedValueOnce({
      value: JSON.stringify({ result: 'error', error: { code: 'paywall_unavailable', message: 'paywall yok' } }),
    });
    const result = await client.presentPaywall();
    expect(result.result).toBe('error');
    expect(result.error).toBeInstanceOf(MonaryoError);
    expect(result.error).toMatchObject({ code: 'paywall_not_available', nativeCode: 'paywall_unavailable', message: 'paywall yok' });
  });

  it('bilinmeyen sonuç değerini unexpected_response olarak raporlar', async () => {
    const { client, native } = await configured();
    native.presentPaywall.mockResolvedValueOnce({ value: JSON.stringify({ result: 'belki' }) });
    await expectCode(client.presentPaywall(), 'unexpected_response');
  });

  it('Customer Center seçeneklerini doğrular ve iletir', async () => {
    const { client, native } = await configured('android');
    native.presentCustomerCenter.mockResolvedValueOnce({
      value: JSON.stringify({ result: 'restored', customerInfo: JSON.parse(customerInfoJson()) }),
    });
    const result = await client.presentCustomerCenter({ supportEmail: 'destek@ornek.com', locale: 'tr-TR' });
    expect(native.presentCustomerCenter).toHaveBeenCalledWith({ supportEmail: 'destek@ornek.com', supportUrl: null, locale: 'tr-TR' });
    expect(result).toMatchObject({ result: 'restored', customerInfo: { appUserId: 'user_42' } });
    await expectCode(client.presentCustomerCenter({ supportUrl: 'http://ornek.com/destek' }), 'validation_failed');
    await expect(client.presentCustomerCenter()).resolves.toEqual({ result: 'cancelled' });
  });

  it('configure çağrılmadan not_configured verir', async () => {
    const client = new MonaryoClient(asPlugin(createFakePlugin()), 'ios');
    await expectCode(client.presentPaywall(), 'not_configured');
    await expectCode(client.presentCustomerCenter(), 'not_configured');
    await expectCode(client.getOffers(), 'not_configured');
  });
});
