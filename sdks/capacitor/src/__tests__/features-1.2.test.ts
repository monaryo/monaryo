import { MonaryoError } from '../errors';
import { MonaryoClient } from '../MonaryoClient';
import { parseCustomerInfo } from '../parse';
import type { Package } from '../types';
import { createFakePlugin, nativeError } from './fakePlugin';

const API_KEY = 'mpk_ornek_test_anahtari'; // örnek anahtar; gerçek değil

async function configured(platform: 'ios' | 'android', observerMode = false) {
  const native = createFakePlugin();
  const client = new MonaryoClient(native, platform);
  await client.configure({ apiKey: API_KEY, observerMode });
  return { client, native };
}

async function firstPackage(client: MonaryoClient): Promise<Package> {
  const pkg = (await client.getOfferings()).current?.availablePackages[0];
  if (!pkg) throw new Error('örnek teklifte paket yok');
  return pkg;
}

async function expectCode(promise: Promise<unknown>, code: string, fields?: Record<string, string>) {
  const error = await promise.then(
    () => null,
    (reason: unknown) => reason,
  );
  expect(error).toBeInstanceOf(MonaryoError);
  expect((error as MonaryoError).code).toBe(code);
  if (fields) expect((error as MonaryoError).fields).toEqual(fields);
}

describe('changeSubscription', () => {
  it('varsayılan olarak automatic kipini iletir ve sonucu dinleyicilere yayar', async () => {
    const { client, native } = await configured('android');
    const pkg = await firstPackage(client);
    const listener = jest.fn();
    client.addCustomerInfoUpdateListener(listener);
    const result = await client.changeSubscription(pkg);
    expect(native.changeSubscription).toHaveBeenCalledWith({
      offeringIdentifier: pkg.offeringIdentifier,
      packageIdentifier: pkg.identifier,
      replacementMode: 'automatic',
      oldProductId: null,
    });
    expect(result.transactionIdentifier).toBe('2000000124');
    expect(listener).toHaveBeenCalledTimes(1);
  });

  it('seçilen kipi ve eski ürünü iletir; geçersiz değeri köprüye göndermez', async () => {
    const { client, native } = await configured('android');
    const pkg = await firstPackage(client);
    await client.changeSubscription(pkg, { replacementMode: 'deferred', oldProductId: 'premium_monthly' });
    expect(native.changeSubscription).toHaveBeenLastCalledWith(expect.objectContaining({ replacementMode: 'deferred', oldProductId: 'premium_monthly' }));
    await expectCode(client.changeSubscription(pkg, { replacementMode: 'now' as never }), 'validation_failed', { replacementMode: 'invalid_value' });
    await expectCode(client.changeSubscription({} as Package), 'product_not_available');
    expect(native.changeSubscription).toHaveBeenCalledTimes(1);
  });

  it('değiştirilecek abonelik yoksa no_active_subscription verir ve kilidi bırakır', async () => {
    const { client, native } = await configured('android');
    const pkg = await firstPackage(client);
    native.changeSubscription.mockRejectedValueOnce(nativeError('no_active_subscription', 'Etkin abonelik yok.'));
    await expectCode(client.changeSubscription(pkg), 'no_active_subscription');
    await expect(client.purchasePackage(pkg)).resolves.toBeDefined();
  });
});

describe('gözlemci kipi', () => {
  it('kipi yerel katmana iletir ve Test Store ile birlikte reddeder', async () => {
    const { native } = await configured('ios', true);
    expect(native.configure).toHaveBeenCalledWith(expect.objectContaining({ observerMode: true, useTestStore: false }));
    const client = new MonaryoClient(createFakePlugin(), 'ios');
    await expectCode(client.configure({ apiKey: API_KEY, observerMode: true, useTestStore: true }), 'configuration_error');
    await expectCode(client.configure({ apiKey: API_KEY, observerMode: 'yes' as never }), 'configuration_error');
  });

  it('satın almayı platformun istediği kimlikle bildirir', async () => {
    const ios = await configured('ios', true);
    const listener = jest.fn();
    ios.client.addCustomerInfoUpdateListener(listener);
    await ios.client.recordPurchase({ productId: 'com.acme.premium', transactionId: '2000000123' });
    expect(ios.native.recordPurchase).toHaveBeenCalledWith({
      productId: 'com.acme.premium',
      transactionId: '2000000123',
      purchaseToken: null,
      isSubscription: null,
      presentedOfferingId: null,
    });
    expect(listener).toHaveBeenCalledTimes(1);
    await expectCode(ios.client.recordPurchase({ productId: 'p', purchaseToken: 't' }), 'validation_failed', { transactionId: 'required' });

    const android = await configured('android', true);
    await expectCode(android.client.recordPurchase({ productId: 'p', transactionId: '1' }), 'validation_failed', { purchaseToken: 'required' });
    await android.client.recordPurchase({ productId: 'p', purchaseToken: 't', isSubscription: true, presentedOfferingId: 'default' });
    expect(android.native.recordPurchase).toHaveBeenCalledTimes(1);
  });

  it('yerel kip hatalarını aynı kodla taşır', async () => {
    const { client, native } = await configured('ios', true);
    const pkg = await firstPackage(client);
    native.purchasePackage.mockRejectedValueOnce(nativeError('observer_mode_enabled', 'Gözlemci kipi açık.'));
    await expectCode(client.purchasePackage(pkg), 'observer_mode_enabled');
    native.recordPurchase.mockRejectedValueOnce(nativeError('observer_mode_required', 'Gözlemci kipi kapalı.'));
    await expectCode(client.recordPurchase({ productId: 'p', transactionId: '1' }), 'observer_mode_required');
    await expect(client.syncPurchases()).resolves.toMatchObject({ appUserId: 'user_42' });
  });
});

