import { MonaryoError, MonaryoErrorCode, normalizeErrorCode } from '../errors';
import { MonaryoClient } from '../MonaryoClient';
import type { StoreOffer } from '../types';
import { createFakeNative, customerInfoJson, nativeError, type FakeNative } from './fakeNative';

const API_KEY = 'mpk_ornek_test_anahtari'; // örnek anahtar; gerçek değil
// contracts/examples/sdk-signature-v1.vectors.json içindeki yalnız test amaçlı açık anahtar.
const TEST_PUBLIC_KEY = 'ebVWLo/mVPlAeLES6KmLp5AfhTrmlb7X4OORC60ElmQ=';

function setup(platform: 'ios' | 'android' = 'ios'): { client: MonaryoClient; native: FakeNative } {
  const native = createFakeNative();
  return { client: new MonaryoClient(() => native, platform), native };
}

async function configured(platform: 'ios' | 'android' = 'ios') {
  const context = setup(platform);
  await context.client.configure({ apiKey: API_KEY });
  return context;
}

async function expectMonaryoError(promise: Promise<unknown>, code: string): Promise<MonaryoError> {
  try {
    await promise;
  } catch (error) {
    expect(error).toBeInstanceOf(MonaryoError);
    expect((error as MonaryoError).code).toBe(code);
    return error as MonaryoError;
  }
  throw new Error(`${code} hatası bekleniyordu`);
}

function offeringsWithTestStoreProduct(): string {
  return JSON.stringify({
    currentOfferingId: 'default',
    offerings: [
      {
        identifier: 'default',
        description: null,
        metadata: {},
        availablePackages: [
          {
            identifier: '$monthly',
            product: {
              identifier: 'com.acme.premium.monthly',
              title: 'com.acme.premium.monthly',
              description: '',
              price: 0,
              priceString: '',
              priceMicros: 0,
              currencyCode: null,
              subscriptionPeriod: 'P1M',
              basePlanId: null,
              isTestStoreProduct: true,
            },
          },
        ],
      },
    ],
  });
}

describe('configure (1.1.0 seçenekleri)', () => {
  it('varsayılan olarak informational kip, boş anahtar listesi ve gerçek mağaza iletir', async () => {
    const { client, native } = setup();
    await client.configure({ apiKey: API_KEY });
    expect(native.configure).toHaveBeenCalledWith(API_KEY, null, null, [], 'informational', [], false, false, 'google', false, null);
  });

  it('doğrulama kipini, gömülü anahtarları ve Test Store seçeneğini iletir', async () => {
    const { client, native } = setup('android');
    await client.configure({
      apiKey: API_KEY,
      entitlementVerification: 'enforced',
      signingPublicKeys: [TEST_PUBLIC_KEY, ` ${TEST_PUBLIC_KEY} `],
      useTestStore: true,
    });
    expect(native.configure).toHaveBeenCalledWith(API_KEY, null, null, [], 'enforced', [TEST_PUBLIC_KEY], true, false, 'google', false, null);
  });

  it.each([
    [{ entitlementVerification: 'strict' }],
    [{ signingPublicKeys: ['bm90LWEta2V5'] }],
    [{ signingPublicKeys: ['%%%%'] }],
    [{ signingPublicKeys: TEST_PUBLIC_KEY }],
    [{ useTestStore: 'yes' }],
  ])('geçersiz seçeneği yerel katmana iletmeden reddeder: %p', async (extra) => {
    const { client, native } = setup();
    await expectMonaryoError(client.configure({ apiKey: API_KEY, ...(extra as object) }), 'configuration_error');
    expect(native.configure).not.toHaveBeenCalled();
  });
});

