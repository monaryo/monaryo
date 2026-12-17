import { MonaryoError } from '../errors';
import { MonaryoClient } from '../MonaryoClient';
import { parseCustomerInfo } from '../parse';
import { createFakePlugin, nativeError } from './fakePlugin';

const API_KEY = 'mpk_ornek_test_anahtari'; // örnek anahtar; gerçek değil

async function configured(platform: 'ios' | 'android' | 'web' = 'ios') {
  const native = createFakePlugin();
  const client = new MonaryoClient(native, platform);
  await client.configure({ apiKey: API_KEY });
  return { client, native };
}

const premium = { identifier: 'premium', isActive: true, productId: 'com.acme.premium.annual', store: 'apple', periodType: 'unknown' };

describe('sunucuya ulaşılamazken geçici hak (sözleşme 7.7)', () => {
  it('geçici hak bilgisini yerel katmandan okur; alan yoksa hak geçici sayılmaz', () => {
    const provisional = parseCustomerInfo(JSON.stringify({ appUserId: 'user_42', entitlements: { premium: { ...premium, isProvisional: true } } }));
    expect(provisional.activeEntitlements.premium?.isProvisional).toBe(true);
    expect(provisional.hasProvisionalEntitlements).toBe(true);
    const confirmed = parseCustomerInfo(JSON.stringify({ appUserId: 'user_42', entitlements: { premium } }));
    expect(confirmed.entitlements.premium?.isProvisional).toBe(false);
    expect(confirmed.hasProvisionalEntitlements).toBe(false);
  });

  it.each([[undefined, null], [null, null], [true, true], [false, false]])('offlinePurchaseAccess: %p değerini %p olarak iletir', async (given, sent) => {
    const native = createFakePlugin();
    await new MonaryoClient(native, 'ios').configure({ apiKey: API_KEY, offlinePurchaseAccess: given });
    expect(native.configure.mock.calls[0]?.[0].offlinePurchaseAccess).toBe(sent);
  });

  it('geçersiz offlinePurchaseAccess değerini yerel katmana iletmez', async () => {
    const native = createFakePlugin();
    const client = new MonaryoClient(native, 'ios');
    await expect(client.configure({ apiKey: API_KEY, offlinePurchaseAccess: 'yes' as never })).rejects.toMatchObject({ code: 'configuration_error' });
    expect(native.configure).not.toHaveBeenCalled();
  });
});

describe('Apple Ads kaynağı (sözleşme 3.15)', () => {
  it('yalnız çağrıyla toplanır ve durumu döner', async () => {
    const { client, native } = await configured();
    expect(native.collectAppleAdsAttribution).not.toHaveBeenCalled();
    await expect(client.collectAppleAdsAttribution()).resolves.toBe('pending');
    native.collectAppleAdsAttribution.mockResolvedValueOnce({ value: 'later' });
    await expect(client.collectAppleAdsAttribution()).resolves.toBe('unknown');
  });

  it('jeton alınamazsa apple_ads_unavailable verir', async () => {
    const { client, native } = await configured();
    native.collectAppleAdsAttribution.mockRejectedValueOnce(nativeError('apple_ads_unavailable', 'Jeton alınamadı.'));
    const error: unknown = await client.collectAppleAdsAttribution().catch((e: unknown) => e);
    expect(error).toBeInstanceOf(MonaryoError);
    expect((error as MonaryoError).code).toBe('apple_ads_unavailable');
  });

  it.each(['android', 'web'] as const)('%s platformunda yerel katmana inmeden reddeder', async (platform) => {
    const { client, native } = await configured(platform);
    await expect(client.collectAppleAdsAttribution()).rejects.toMatchObject({ code: 'unsupported_platform' });
    expect(native.collectAppleAdsAttribution).not.toHaveBeenCalled();
  });
});
