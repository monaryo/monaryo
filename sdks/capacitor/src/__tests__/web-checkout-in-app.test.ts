import { MonaryoClient } from '../MonaryoClient';
import type { Package } from '../types';
import { createFakePlugin, customerInfoJson, nativeError } from './fakePlugin';

const API_KEY = 'mpk_ornek_test_anahtari'; // örnek anahtar; gerçek değil
const pkg = { identifier: '$annual', offeringIdentifier: 'default' } as Package;
const ids = { offeringIdentifier: 'default', packageIdentifier: '$annual' };

async function configured() {
  const native = createFakePlugin();
  const client = new MonaryoClient(native, 'ios');
  await client.configure({ apiKey: API_KEY });
  return { client, native };
}

describe('uygulamadan web ödemesi (sözleşme 3.11.7)', () => {
  it('paket kimliğini yerel katmana iletir; sonucu dinleyicilere yayar', async () => {
    const { client, native } = await configured();
    native.purchaseOnWeb.mockResolvedValueOnce({ value: customerInfoJson({ appUserId: 'user_web' }) });
    const seen: string[] = [];
    await client.addCustomerInfoUpdateListener((info) => seen.push(info.appUserId));
    const info = await client.purchaseOnWeb(pkg);
    expect(native.purchaseOnWeb).toHaveBeenCalledWith({ ...ids, couponCode: null });
    expect(info.appUserId).toBe('user_web');
    expect(seen.at(-1)).toBe('user_web');
  });

  it('kupon kodunu yerel katmana iletir; kupon hatasının kodunu taşır', async () => {
    const { client, native } = await configured();
    await client.purchaseOnWeb(pkg, ' YAZ25 ');
    expect(native.purchaseOnWeb).toHaveBeenLastCalledWith({ ...ids, couponCode: ' YAZ25 ' });
    native.purchaseOnWeb.mockRejectedValueOnce(nativeError('coupon_expired', 'Kuponun süresi dolmuş.'));
    await expect(client.purchaseOnWeb(pkg, 'ESKI')).rejects.toMatchObject({ code: 'coupon_expired' });
  });

  it('uygunluğu yerel katmandan okur', async () => {
    const { client, native } = await configured();
    native.isWebPurchaseAvailable.mockResolvedValueOnce({ value: true });
    await expect(client.isWebPurchaseAvailable(pkg)).resolves.toBe(true);
    expect(native.isWebPurchaseAvailable).toHaveBeenCalledWith(ids);
  });

  it('vazgeçme ve ülke kuralının kodlarını taşır', async () => {
    const { client, native } = await configured();
    native.purchaseOnWeb.mockRejectedValueOnce(nativeError('purchase_cancelled', 'Ödeme tamamlanmadı.'));
    await expect(client.purchaseOnWeb(pkg)).rejects.toMatchObject({ code: 'purchase_cancelled' });
    native.purchaseOnWeb.mockRejectedValueOnce(nativeError('web_checkout_country_not_allowed', 'Bu ülkede kapalı.'));
    await expect(client.purchaseOnWeb(pkg)).rejects.toMatchObject({ code: 'web_checkout_country_not_allowed' });
  });
});