describe('yerleşim (placement)', () => {
  it('yerleşimi tekliflere ve paywalla iletir; eski çağrılar null gönderir', async () => {
    const { client, native } = await configured('ios');
    await client.getOfferings();
    expect(native.getOfferings).toHaveBeenLastCalledWith({ placement: null });
    await client.getOfferings({ placement: 'onboarding' });
    expect(native.getOfferings).toHaveBeenLastCalledWith({ placement: 'onboarding' });
    await client.presentPaywall({ placement: 'onboarding' });
    expect(native.presentPaywall).toHaveBeenCalledWith({ offeringId: null, placement: 'onboarding' });
  });

  it('boş yerleşimi reddeder', async () => {
    const { client, native } = await configured('ios');
    await expectCode(client.getOfferings({ placement: ' ' }), 'validation_failed', { placement: 'invalid_value' });
    await expectCode(client.presentPaywall({ placement: '' }), 'validation_failed');
    expect(native.getOfferings).not.toHaveBeenCalled();
  });
});

describe('Amazon Appstore', () => {
  const purchase = { receiptId: 'r1', amazonUserId: 'amzn-user', priceMicros: 4990000, currency: 'USD', presentedOfferingId: 'default' };

  it('mağazayı yerel katmana iletir, tanınmayan mağazayı reddeder', async () => {
    const native = createFakePlugin();
    const client = new MonaryoClient(native, 'android');
    await client.configure({ apiKey: API_KEY, android: { store: 'amazon' } });
    expect(native.configure).toHaveBeenCalledWith(expect.objectContaining({ androidStore: 'amazon' }));
    await expectCode(client.configure({ apiKey: API_KEY, android: { store: 'galaxy' as never } }), 'configuration_error');
  });

  it('gözlemci kipinde makbuzu bildirir ve eksik alanı köprüye göndermez', async () => {
    const { client, native } = await configured('android', true);
    const info = await client.recordAmazonPurchase(purchase);
    expect(info.appUserId).toBeDefined();
    expect(native.recordAmazonPurchase).toHaveBeenCalledWith(purchase);
    await client.recordAmazonPurchase({ receiptId: 'r2', amazonUserId: 'u' });
    await expectCode(client.recordAmazonPurchase({ receiptId: '', amazonUserId: 'u' }), 'validation_failed', { receiptId: 'required' });
    await expectCode(client.recordAmazonPurchase({ receiptId: 'r', amazonUserId: 'u', priceMicros: 1 }), 'validation_failed', { currency: 'required' });
    await expectCode(client.recordAmazonPurchase({ receiptId: 'r', amazonUserId: 'u', currency: 'USD' }), 'validation_failed', { priceMicros: 'required' });
    expect(native.recordAmazonPurchase).toHaveBeenCalledTimes(2);
  });

  it("iOS'ta unsupported_platform verir", async () => {
    const { client } = await configured('ios', true);
    await expectCode(client.recordAmazonPurchase(purchase), 'unsupported_platform');
  });

  it('amazon mağazasını CustomerInfo içinde tanır', () => {
    const info = parseCustomerInfo(JSON.stringify({
      appUserId: 'u', entitlements: {}, nonSubscriptions: [],
      subscriptions: [{ productId: 'gold_monthly', store: 'amazon', status: 'active', periodType: 'normal', willRenew: true, isSandbox: true }],
    }));
    expect(info.subscriptions[0]?.store).toBe('amazon');
  });
});