describe('CustomerInfo.verification ve Test Store modeli', () => {
  it('doğrulama sonucunu okur; alan yoksa ya da tanınmıyorsa notRequested olur', async () => {
    const { client, native } = await configured();
    native.getCustomerInfo.mockResolvedValueOnce(customerInfoJson({ verification: 'verified' }));
    expect((await client.getCustomerInfo()).verification).toBe('verified');
    native.getCustomerInfo.mockResolvedValueOnce(customerInfoJson({ verification: 'failed' }));
    expect((await client.getCustomerInfo()).verification).toBe('failed');
    native.getCustomerInfo.mockResolvedValueOnce(customerInfoJson());
    expect((await client.getCustomerInfo()).verification).toBe('notRequested');
    native.getCustomerInfo.mockResolvedValueOnce(customerInfoJson({ verification: 'partial' }));
    expect((await client.getCustomerInfo()).verification).toBe('notRequested');
  });

  it('yalnız doğrulama sonucu değişince dinleyicileri bilgilendirir', async () => {
    const { client, native } = await configured();
    const listener = jest.fn();
    client.addCustomerInfoUpdateListener(listener);
    await client.getCustomerInfo();
    native.getCustomerInfo.mockResolvedValueOnce(customerInfoJson({ verification: 'failed' }));
    await client.getCustomerInfo();
    expect(listener.mock.calls.map(([info]) => (info as { verification: string }).verification)).toEqual(['notRequested', 'failed']);
  });

  it('Test Store işlemlerinin mağazasını test olarak tanır', async () => {
    const { client, native } = await configured();
    native.getCustomerInfo.mockResolvedValueOnce(
      customerInfoJson({ subscriptions: [{ productId: 'com.acme.premium.monthly', store: 'test', status: 'active', isSandbox: true }] }),
    );
    expect((await client.getCustomerInfo()).subscriptions[0]).toMatchObject({ store: 'test', isSandbox: true });
  });

  it('Test Store ürününü fiyatsız olarak temsil eder; normal ürünlerde fiyat vardır', async () => {
    const { client, native } = await configured();
    expect((await client.getOfferings()).current?.annual?.product).toMatchObject({ isTestStoreProduct: false, hasPrice: true });
    native.getOfferings.mockResolvedValueOnce(offeringsWithTestStoreProduct());
    const product = (await client.getOfferings()).current?.monthly?.product;
    expect(product).toMatchObject({
      identifier: 'com.acme.premium.monthly',
      title: 'com.acme.premium.monthly',
      isTestStoreProduct: true,
      hasPrice: false,
      price: 0,
      priceString: '',
      currencyCode: null,
      subscriptionPeriod: 'P1M',
    });
  });
});

describe('getOffers', () => {
  it('teklifleri ayrıştırır: eligible/isEligible ikisi de okunur, bilinmeyen tür unknown olur', async () => {
    const { client, native } = await configured();
    const offers = await client.getOffers();
    expect(native.getOffers).toHaveBeenCalledWith(null);
    expect(offers).toHaveLength(3);
    expect(offers[0]).toEqual({
      store: 'apple',
      kind: 'promotional',
      productId: 'com.acme.premium.annual',
      offerIdentifier: 'annual_comeback_50',
      displayName: 'Geri dönüş indirimi',
      isEligible: true,
      requiresSignature: true,
      code: null,
      redemptionUrl: null,
    });
    expect(offers[1]).toMatchObject({ store: 'google', kind: 'offer_code', isEligible: true, code: 'BAHAR2026' });
    expect(offers[2]).toMatchObject({ kind: 'unknown', isEligible: false, code: null, redemptionUrl: null });
  });

  it('ürün kimliğini kırpıp iletir; boş kimliği reddeder', async () => {
    const { client, native } = await configured();
    await client.getOffers(' com.acme.premium.annual ');
    expect(native.getOffers).toHaveBeenCalledWith('com.acme.premium.annual');
    await expectMonaryoError(client.getOffers('  '), 'validation_failed');
  });

  it('bozuk yerel yanıtı unexpected_response olarak raporlar', async () => {
    const { client, native } = await configured();
    native.getOffers.mockResolvedValueOnce(JSON.stringify({ offers: [{ kind: 'promotional' }] }));
    await expectMonaryoError(client.getOffers(), 'unexpected_response');
  });

  it('enforced kipte imza hatasını tek tip koda çevirir', async () => {
    const { client, native } = await configured();
    native.getOffers.mockRejectedValueOnce(nativeError('signature_verification_failed', 'imza doğrulanamadı'));
    await expectMonaryoError(client.getOffers(), 'signature_verification_failed');
  });
});

