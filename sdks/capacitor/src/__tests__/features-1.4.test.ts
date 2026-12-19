import { MemoryStorage, Monaryo as JsMonaryo, MonaryoError as JsSdkError } from '@monaryo/sdk';

import { appAccountToken, obfuscatedAccountId, sha256 } from '../accountToken';
import { MonaryoError, PurchaseFailureReason, fromNativeError } from '../errors';
import { MonaryoClient } from '../MonaryoClient';
import type { LogLevel, Package, PurchaseIntent } from '../types';
import { MonaryoWeb, applyWebLogLevel, applyWebPaywallVariables, toMonaryoError } from '../web';
import { createFakePlugin, flushPromises, nativeError, type FakePlugin } from './fakePlugin';

const API_KEY = 'mpk_ornek_test_anahtari'; // örnek anahtar; gerçek değil

async function configured(platform: 'ios' | 'android' | 'web' = 'ios', options: Record<string, unknown> = {}) {
  const native = createFakePlugin();
  const client = new MonaryoClient(native, platform);
  await client.configure({ apiKey: API_KEY, ...options });
  return { client, native };
}

async function firstPackage(client: MonaryoClient): Promise<Package> {
  const pkg = (await client.getOfferings()).current?.availablePackages[0];
  if (!pkg) throw new Error('örnek teklifte paket yok');
  return pkg;
}

async function caught(promise: Promise<unknown>): Promise<MonaryoError> {
  const error = await promise.then(
    () => null,
    (reason: unknown) => reason,
  );
  expect(error).toBeInstanceOf(MonaryoError);
  return error as MonaryoError;
}

async function expectCode(promise: Promise<unknown>, code: string, fields?: Record<string, string>) {
  const error = await caught(promise);
  expect(error.code).toBe(code);
  if (fields) expect(error.fields).toEqual(fields);
}

/** Sahte eklentide çağrılan yöntemlerin adları. */
function calledMethods(native: FakePlugin): string[] {
  return Object.entries(native)
    .filter(([, value]) => jest.isMockFunction(value) && value.mock.calls.length > 0)
    .map(([name]) => name)
    .sort();
}

