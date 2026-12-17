import { MonaryoClient } from '../MonaryoClient';
import { createFakeNative, customerInfoJson, nativeError } from './fakeNative';

const API_KEY = 'mpk_ornek_test_anahtari'; // örnek anahtar; gerçek değil

async function configured() {
  const native = createFakeNative();
  const client = new MonaryoClient(() => native, 'ios');
  await client.configure({ apiKey: API_KEY });
  return { client, native };
}

describe('web satın almasını bağlama (sözleşme 3.16)', () => {
  it('kodu ya da adresi olduğu gibi yerel katmana iletir ve sonucu dinleyicilere yayar', async () => {
    const { client, native } = await configured();
    const url = 'acme://kullan?monaryo_code=ABCD-EFGH-JKMN-PQRS';
    native.redeemWebPurchase.mockResolvedValueOnce(customerInfoJson({ appUserId: 'user_web' }));
    const seen: string[] = [];
    await client.addCustomerInfoUpdateListener((info) => seen.push(info.appUserId));
    const info = await client.redeemWebPurchase(url);
    expect(native.redeemWebPurchase).toHaveBeenCalledWith(url);
    expect(info.appUserId).toBe('user_web');
    expect(seen.at(-1)).toBe('user_web');
  });

  it.each(['', '  ', undefined as unknown as string])('boş kodu (%p) yerel katmana inmeden reddeder', async (value) => {
    const { client, native } = await configured();
    await expect(client.redeemWebPurchase(value)).rejects.toMatchObject({ code: 'validation_failed', fields: { code: 'required' } });
    expect(native.redeemWebPurchase).not.toHaveBeenCalled();
  });

  it('sunucu kodunu taşır', async () => {
    const { client, native } = await configured();
    native.redeemWebPurchase.mockRejectedValueOnce(nativeError('redemption_code_used', 'Satın alma başka bir kullanıcıya bağlı.'));
    await expect(client.redeemWebPurchase('ABCD-EFGH-JKMN-PQRS')).rejects.toMatchObject({ code: 'redemption_code_used' });
  });
});