describe('purchasePackage + teklif', () => {
  async function fixtures(client: MonaryoClient) {
    const pkg = (await client.getOfferings()).current?.annual;
    const offer = (await client.getOffers())[0];
    if (!pkg || !offer) throw new Error('paket ya da teklif yok');
    return { pkg, offer };
  }

  it('teklifi JSON olarak paket kimlikleriyle birlikte iletir', async () => {
    const { client, native } = await configured();
    const { pkg, offer } = await fixtures(client);
    await client.purchasePackage(pkg, { offer });
    const [offeringId, packageId, offerJson] = native.purchasePackage.mock.calls[0] ?? [];
    expect([offeringId, packageId]).toEqual(['default', '$annual']);
    expect(JSON.parse(offerJson ?? 'null')).toEqual(offer);
  });

  it('teklif null ise teklifsiz satın alır', async () => {
    const { client, native } = await configured();
    const { pkg } = await fixtures(client);
    await client.purchasePackage(pkg, { offer: null });
    expect(native.purchasePackage).toHaveBeenCalledWith('default', '$annual', null);
  });

  it('geçersiz teklifi yerel tarafa iletmeden reddeder', async () => {
    const { client, native } = await configured();
    const { pkg, offer } = await fixtures(client);
    await expectMonaryoError(client.purchasePackage(pkg, { offer: { ...offer, offerIdentifier: '' } }), 'validation_failed');
    await expectMonaryoError(client.purchasePackage(pkg, { offer: 'teklif' as unknown as StoreOffer }), 'validation_failed');
    expect(native.purchasePackage).not.toHaveBeenCalled();
  });

  it.each(['offer_not_eligible', 'offer_not_found', 'offer_not_supported', 'invalid_nonce', 'test_store_disabled'])(
    'yerel teklif hatasını korur: %s',
    async (code) => {
      const { client, native } = await configured();
      const { pkg, offer } = await fixtures(client);
      native.purchasePackage.mockRejectedValueOnce(nativeError(code, 'reddedildi', { status: code.startsWith('offer_not_s') ? undefined : 409 }));
      await expectMonaryoError(client.purchasePackage(pkg, { offer }), code);
    },
  );
});

describe('presentOfferCodeRedemption', () => {
  it("iOS'ta teklif olmadan App Store kod ekranını açar", async () => {
    const { client, native } = await configured('ios');
    await client.presentOfferCodeRedemption();
    expect(native.presentOfferCodeRedemption).toHaveBeenCalledWith(null);
  });

  it("Android'de teklif ister ve teklifi iletir", async () => {
    const { client, native } = await configured('android');
    await expectMonaryoError(client.presentOfferCodeRedemption(), 'validation_failed');
    const offer = (await client.getOffers())[1];
    if (!offer) throw new Error('teklif yok');
    await client.presentOfferCodeRedemption(offer);
    expect(JSON.parse(native.presentOfferCodeRedemption.mock.calls[0]?.[0] ?? 'null')).toMatchObject({
      kind: 'offer_code',
      redemptionUrl: 'https://play.google.com/redeem?code=BAHAR2026',
    });
  });

  it('ekran açılamazsa presentation_unavailable döndürür', async () => {
    const { client, native } = await configured('ios');
    native.presentOfferCodeRedemption.mockRejectedValueOnce(nativeError('presentation_unavailable', 'etkin pencere yok'));
    await expectMonaryoError(client.presentOfferCodeRedemption(), 'presentation_unavailable');
  });
});

describe('presentPaywall', () => {
  it('teklif kimliğini iletir ve satın alma sonucunu dinleyicilere yayar', async () => {
    const { client, native } = await configured();
    const listener = jest.fn();
    client.addCustomerInfoUpdateListener(listener);
    native.presentPaywall.mockResolvedValueOnce(JSON.stringify({ result: 'purchased', customerInfo: JSON.parse(customerInfoJson()) }));
    const result = await client.presentPaywall({ offeringId: 'default' });
    expect(native.presentPaywall).toHaveBeenCalledWith('default', null);
    expect(result.result).toBe('purchased');
    expect(result.error).toBeNull();
    expect(result.customerInfo?.entitlements.premium?.isActive).toBe(true);
    expect(listener).toHaveBeenCalledTimes(1);
  });

  it('kapatılınca cancelled döndürür; teklif verilmezse geçerli teklif kullanılır', async () => {
    const { client, native } = await configured();
    await expect(client.presentPaywall()).resolves.toEqual({ result: 'cancelled', customerInfo: null, error: null });
    expect(native.presentPaywall).toHaveBeenCalledWith(null, null);
  });

  it('yerel hata kodunu tek tip koda çevirerek error sonucu verir', async () => {
    const { client, native } = await configured('android');
    native.presentPaywall.mockResolvedValueOnce(
      JSON.stringify({ result: 'error', error: { code: 'paywall_not_available', message: "Teklifte paywall yok." } }),
    );
    const result = await client.presentPaywall();
    expect(result.result).toBe('error');
    expect(result.error).toBeInstanceOf(MonaryoError);
    expect(result.error).toMatchObject({ code: 'paywall_unavailable', nativeCode: 'paywall_not_available', message: 'Teklifte paywall yok.' });
  });

  it('aynı anda ikinci ekranı reddeder', async () => {
    const { client, native } = await configured();
    let close: (json: string) => void = () => undefined;
    native.presentPaywall.mockImplementationOnce(() => new Promise<string>((resolve) => (close = resolve)));
    const first = client.presentPaywall();
    await expectMonaryoError(client.presentCustomerCenter(), 'presentation_unavailable');
    close(JSON.stringify({ result: 'restored', customerInfo: JSON.parse(customerInfoJson()) }));
    await expect(first).resolves.toMatchObject({ result: 'restored' });
    await expect(client.presentPaywall()).resolves.toMatchObject({ result: 'cancelled' });
  });

  it('geçersiz teklif kimliğini ve bozuk yerel yanıtı reddeder', async () => {
    const { client, native } = await configured();
    await expectMonaryoError(client.presentPaywall({ offeringId: '' }), 'validation_failed');
    native.presentPaywall.mockResolvedValueOnce(JSON.stringify({ result: 'opened' }));
    await expectMonaryoError(client.presentPaywall(), 'unexpected_response');
  });

  it('configure çağrılmadan not_configured verir', async () => {
    await expectMonaryoError(setup().client.presentPaywall(), 'not_configured');
  });
});

