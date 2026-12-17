import { MonaryoError } from '../errors';
import { MonaryoClient } from '../MonaryoClient';
import type { CustomerInfo, Package } from '../types';
import { asPlugin, createFakePlugin, customerInfoJson, flushPromises, nativeError, type FakePlugin } from './fakePlugin';

const API_KEY = 'mpk_ornek_test_anahtari'; // örnek anahtar; gerçek değil

function setup(platform: 'ios' | 'android' | 'web' = 'ios'): { client: MonaryoClient; native: FakePlugin } {
  const native = createFakePlugin();
  return { client: new MonaryoClient(asPlugin(native), platform), native };
}

const wrap = (value: string) => ({ value });

async function configured(platform: 'ios' | 'android' | 'web' = 'ios') {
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

describe('configure', () => {
  it('gizli anahtarı yerel katmana iletmeden reddeder', async () => {
    const { client, native } = setup();
    await expectMonaryoError(client.configure({ apiKey: 'msk_gizli_ornek' }), 'secret_key_not_allowed');
    expect(native.configure).not.toHaveBeenCalled();
  });

  it.each([[''], ['  mpk_x'], ['mpk_'], ['pk_live_123']])('geçersiz anahtarı reddeder: %p', async (apiKey) => {
    const { client } = setup();
    const error = (await client.configure({ apiKey }).catch((e: unknown) => e)) as MonaryoError;
    expect(['configuration_error', 'invalid_api_key']).toContain(error.code);
  });

  it('appUserId ve baseUrl biçimini doğrular', async () => {
    const { client } = setup();
    await expectMonaryoError(client.configure({ apiKey: API_KEY, appUserId: 'boşluk var' }), 'invalid_app_user_id');
    await expectMonaryoError(client.configure({ apiKey: API_KEY, appUserId: '$anon:1234' }), 'invalid_app_user_id');
    await expectMonaryoError(client.configure({ apiKey: API_KEY, baseUrl: 'ftp://api.monaryo.com' }), 'configuration_error');
    await expectMonaryoError(
      client.configure({ apiKey: API_KEY, android: { consumableProductIds: ['coins', ''] } }),
      'configuration_error',
    );
  });

  it('doğrulanmış değerleri yerel modüle iletir', async () => {
    const { client, native } = setup('android');
    await client.configure({
      apiKey: API_KEY,
      appUserId: 'user_42',
      baseUrl: 'http://localhost:8080/',
      android: { consumableProductIds: ['coins_100', 'coins_100'] },
    });
    expect(native.configure).toHaveBeenCalledWith({
      apiKey: API_KEY,
      appUserId: 'user_42',
      baseUrl: 'http://localhost:8080',
      consumableProductIds: ['coins_100'],
      entitlementVerification: 'informational',
      signingPublicKeys: [],
      useTestStore: false,
      observerMode: false,
      offlinePurchaseAccess: null,
      androidStore: 'google',
      handlesPurchaseIntents: false,
    });
    expect(client.isConfigured()).toBe(true);
  });

  it('eklenti platformda uygulanmamışsa (UNIMPLEMENTED) anlaşılır hata verir', async () => {
    const { client, native } = setup();
    native.configure.mockRejectedValueOnce(Object.assign(new Error('"Monaryo" plugin is not implemented on ios'), { code: 'UNIMPLEMENTED' }));
    await expectMonaryoError(client.configure({ apiKey: API_KEY }), 'native_module_unavailable');
    expect(client.getPlatform()).toBe('ios');
  });

  it('yerel yapılandırma hatasını eşler ve yapılandırılmamış durumda kalır', async () => {
    const { client, native } = setup();
    native.configure.mockRejectedValueOnce(nativeError('invalid_configuration', 'geçersiz'));
    await expectMonaryoError(client.configure({ apiKey: API_KEY }), 'configuration_error');
    expect(client.isConfigured()).toBe(false);
    await expectMonaryoError(client.getCustomerInfo(), 'not_configured');
  });

  it('configure beklenmeden çağrılan yöntemler yapılandırmanın bitmesini bekler', async () => {
    const { client, native } = setup();
    let finish: () => void = () => undefined;
    native.configure.mockImplementationOnce(() => new Promise<void>((resolve) => (finish = () => resolve())));
    const configuring = client.configure({ apiKey: API_KEY });
    const info = client.getCustomerInfo();
    await flushPromises();
    expect(native.getCustomerInfo).not.toHaveBeenCalled();
    finish();
    await configuring;
    expect((await info).appUserId).toBe('user_42');
  });
});

describe('getCustomerInfo', () => {
  it('configure çağrılmadan not_configured hatası verir', async () => {
    await expectMonaryoError(setup().client.getCustomerInfo(), 'not_configured');
  });

  it('yerel JSON yanıtını ayrıştırır ve etkin hakları türetir', async () => {
    const { client, native } = await configured();
    const info = await client.getCustomerInfo({ forceRefresh: true });
    expect(native.getCustomerInfo).toHaveBeenCalledWith({ forceRefresh: true });
    expect(info.entitlements.premium?.isActive).toBe(true);
    expect(Object.keys(info.activeEntitlements)).toEqual(['premium']);
    expect(info.entitlements.pro_tools?.periodType).toBe('trial');
    expect(info.subscriptions[0]?.priceMicros).toBe(59990000);
    expect(info.nonSubscriptions[0]?.transactionId).toBe('GPA.1234-5678');
    expect(client.getCachedCustomerInfo()).toEqual(info);
  });

  it('web ödeme mağazalarını (stripe, paddle, iyzico) tanır', async () => {
    const { client, native } = await configured();
    const stores = ['stripe', 'paddle', 'iyzico'];
    native.getCustomerInfo.mockResolvedValueOnce(
      wrap(customerInfoJson({ subscriptions: stores.map((store) => ({ productId: store, store, status: 'active', periodType: 'normal' })) })),
    );
    expect((await client.getCustomerInfo()).subscriptions.map((item) => item.store)).toEqual(stores);
  });

  it.each(['ios', 'android'] as const)('%s: web ödemesi hiç başlatılmaz ve seçenekleri köprüye geçmez', async (platform) => {
    const { client, native } = setup(platform);
    await client.configure({ apiKey: API_KEY, web: { checkout: 'popup' } });
    expect(native.configure.mock.calls[0]![0]).not.toHaveProperty('web');
    const pkg = (await client.getOfferings()).current!.annual!;
    await client.purchasePackage(pkg, { web: { checkout: 'popup' } });
    expect(native.purchasePackage).toHaveBeenCalledWith({ offeringIdentifier: 'default', packageIdentifier: '$annual' });
    await client.presentPaywall({ web: { checkout: 'popup' } });
    expect(native.presentPaywall).toHaveBeenCalledWith({ offeringId: null, placement: null });
    await expect(client.resumeCheckout()).resolves.toBeNull();
  });

  it('bilinmeyen enum değerlerini unknown yapar (ileriye uyum)', async () => {
    const { client, native } = await configured();
    native.getCustomerInfo.mockResolvedValueOnce(
      wrap(customerInfoJson({ subscriptions: [{ productId: 'p', store: 'galaxy', status: 'frozen', periodType: 'promo' }] })),
    );
    const info = await client.getCustomerInfo();
    expect(info.subscriptions[0]).toMatchObject({ store: 'unknown', status: 'unknown', periodType: 'unknown', willRenew: false });
  });

  it('bozuk yerel yanıtı unexpected_response olarak raporlar', async () => {
    const { client, native } = await configured();
    native.getCustomerInfo.mockResolvedValueOnce(wrap('{"entitlements":{}}'));
    await expectMonaryoError(client.getCustomerInfo(), 'unexpected_response');
    native.getCustomerInfo.mockResolvedValueOnce(wrap('json değil'));
    await expectMonaryoError(client.getCustomerInfo(), 'unexpected_response');
    native.getCustomerInfo.mockResolvedValueOnce({} as never);
    await expectMonaryoError(client.getCustomerInfo(), 'unexpected_response');
  });

  it('ağ hatasını tek tip koda çevirir', async () => {
    const { client, native } = await configured();
    native.getCustomerInfo.mockRejectedValueOnce(nativeError('network_error', 'Ağ hatası'));
    const error = await expectMonaryoError(client.getCustomerInfo(), 'network_error');
    expect(error.isRetryable).toBe(true);
  });
});

describe('addCustomerInfoUpdateListener', () => {
  it('yerel olayları ayrıştırıp dinleyicilere iletir ve aynı içeriği tekrar bildirmez', async () => {
    const { client, native } = await configured();
    const listener = jest.fn();
    const remove = client.addCustomerInfoUpdateListener(listener);

    native.emit(customerInfoJson());
    native.emit(customerInfoJson({ requestedAt: '2026-12-12T10:00:00Z' }));
    expect(listener).toHaveBeenCalledTimes(1);

    native.emit(customerInfoJson({ entitlements: {} }));
    expect(listener).toHaveBeenCalledTimes(2);
    expect((listener.mock.calls[1]?.[0] as CustomerInfo).activeEntitlements).toEqual({});

    remove();
    native.emit(customerInfoJson());
    expect(listener).toHaveBeenCalledTimes(2);
  });

  it('bilinen son değeri yeni dinleyiciye hemen iletir', async () => {
    const { client } = await configured();
    await client.getCustomerInfo();
    const listener = jest.fn();
    client.addCustomerInfoUpdateListener(listener);
    expect(listener).not.toHaveBeenCalled();
    await flushPromises();
    expect(listener).toHaveBeenCalledTimes(1);
  });

  it('hata fırlatan dinleyici diğerlerini engellemez', async () => {
    const { client, native } = await configured();
    const spy = jest.spyOn(console, 'error').mockImplementation(() => undefined);
    const healthy = jest.fn();
    client.addCustomerInfoUpdateListener(() => {
      throw new Error('dinleyici hatası');
    });
    client.addCustomerInfoUpdateListener(healthy);
    native.emit(customerInfoJson());
    expect(healthy).toHaveBeenCalledTimes(1);
    expect(spy).toHaveBeenCalled();
    spy.mockRestore();
  });

  it('bozuk olay yükünü yutmadan raporlar', async () => {
    const { client, native } = await configured();
    const spy = jest.spyOn(console, 'error').mockImplementation(() => undefined);
    const listener = jest.fn();
    client.addCustomerInfoUpdateListener(listener);
    native.emit('{');
    expect(listener).not.toHaveBeenCalled();
    expect(spy).toHaveBeenCalledWith(expect.stringContaining('çözülemedi'), expect.any(MonaryoError));
    spy.mockRestore();
  });

  it('yeniden yapılandırmada yerel olaya ikinci kez abone olmaz', async () => {
    const { client, native } = await configured();
    await client.configure({ apiKey: API_KEY });
    expect(native.listenerCount()).toBe(1);
    expect(native.addListener).toHaveBeenCalledWith('customerInfoUpdated', expect.any(Function));
  });
});

describe('getOfferings', () => {
  it('teklifleri, geçerli teklifi ve paket tiplerini ayrıştırır', async () => {
    const { client } = await configured();
    const offerings = await client.getOfferings();
    expect(offerings.current?.identifier).toBe('default');
    expect(offerings.current?.annual?.product.priceString).toBe('₺599,99');
    expect(offerings.current?.availablePackages.map((p) => p.packageType)).toEqual(['annual', 'custom']);
    expect(offerings.all.lifetime_offer?.lifetime?.offeringIdentifier).toBe('lifetime_offer');
    expect(offerings.all.lifetime_offer?.monthly).toBeNull();
    expect(offerings.current?.metadata).toEqual({ theme: 'dark' });
  });
});

describe('purchasePackage', () => {
  async function annualPackage(client: MonaryoClient): Promise<Package> {
    const offerings = await client.getOfferings();
    const pkg = offerings.current?.annual;
    if (!pkg) throw new Error('paket yok');
    return pkg;
  }

  it('yalnız teklif ve paket kimliğini yerel tarafa iletir ve sonucu dinleyicilere yayar', async () => {
    const { client, native } = await configured();
    const listener = jest.fn();
    client.addCustomerInfoUpdateListener(listener);
    const result = await client.purchasePackage(await annualPackage(client));
    expect(native.purchasePackage).toHaveBeenCalledWith({ offeringIdentifier: 'default', packageIdentifier: '$annual' });
    expect(result.transactionIdentifier).toBe('2000000123');
    expect(result.customerInfo.entitlements.premium?.isActive).toBe(true);
    expect(listener).toHaveBeenCalledTimes(1);
  });

  it('kullanıcı iptalini ve bekleyen ödemeyi ayrı kodlarla döndürür', async () => {
    const { client, native } = await configured('android');
    const pkg = await annualPackage(client);
    native.purchasePackage.mockRejectedValueOnce(nativeError('purchase_cancelled', 'iptal'));
    const cancelled = await expectMonaryoError(client.purchasePackage(pkg), 'purchase_cancelled');
    expect(cancelled.userCancelled).toBe(true);
    native.purchasePackage.mockRejectedValueOnce(nativeError('purchase_pending', 'beklemede'));
    await expectMonaryoError(client.purchasePackage(pkg), 'payment_pending');
  });

  it('aynı anda ikinci satın almayı reddeder ve ilki bitince yeniden izin verir', async () => {
    const { client, native } = await configured();
    const pkg = await annualPackage(client);
    let finish: (value: string) => void = () => undefined;
    native.purchasePackage.mockImplementationOnce(() => new Promise((resolve) => (finish = (json) => resolve(wrap(json)))));
    const first = client.purchasePackage(pkg);
    await expectMonaryoError(client.purchasePackage(pkg), 'purchase_in_progress');
    finish(JSON.stringify({ customerInfo: JSON.parse(customerInfoJson()), productIdentifier: 'p', transactionIdentifier: 't' }));
    await first;
    await expect(client.purchasePackage(pkg)).resolves.toMatchObject({ productIdentifier: 'com.acme.premium.annual' });
  });

  it('geçersiz paket nesnesini reddeder', async () => {
    const { client, native } = await configured();
    await expectMonaryoError(client.purchasePackage({ identifier: '$annual' } as Package), 'product_not_available');
    expect(native.purchasePackage).not.toHaveBeenCalled();
  });
});

describe('restore, sync ve kimlik', () => {
  it('restorePurchases ve syncPurchases güncel bilgiyi döndürür', async () => {
    const { client, native } = await configured();
    await expect(client.restorePurchases()).resolves.toMatchObject({ appUserId: 'user_42' });
    await expect(client.syncPurchases()).resolves.toMatchObject({ appUserId: 'user_42' });
    expect(native.restorePurchases).toHaveBeenCalledTimes(1);
    expect(native.syncPurchases).toHaveBeenCalledTimes(1);
  });

  it('logIn kimliği doğrular, sonucu yayar; logOut anonim kimliğe geçer', async () => {
    const { client, native } = await configured();
    await expectMonaryoError(client.logIn(''), 'invalid_app_user_id');
    expect(native.logIn).not.toHaveBeenCalled();

    const listener = jest.fn();
    client.addCustomerInfoUpdateListener(listener);
    const result = await client.logIn('user_99');
    expect(result).toMatchObject({ created: true, customerInfo: { appUserId: 'user_99' } });
    const info = await client.logOut();
    expect(info.appUserId.startsWith('$anon:')).toBe(true);
    expect(listener).toHaveBeenCalledTimes(2);
  });

  it('getAppUserId ve isAnonymous yerel değerleri döndürür', async () => {
    const { client } = await configured();
    await expect(client.getAppUserId()).resolves.toBe('user_42');
    await expect(client.isAnonymous()).resolves.toBe(false);
  });
});

describe('öznitelikler', () => {
  it('geçerli öznitelikleri null değerleri koruyarak JSON olarak iletir', async () => {
    const { client, native } = await configured();
    const result = await client.setAttributes({ $email: 'ayse@example.com', favorite_team: 'Fenerbahçe', plan_hint: null });
    expect(JSON.parse(native.setAttributes.mock.calls[0]?.[0].attributesJson ?? '')).toEqual({
      $email: 'ayse@example.com',
      favorite_team: 'Fenerbahçe',
      plan_hint: null,
    });
    expect(result).toEqual({ updated: 3, deleted: 0, ignored: [] });
  });

  it('rezerve olmayan $ anahtarlarını, $ip değerini ve desen dışı anahtarları istemcide reddeder', async () => {
    const { client, native } = await configured();
    const error = await expectMonaryoError(
      client.setAttributes({ $ip: '1.2.3.4', $unknown: 'x', '1bad': 'y', ok: 'z'.repeat(501) }),
      'validation_failed',
    );
    expect(error.fields).toEqual({ $ip: 'unknown_reserved_key', $unknown: 'unknown_reserved_key', '1bad': 'invalid_key', ok: 'too_long' });
    await expectMonaryoError(client.setAttributes({}), 'validation_failed');
    const tooMany = Object.fromEntries(Array.from({ length: 51 }, (_, index) => [`k${index}`, 'v']));
    await expectMonaryoError(client.setAttributes(tooMany), 'validation_failed');
    expect(native.setAttributes).not.toHaveBeenCalled();
  });

  it('500 karakter sınırını kod noktası olarak sayar', async () => {
    const { client } = await configured();
    await expect(client.setAttributes({ note: '😀'.repeat(500) })).resolves.toMatchObject({ updated: 1 });
  });

  it('kısayollar doğru rezerve anahtarları kullanır (iOS)', async () => {
    const { client, native } = await configured('ios');
    await client.setEmail('ayse@example.com');
    await client.setDisplayName(null);
    await client.setPhoneNumber('+905551112233');
    await client.setPushToken('abcdef');
    await client.setAdvertisingId('IDFA-1');
    await client.setAttConsentStatus('authorized');
    const sent = native.setAttributes.mock.calls.map(([options]) => JSON.parse(options.attributesJson) as Record<string, unknown>);
    expect(sent).toEqual([
      { $email: 'ayse@example.com' },
      { $displayName: null },
      { $phoneNumber: '+905551112233' },
      { $apnsTokens: 'abcdef' },
      { $idfa: 'IDFA-1' },
      { $attConsentStatus: 'authorized' },
    ]);
  });

  it('Android anahtarlarını kullanır ve ATT durumunu reddeder', async () => {
    const { client, native } = await configured('android');
    await client.setPushToken('fcm-token');
    await client.setAdvertisingId('gaid-1');
    expect(native.setAttributes.mock.calls.map(([options]) => JSON.parse(options.attributesJson) as unknown)).toEqual([{ $fcmTokens: 'fcm-token' }, { $gpsAdId: 'gaid-1' }]);
    await expectMonaryoError(client.setAttConsentStatus('denied'), 'unsupported_platform');
  });

  it('geçersiz ATT değerini reddeder ve sunucu doğrulama hatasını alanlarıyla döndürür', async () => {
    const { client, native } = await configured('ios');
    await expectMonaryoError(client.setAttConsentStatus('maybe' as never), 'validation_failed');
    native.setAttributes.mockRejectedValueOnce(
      nativeError('validation_failed', 'Monaryo API hatası 422', { status: 422, fields: { $email: 'invalid_email' }, traceId: 't-1' }),
    );
    const error = await expectMonaryoError(client.setEmail('bozuk'), 'validation_failed');
    expect(error).toMatchObject({ status: 422, traceId: 't-1', fields: { $email: 'invalid_email' } });
  });
});

describe('web platformu', () => {
  it('push jetonu, reklam kimliği ve ATT için unsupported_platform döndürür', async () => {
    const { client, native } = await configured('web');
    await expectMonaryoError(client.setPushToken('t'), 'unsupported_platform');
    await expectMonaryoError(client.setAdvertisingId('a'), 'unsupported_platform');
    await expectMonaryoError(client.setAttConsentStatus('authorized'), 'unsupported_platform');
    expect(native.setAttributes).not.toHaveBeenCalled();
    await expect(client.setEmail('ayse@example.com')).resolves.toMatchObject({ updated: 1 });
  });
});