describe('satın alma hata nedenleri (sözleşme 7.5)', () => {
  it('sabitler sözleşmedeki nedenlerle birebir aynıdır', () => {
    expect(Object.values(PurchaseFailureReason).sort()).toEqual(
      [
        'billing_unavailable',
        'cancelled',
        'developer_error',
        'feature_not_supported',
        'insufficient_funds',
        'network_error',
        'not_entitled',
        'offer_invalid',
        'offer_not_eligible',
        'pending',
        'product_already_owned',
        'product_not_available',
        'product_not_owned',
        'store_problem',
        'store_unavailable',
      ].sort(),
    );
  });

  it('köprüden gelen failureReason ve storeCode alanlarını taşır; code değişmez', () => {
    // Android: Play `SERVICE_UNAVAILABLE` → Kotlin `store_problem` kodu, neden `store_unavailable`.
    const android = fromNativeError(
      nativeError('store_problem', 'Mağaza yanıt vermiyor.', { code: 'store_problem', failureReason: 'store_unavailable', storeCode: 'SERVICE_UNAVAILABLE(2)' }),
    );
    expect(android.code).toBe('store_error');
    expect(android.nativeCode).toBe('store_problem');
    expect(android.failureReason).toBe(PurchaseFailureReason.StoreUnavailable);
    expect(android.storeCode).toBe('SERVICE_UNAVAILABLE(2)');

    // iOS: StoreKit ağ hatası `store_error` kodunu korur.
    const ios = fromNativeError(
      nativeError('store_error', 'Mağazaya ulaşılamadı.', { code: 'store_error', failureReason: 'network_error', storeCode: 'StoreKitError.networkError' }),
    );
    expect(ios.code).toBe('store_error');
    expect(ios.failureReason).toBe(PurchaseFailureReason.NetworkError);
    expect(ios.storeCode).toBe('StoreKitError.networkError');
  });

  it('mağaza dışı hatalarda ve metin olmayan değerlerde alanlar null kalır', () => {
    const server = fromNativeError(nativeError('validation_failed', 'x', { status: 422 }));
    expect(server.failureReason).toBeNull();
    expect(server.storeCode).toBeNull();
    const odd = fromNativeError(nativeError('store_error', 'x', { failureReason: 7, storeCode: '' }));
    expect(odd.failureReason).toBeNull();
    expect(odd.storeCode).toBeNull();
    expect(new MonaryoError({ code: 'network_error', message: 'ağ yok' }).failureReason).toBeNull();
  });

  it('satın alma reddinde nedeni ve mağaza kodunu uygulamaya ulaştırır', async () => {
    const { client, native } = await configured('android');
    const pkg = await firstPackage(client);
    native.purchasePackage.mockRejectedValueOnce(nativeError('purchase_cancelled', 'iptal', { code: 'purchase_cancelled', failureReason: 'cancelled' }));
    const cancelled = await caught(client.purchasePackage(pkg));
    expect(cancelled.userCancelled).toBe(true);
    expect(cancelled.failureReason).toBe('cancelled');
    expect(cancelled.storeCode).toBeNull();

    native.purchasePackage.mockRejectedValueOnce(
      nativeError('billing_unavailable', 'Ödeme kapalı.', { code: 'billing_unavailable', failureReason: 'billing_unavailable', storeCode: 'BILLING_UNAVAILABLE(3)' }),
    );
    const billing = await caught(client.purchasePackage(pkg));
    expect(billing.code).toBe('store_not_available');
    expect(billing.failureReason).toBe('billing_unavailable');
    expect(billing.storeCode).toBe('BILLING_UNAVAILABLE(3)');
  });

  it("web: @monaryo/sdk hatasındaki nedeni ve mağaza kodunu taşır; alanlar yoksa null kalır", () => {
    const withReason = new JsSdkError({ code: 'store_error', status: 0, message: 'Ödeme sağlayıcısına ulaşılamadı.' });
    // Alanlar @monaryo/sdk 1.4.0 ile gelir; kurulu sürümden bağımsız sınamak için doğrudan tanımlanır.
    Object.defineProperty(withReason, 'failureReason', { value: 'network_error', configurable: true });
    Object.defineProperty(withReason, 'storeCode', { value: 'card_declined', configurable: true });
    const mapped = toMonaryoError(withReason);
    expect(mapped.code).toBe('store_error');
    expect(mapped.failureReason).toBe('network_error');
    expect(mapped.storeCode).toBe('card_declined');

    const without = new JsSdkError({ code: 'network_error', status: 0, message: 'ağ yok' });
    Object.defineProperty(without, 'failureReason', { value: undefined, configurable: true });
    Object.defineProperty(without, 'storeCode', { value: null, configurable: true });
    expect(toMonaryoError(without).failureReason).toBeNull();
    expect(toMonaryoError(without).storeCode).toBeNull();
  });
});

describe('satın alma denemesi olayları (sözleşme 3.6.1)', () => {
  it('sarmalayıcı olay göndermez: satın alma ve geri yükleme tek köprü çağrısıdır', async () => {
    const { client, native } = await configured('ios');
    const pkg = await firstPackage(client);
    jest.clearAllMocks();

    await client.purchasePackage(pkg);
    expect(calledMethods(native)).toEqual(['purchasePackage']);

    jest.clearAllMocks();
    native.purchasePackage.mockRejectedValueOnce(nativeError('store_error', 'x', { failureReason: 'store_problem' }));
    await expectCode(client.purchasePackage(pkg), 'store_error');
    expect(calledMethods(native)).toEqual(['purchasePackage']);

    jest.clearAllMocks();
    await client.restorePurchases();
    expect(calledMethods(native)).toEqual(['restorePurchases']);
  });
});