describe('presentCustomerCenter', () => {
  it('doğrulanmış seçenekleri JSON olarak iletir', async () => {
    const { client, native } = await configured();
    await client.presentCustomerCenter({
      supportEmail: ' destek@ornek.com ',
      supportUrl: 'https://ornek.com/destek',
      locale: 'tr-TR',
      strings: { title: 'Aboneliğim' },
    });
    expect(JSON.parse(native.presentCustomerCenter.mock.calls[0]?.[0] ?? 'null')).toEqual({
      supportEmail: 'destek@ornek.com',
      supportUrl: 'https://ornek.com/destek',
      locale: 'tr-TR',
      strings: { title: 'Aboneliğim' },
    });
  });

  it('seçenek verilmezse boş nesne iletir ve geri yükleme sonucunu döndürür', async () => {
    const { client, native } = await configured();
    native.presentCustomerCenter.mockResolvedValueOnce(JSON.stringify({ result: 'restored', customerInfo: JSON.parse(customerInfoJson()) }));
    const result = await client.presentCustomerCenter();
    expect(native.presentCustomerCenter).toHaveBeenCalledWith('{}');
    expect(result.result).toBe('restored');
    expect(client.getCachedCustomerInfo()?.appUserId).toBe('user_42');
  });

  it.each([
    [{ supportEmail: 'bozuk' }, 'supportEmail'],
    [{ supportUrl: 'mailto:destek@ornek.com' }, 'supportUrl'],
    [{ locale: 'türkçe' }, 'locale'],
    [{ strings: { title: 1 } }, 'strings'],
  ])('geçersiz seçeneği reddeder: %p', async (options, field) => {
    const { client, native } = await configured();
    const error = await expectMonaryoError(client.presentCustomerCenter(options as never), 'validation_failed');
    expect(Object.keys(error.fields)).toEqual([field]);
    expect(native.presentCustomerCenter).not.toHaveBeenCalled();
  });
});

describe('1.1.0 hata kodları', () => {
  it.each([
    ['invalid_nonce', MonaryoErrorCode.InvalidNonce],
    ['offer_not_found', MonaryoErrorCode.OfferNotFound],
    ['offer_not_eligible', MonaryoErrorCode.OfferNotEligible],
    ['test_store_disabled', MonaryoErrorCode.TestStoreDisabled],
    ['signature_verification_failed', MonaryoErrorCode.SignatureVerificationFailed],
    ['offer_not_supported', MonaryoErrorCode.OfferNotSupported],
    ['presentation_unavailable', MonaryoErrorCode.PresentationUnavailable],
    ['paywall_unavailable', MonaryoErrorCode.PaywallUnavailable],
    ['paywall_no_packages', MonaryoErrorCode.PaywallUnavailable],
    ['invalid_paywall', MonaryoErrorCode.InvalidPaywall],
    ['unsupported_paywall_schema', MonaryoErrorCode.InvalidPaywall],
  ])('%s → %s', (raw, expected) => {
    expect(normalizeErrorCode(raw)).toBe(expected);
  });
});
