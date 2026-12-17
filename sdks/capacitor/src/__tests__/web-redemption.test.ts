import { MemoryStorage } from '@monaryo/sdk';

import { MonaryoClient } from '../MonaryoClient';
import { MonaryoWeb } from '../web';
import { createFakePlugin, customerInfoJson, nativeError } from './fakePlugin';
import customerInfoFixture from './fixtures/customerInfo.json';

const API_KEY = 'mpk_ornek_test_anahtari'; // örnek anahtar; gerçek değil

async function configured() {
  const native = createFakePlugin();
  const client = new MonaryoClient(native, 'ios');
  await client.configure({ apiKey: API_KEY });
  return { client, native };
}

describe('web satın almasını bağlama (sözleşme 3.16)', () => {
  it('kodu ya da adresi olduğu gibi yerel katmana iletir ve sonucu dinleyicilere yayar', async () => {
    const { client, native } = await configured();
    const url = 'acme://kullan?monaryo_code=ABCD-EFGH-JKMN-PQRS';
    native.redeemWebPurchase.mockResolvedValueOnce({ value: customerInfoJson({ appUserId: 'user_web' }) });
    const seen: string[] = [];
    await client.addCustomerInfoUpdateListener((info) => seen.push(info.appUserId));
    const info = await client.redeemWebPurchase(url);
    expect(native.redeemWebPurchase).toHaveBeenCalledWith({ codeOrUrl: url });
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

  it('web uygulamasında isteği @monaryo/sdk gönderir', async () => {
    const calls: Array<{ url: string; body: unknown }> = [];
    const fetch = async (url: string, init: RequestInit): Promise<Response> => {
      calls.push({ url, body: typeof init.body === 'string' ? (JSON.parse(init.body) as unknown) : undefined });
      return new Response(JSON.stringify({ subscriber: { ...customerInfoFixture, appUserId: 'user_42' } }), {
        status: 200,
        headers: { 'content-type': 'application/json' },
      });
    };
    const client = new MonaryoClient(new MonaryoWeb({ fetch, storage: new MemoryStorage() }), 'web');
    await client.configure({ apiKey: API_KEY, appUserId: 'user_42', baseUrl: 'http://localhost:8080', entitlementVerification: 'disabled' });
    const info = await client.redeemWebPurchase('https://acme.example/app?monaryo_code=ABCD-EFGH-JKMN-PQRS');
    expect(info.appUserId).toBe('user_42');
    expect(calls.at(-1)).toEqual({
      url: 'http://localhost:8080/sdk/v1/web-redemptions',
      body: { appUserId: 'user_42', code: 'ABCD-EFGH-JKMN-PQRS' },
    });
  });
});