describe('setLogLevel', () => {
  it.each(['none', 'error', 'warn', 'info', 'debug'] as const)("%s düzeyini alttaki SDK'ya iletir", async (level) => {
    const { client, native } = await configured('android');
    await expect(client.setLogLevel(level)).resolves.toBeUndefined();
    expect(native.setLogLevel).toHaveBeenCalledWith({ level });
  });

  it('configure çağrısından önce de kullanılabilir', async () => {
    const native = createFakePlugin();
    const client = new MonaryoClient(native, 'ios');
    await client.setLogLevel('debug');
    expect(native.setLogLevel).toHaveBeenCalledWith({ level: 'debug' });
    expect(native.configure).not.toHaveBeenCalled();
  });

  it('geçersiz düzeyi köprüye göndermez', async () => {
    const { client, native } = await configured();
    await expectCode(client.setLogLevel('verbose' as never), 'validation_failed', { level: 'invalid_value' });
    await expectCode(client.setLogLevel(undefined as never), 'validation_failed');
    expect(native.setLogLevel).not.toHaveBeenCalled();
  });

  it('eklenti reddini MonaryoError olarak döndürür', async () => {
    const { client, native } = await configured();
    native.setLogLevel.mockRejectedValueOnce(nativeError('validation_failed', 'Geçersiz günlük düzeyi: info', { code: 'validation_failed' }));
    await expectCode(client.setLogLevel('info'), 'validation_failed');
    native.setLogLevel.mockRejectedValueOnce(Object.assign(new Error('"Monaryo" plugin is not implemented on ios'), { code: 'UNIMPLEMENTED' }));
    await expectCode(client.setLogLevel('info'), 'native_module_unavailable');
  });

  it("web: düzeyi @monaryo/sdk'nın statik ayarlayıcısına yazar", () => {
    const written: string[] = [];
    class SdkWithLogLevel {
      static get logLevel(): LogLevel {
        return 'warn';
      }

      static set logLevel(level: LogLevel) {
        written.push(level);
      }
    }
    applyWebLogLevel(SdkWithLogLevel, 'debug');
    applyWebLogLevel(SdkWithLogLevel, 'none');
    expect(written).toEqual(['debug', 'none']);
  });

  it('web: ayarlayıcısı olmayan (1.4.0 öncesi) @monaryo/sdk ile sessizce geçmez, unsupported_platform verir', () => {
    class OldSdk {}
    let error: unknown = null;
    try {
      applyWebLogLevel(OldSdk, 'debug');
    } catch (reason) {
      error = reason;
    }
    expect(error).toBeInstanceOf(MonaryoError);
    expect((error as MonaryoError).code).toBe('unsupported_platform');
    expect((OldSdk as { logLevel?: unknown }).logLevel).toBeUndefined();
  });

  it("web: istemci kurulu @monaryo/sdk'nın desteğine göre iletir ya da unsupported_platform verir", async () => {
    const client = new MonaryoClient(new MonaryoWeb({ storage: new MemoryStorage() }), 'web');
    const sdk = JsMonaryo as unknown as { logLevel?: LogLevel };
    if (typeof Object.getOwnPropertyDescriptor(JsMonaryo, 'logLevel')?.set === 'function') {
      const previous = sdk.logLevel;
      try {
        await expect(client.setLogLevel('error')).resolves.toBeUndefined();
        expect(sdk.logLevel).toBe('error');
      } finally {
        if (previous !== undefined) sdk.logLevel = previous;
      }
    } else {
      await expectCode(client.setLogLevel('error'), 'unsupported_platform');
    }
  });
});

describe('restorePurchases({ syncWithAppStore })', () => {
  it('varsayılan olarak App Store eşitlemesi istemez; seçeneği iletir', async () => {
    const { client, native } = await configured('ios');
    await client.restorePurchases();
    expect(native.restorePurchases).toHaveBeenLastCalledWith({ syncWithAppStore: false });
    await client.restorePurchases({ syncWithAppStore: true });
    expect(native.restorePurchases).toHaveBeenLastCalledWith({ syncWithAppStore: true });
    await client.restorePurchases({ syncWithAppStore: false });
    expect(native.restorePurchases).toHaveBeenLastCalledWith({ syncWithAppStore: false });
    // Sessiz eşitleme ayrı köprü yöntemidir ve kullanıcıdan parola istemez.
    await client.syncPurchases();
    expect(native.restorePurchases).toHaveBeenCalledTimes(3);
    expect(native.syncPurchases).toHaveBeenCalledTimes(1);
  });

  it('geçersiz seçeneği köprüye göndermez', async () => {
    const { client, native } = await configured('ios');
    await expectCode(client.restorePurchases({ syncWithAppStore: 'yes' as never }), 'validation_failed', { syncWithAppStore: 'invalid_value' });
    expect(native.restorePurchases).not.toHaveBeenCalled();
  });

  it('parola ekranı kapatılırsa iptal hatasını nedeniyle döndürür', async () => {
    const { client, native } = await configured('ios');
    native.restorePurchases.mockRejectedValueOnce(nativeError('purchase_cancelled', 'iptal', { code: 'purchase_cancelled', failureReason: 'cancelled' }));
    const error = await caught(client.restorePurchases({ syncWithAppStore: true }));
    expect(error.userCancelled).toBe(true);
    expect(error.failureReason).toBe('cancelled');
  });
});

describe('getFlow', () => {
  it('belgeyi sunucunun gönderdiği haliyle döndürür', async () => {
    const { client, native } = await configured('ios');
    expect(await client.getFlow('onboarding')).toEqual({
      id: 'onboarding',
      version: 3,
      document: { schemaVersion: 1, defaultLocale: 'tr', screens: [], 'x-future': true },
    });
    expect(native.getFlow).toHaveBeenCalledWith({ flowId: 'onboarding' });
  });

  it('kimliği doğrular, hataları fırlatır, bozuk yanıtı reddeder', async () => {
    const { client, native } = await configured('android');
    await expectCode(client.getFlow('Bad Id'), 'validation_failed');
    expect(native.getFlow).not.toHaveBeenCalled();
    native.getFlow.mockRejectedValueOnce(nativeError('flow_not_found', 'Akış yayında değil.', { code: 'flow_not_found' }));
    await expectCode(client.getFlow('onboarding'), 'flow_not_found');
    native.getFlow.mockResolvedValueOnce({ value: JSON.stringify({ id: 'onboarding', version: 3, document: [] }) });
    await expectCode(client.getFlow('onboarding'), 'unexpected_response');
  });
});

describe('deferStoreMessages', () => {
  it.each(['android', 'ios'] as const)('%s: eklentiyi çağırır ve çözülür', async (platform) => {
    const { client, native } = await configured(platform);
    await expect(client.deferStoreMessages()).resolves.toBeUndefined();
    expect(native.deferStoreMessages).toHaveBeenCalledTimes(1);
  });

  it('web: karşılığı yoktur, bir şey yapmadan çözülür', async () => {
    const web = new MonaryoWeb({ storage: new MemoryStorage() });
    await expect(web.deferStoreMessages()).resolves.toBeUndefined();
  });
});

describe('showInAppMessages', () => {
  it.each(['android', 'ios'] as const)('%s: eklentiyi çağırır ve çözülür', async (platform) => {
    const { client, native } = await configured(platform);
    await expect(client.showInAppMessages()).resolves.toBeUndefined();
    expect(native.showInAppMessages).toHaveBeenCalledTimes(1);
  });

  it('yapılandırma ister; etkin Activity yoksa presentation_unavailable verir', async () => {
    const native = createFakePlugin();
    const client = new MonaryoClient(native, 'android');
    await expectCode(client.showInAppMessages(), 'not_configured');
    await client.configure({ apiKey: API_KEY });
    native.showInAppMessages.mockRejectedValueOnce(nativeError('presentation_unavailable', 'Etkin bir Activity yok.', { code: 'presentation_unavailable' }));
    await expectCode(client.showInAppMessages(), 'presentation_unavailable');
  });

  it('web: karşılığı yoktur, bir şey yapmadan çözülür', async () => {
    const web = new MonaryoWeb({ storage: new MemoryStorage() });
    await expect(web.showInAppMessages()).resolves.toBeUndefined();
  });
});

describe("App Store'dan başlatılan satın alma (purchase intent)", () => {
  const event = { requestId: 'req_1', productIdentifier: 'com.acme.premium.annual', winBackOfferIdentifier: null };

  it('dinleyici verilmediyse yerel varsayılan korunur: olay dinlenmez, bayrak kapalıdır', async () => {
    const { native } = await configured('ios');
    expect(native.configure.mock.calls[0]?.[0].handlesPurchaseIntents).toBe(false);
    expect(native.purchaseIntentListenerCount()).toBe(0);
  });

  it('dinleyiciyi yerel yapılandırmadan önce bağlar ve bayrağı açar', async () => {
    const native = createFakePlugin();
    native.configure.mockImplementationOnce(async () => {
      // Açılışta gelen niyet kaçmamalı: yerel configure çağrıldığında olay zaten dinleniyor olmalıdır.
      expect(native.purchaseIntentListenerCount()).toBe(1);
    });
    const client = new MonaryoClient(native, 'ios');
    await client.configure({ apiKey: API_KEY, onPurchaseIntent: () => 'purchaseNow' });
    expect(native.configure.mock.calls[0]?.[0].handlesPurchaseIntents).toBe(true);
  });

  it.each(['android', 'web'] as const)('%s: dinleyici kullanılmaz; bayrak kapalı kalır ve olay dinlenmez', async (platform) => {
    const { native } = await configured(platform, { onPurchaseIntent: () => 'defer' });
    expect(native.configure.mock.calls[0]?.[0].handlesPurchaseIntents).toBe(false);
    expect(native.purchaseIntentListenerCount()).toBe(0);
  });

  it("niyeti dinleyiciye verir ve kararı yerel SDK'ya iletir", async () => {
    const seen: PurchaseIntent[] = [];
    const { native } = await configured('ios', {
      onPurchaseIntent: (intent: PurchaseIntent) => {
        seen.push(intent);
        return 'defer';
      },
    });
    native.emitPurchaseIntent({ ...event, winBackOfferIdentifier: 'winback_1' });
    await flushPromises();
    expect(seen).toEqual([{ productIdentifier: 'com.acme.premium.annual', winBackOfferIdentifier: 'winback_1' }]);
    expect(native.resolvePurchaseIntent).toHaveBeenCalledWith({ requestId: 'req_1', decision: 'defer' });
  });

  it('promise döndüren dinleyicinin kararını bekler', async () => {
    let decide: (decision: 'purchaseNow' | 'defer') => void = () => undefined;
    const { native } = await configured('ios', {
      onPurchaseIntent: () => new Promise<'purchaseNow' | 'defer'>((resolve) => (decide = resolve)),
    });
    native.emitPurchaseIntent(event);
    await flushPromises();
    expect(native.resolvePurchaseIntent).not.toHaveBeenCalled();
    decide('purchaseNow');
    await flushPromises();
    expect(native.resolvePurchaseIntent).toHaveBeenCalledWith({ requestId: 'req_1', decision: 'purchaseNow' });
  });

  it('dinleyici hata fırlatır ya da geçersiz değer döndürürse purchaseNow sayar', async () => {
    const consoleError = jest.spyOn(console, 'error').mockImplementation(() => undefined);
    try {
      const onPurchaseIntent = jest
        .fn()
        .mockImplementationOnce(() => {
          throw new Error('dinleyici hatası');
        })
        .mockImplementationOnce(() => Promise.reject(new Error('dinleyici reddi')))
        .mockImplementationOnce(() => 'later');
      const { native } = await configured('ios', { onPurchaseIntent });
      for (let index = 0; index < 3; index += 1) {
        native.emitPurchaseIntent({ ...event, requestId: `req_${index}` });
        await flushPromises();
        expect(native.resolvePurchaseIntent).toHaveBeenLastCalledWith({ requestId: `req_${index}`, decision: 'purchaseNow' });
      }
      expect(consoleError).toHaveBeenCalledTimes(3);
    } finally {
      consoleError.mockRestore();
    }
  });

  it('bozuk olay yanıtlanmaz ve akışı bozmaz', async () => {
    const consoleError = jest.spyOn(console, 'error').mockImplementation(() => undefined);
    try {
      const onPurchaseIntent = jest.fn(() => 'defer' as const);
      const { native } = await configured('ios', { onPurchaseIntent });
      native.emitPurchaseIntent({ requestId: 'req_1' });
      native.emitPurchaseIntent('{bozuk');
      await flushPromises();
      expect(onPurchaseIntent).not.toHaveBeenCalled();
      expect(native.resolvePurchaseIntent).not.toHaveBeenCalled();
      expect(consoleError).toHaveBeenCalledTimes(2);
    } finally {
      consoleError.mockRestore();
    }
  });

  it('dinleyicisiz yeniden yapılandırmadan sonra gelen niyete yerel varsayılanla yanıt verir', async () => {
    const onPurchaseIntent = jest.fn(() => 'defer' as const);
    const { client, native } = await configured('ios', { onPurchaseIntent });
    await client.configure({ apiKey: API_KEY });
    expect(native.configure.mock.calls[1]?.[0].handlesPurchaseIntents).toBe(false);
    expect(native.purchaseIntentListenerCount()).toBe(1);
    native.emitPurchaseIntent(event);
    await flushPromises();
    expect(onPurchaseIntent).not.toHaveBeenCalled();
    expect(native.resolvePurchaseIntent).toHaveBeenCalledWith({ requestId: 'req_1', decision: 'purchaseNow' });
  });

  it('fonksiyon olmayan dinleyiciyi reddeder', async () => {
    const native = createFakePlugin();
    const client = new MonaryoClient(native, 'ios');
    await expectCode(client.configure({ apiKey: API_KEY, onPurchaseIntent: 'defer' as never }), 'configuration_error');
    expect(native.configure).not.toHaveBeenCalled();
  });

  it('purchaseIntent ertelenen satın almayı başlatır ve sonucu dinleyicilere yayar', async () => {
    const { client, native } = await configured('ios', { onPurchaseIntent: () => 'defer' });
    const listener = jest.fn();
    client.addCustomerInfoUpdateListener(listener);
    const result = await client.purchaseIntent('com.acme.premium.annual');
    expect(native.purchaseIntent).toHaveBeenCalledWith({ productIdentifier: 'com.acme.premium.annual' });
    expect(result).toMatchObject({ productIdentifier: 'com.acme.premium.annual', transactionIdentifier: '2000000125' });
    expect(listener).toHaveBeenCalledTimes(1);
  });

  it('purchaseIntent: ertelenmiş niyet yoksa product_not_available, geçersiz kimlikte validation_failed', async () => {
    const { client, native } = await configured('ios');
    native.purchaseIntent.mockRejectedValueOnce(nativeError('product_not_available', 'Ertelenmiş satın alma yok.', { code: 'product_not_available' }));
    await expectCode(client.purchaseIntent('com.acme.unknown'), 'product_not_available');
    // Başarısız deneme satın alma kilidini bırakır.
    await expect(client.purchaseIntent('com.acme.premium.annual')).resolves.toBeDefined();
    await expectCode(client.purchaseIntent(''), 'validation_failed', { productIdentifier: 'invalid_value' });
    await expectCode(client.purchaseIntent(42 as never), 'validation_failed');
    expect(native.purchaseIntent).toHaveBeenCalledTimes(2);
  });

  it('purchaseIntent başka satın alma sürerken purchase_in_progress verir', async () => {
    const { client, native } = await configured('ios');
    const pkg = await firstPackage(client);
    let finish: () => void = () => undefined;
    const purchased = native.purchasePackage.getMockImplementation();
    native.purchasePackage.mockImplementationOnce(async (options) => {
      await new Promise<void>((resolve) => (finish = resolve));
      return purchased!(options);
    });
    const running = client.purchasePackage(pkg);
    await flushPromises();
    await expectCode(client.purchaseIntent('com.acme.premium.annual'), 'purchase_in_progress');
    expect(native.purchaseIntent).not.toHaveBeenCalled();
    finish();
    await running;
  });

  it.each(['android', 'web'] as const)('purchaseIntent %s platformunda unsupported_platform verir', async (platform) => {
    const { client, native } = await configured(platform);
    await expectCode(client.purchaseIntent('com.acme.premium.annual'), 'unsupported_platform');
    expect(native.purchaseIntent).not.toHaveBeenCalled();
  });

  it('web eklentisi purchaseIntent çağrısını reddeder, karar yanıtını yok sayar', async () => {
    const web = new MonaryoWeb({ storage: new MemoryStorage() });
    await expectCode(web.purchaseIntent(), 'unsupported_platform');
    await expect(web.resolvePurchaseIntent()).resolves.toBeUndefined();
  });
});

describe('appAccountToken ve obfuscatedAccountId (sözleşme 7.6)', () => {
  const hex = (bytes: Uint8Array) => Array.from(bytes, (byte) => byte.toString(16).padStart(2, '0')).join('');

  it.each([
    ['', 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855'],
    ['abc', 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad'],
    // 56 bayt: doldurma ikinci bloğa taşar.
    ['abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq', '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1'],
    ['a'.repeat(64), 'ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb'],
    // UTF-8: iki baytlı Türkçe harfler ve dört baytlı (vekil çiftli) karakter.
    ['kullanıcı_şğ', 'b7e72b0ccfe6e8e2f598cb1ccec6e7fed27c13d0493d7c1bc2513e84cf8e43f8'],
    ['😀', 'f0443a342c5ef54783a111b51ba56c938e474c32324d90c3a60c9c8e3a37e2d9'],
  ])('SHA-256 bilinen vektörü: %j', (input, expected) => {
    expect(hex(sha256(input))).toBe(expected);
  });

  it('sözleşmedeki test vektörlerini üretir', () => {
    expect(appAccountToken('user_42')).toBe('573baabb-5ca4-5a23-b3a1-18d027eadd8d');
    expect(obfuscatedAccountId('user_42')).toBe('573baabb5ca42a23f3a118d027eadd8dc9bed70e40708a1b1ed9410b00feed0e');
  });

  it('appAccountToken sürüm 5 ve RFC 4122 varyant bitlerini taşır; küçük harflidir', () => {
    for (const id of ['user_42', '$anon:9d7a0c4e-0000-4000-8000-000000000000', 'a', 'kullanıcı']) {
      const token = appAccountToken(id);
      expect(token).toMatch(/^[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/);
      // Sürüm ve varyant bitleri dışındaki onaltılık basamaklar özetin ilk 16 baytıyla aynıdır.
      const digest = obfuscatedAccountId(id);
      const plain = token.replace(/-/g, '');
      expect(plain.slice(0, 12)).toBe(digest.slice(0, 12));
      expect(plain.slice(13, 16)).toBe(digest.slice(13, 16));
      expect(plain.slice(17)).toBe(digest.slice(17, 32));
    }
  });

  it('boş ya da metin olmayan kimliği reddeder', () => {
    for (const call of [() => appAccountToken(''), () => appAccountToken(null as never), () => obfuscatedAccountId(''), () => obfuscatedAccountId(42 as never)]) {
      let error: unknown = null;
      try {
        call();
      } catch (reason) {
        error = reason;
      }
      expect(error).toBeInstanceOf(MonaryoError);
      expect((error as MonaryoError).code).toBe('invalid_app_user_id');
    }
  });
});

describe('setPaywallVariables', () => {
  it('değerleri metne çevirip eklentiye iletir; metin ya da sonlu sayı olmayanı atlar', async () => {
    const { client, native } = await configured();
    await client.setPaywallVariables({ firstName: 'Ada', streak: 12, ratio: Number.NaN, plan: null as never });
    expect(native.setPaywallVariables.mock.calls.map(([options]) => JSON.parse(options.variablesJson) as unknown)).toEqual([
      { firstName: 'Ada', streak: '12' },
    ]);
  });

  it('nesne olmayan girdiyi ve yapılandırmadan önceki çağrıyı reddeder', async () => {
    const { client, native } = await configured();
    for (const value of [null, 'Ada', ['Ada']]) {
      await expectCode(client.setPaywallVariables(value as never), 'validation_failed', { variables: 'object' });
    }
    expect(native.setPaywallVariables).not.toHaveBeenCalled();
    await expectCode(new MonaryoClient(createFakePlugin(), 'ios').setPaywallVariables({ plan: 'pro' }), 'not_configured');
  });

  it("web: değerleri @monaryo/sdk'ya verir; 1.4.0 öncesi sürümde unsupported_platform verir", () => {
    const received: unknown[] = [];
    applyWebPaywallVariables({ setPaywallVariables: (variables: unknown) => received.push(variables) }, { plan: 'pro' });
    expect(received).toEqual([{ plan: 'pro' }]);
    let error: unknown = null;
    try {
      applyWebPaywallVariables({}, { plan: 'pro' });
    } catch (reason) {
      error = reason;
    }
    expect((error as MonaryoError).code).toBe('unsupported_platform');
  });
});
