import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { MemoryStorage, Monaryo, isMonaryoError, type CustomerInfo, type MonaryoError } from '@monaryo/sdk';
import { MonaryoServer } from '@monaryo/sdk/server';
import { json, mockFetch, offline, subscriberFor } from './helpers.ts';

const BASE = 'http://localhost:8080';
const CODE = 'ABCD-EFGH-JKMN-PQRS';
type Fetch = ReturnType<typeof mockFetch>['fetch'];

function client(fetch: Fetch) {
  return Monaryo.configure({
    apiKey: 'mpk_test', baseUrl: BASE, fetch, storage: new MemoryStorage(), retryBaseDelayMs: 1, appUserId: 'user_42',
    entitlementVerification: 'disabled',
  });
}

const server = (fetch: Fetch) => new MonaryoServer({ secretKey: 'msk_test', baseUrl: BASE, fetch, retryBaseDelayMs: 1 });

async function failure(promise: Promise<unknown>): Promise<MonaryoError> {
  try {
    await promise;
  } catch (error) {
    assert.ok(isMonaryoError(error), String(error));
    return error;
  }
  assert.fail('hata bekleniyordu');
}

describe('web satın almasını bağlama (sözleşme 3.16)', () => {
  it('kodu geçerli kullanıcıyla gönderir; yanıt önbelleğe ve dinleyicilere gider', async () => {
    const { fetch, calls } = mockFetch(json(200, subscriberFor('user_42')));
    const monaryo = client(fetch);
    const seen: CustomerInfo[] = [];
    monaryo.subscribe((info) => seen.push(info));
    const info = await monaryo.redeemWebPurchase(' abcd-efgh-jkmn-pqrs ');
    assert.equal(info.appUserId, 'user_42');
    assert.deepEqual(seen.at(-1), info);
    assert.deepEqual(await monaryo.getCustomerInfo(), info);
    assert.equal(calls.length, 1);
    assert.equal(calls[0]!.method, 'POST');
    assert.equal(calls[0]!.url, `${BASE}/sdk/v1/web-redemptions`);
    assert.deepEqual(calls[0]!.body, { appUserId: 'user_42', code: 'abcd-efgh-jkmn-pqrs' });
  });

  it('uygulamayı açan adresten kodu alır', async () => {
    const { fetch, calls } = mockFetch(() => json(200, subscriberFor('user_42')));
    const monaryo = client(fetch);
    await monaryo.redeemWebPurchase(`acme://kullan?monaryo_code=${CODE}`);
    await monaryo.redeemWebPurchase(`https://acme.example/app?x=1&monaryo_code=${CODE}&y=2#son`);
    assert.deepEqual(calls.map((call) => (call.body as { code: string }).code), [CODE, CODE]);
  });

  it('kod yoksa istek göndermez', async () => {
    const { fetch, calls } = mockFetch(json(200, {}));
    const monaryo = client(fetch);
    for (const value of ['', '  ', 'acme://kullan', 'acme://kullan?monaryo_code=&x=1', undefined as unknown as string]) {
      const error = await failure(monaryo.redeemWebPurchase(value));
      assert.equal(error.code, 'validation_failed');
      assert.deepEqual(error.fields, { code: 'required' });
    }
    assert.equal(calls.length, 0);
  });

  it('ağ kesilirse aynı kodu yeniden gönderir; kullanılmış kodu bildirir', async () => {
    const { fetch, calls } = mockFetch(offline, json(409, { status: 409, code: 'redemption_code_used' }));
    const error = await failure(client(fetch).redeemWebPurchase(CODE));
    assert.equal(error.code, 'redemption_code_used');
    assert.equal(error.status, 409);
    assert.equal(calls.length, 2);
    assert.deepEqual(calls[0]!.body, calls[1]!.body);
  });
});

describe('web satın alması (sunucu SDK)', () => {
  it('kodla ya da ödeme oturumuyla bağlar', async () => {
    const { fetch, calls } = mockFetch(() => json(200, subscriberFor('user_42')));
    const monaryo = server(fetch);
    assert.equal((await monaryo.redeemWebPurchase('user_42', { code: CODE })).appUserId, 'user_42');
    await monaryo.redeemWebPurchase('user_42', { checkoutId: 'chk_1' });
    assert.deepEqual(calls.map((call) => call.url), Array(2).fill(`${BASE}/server/v1/web-redemptions`));
    assert.deepEqual(calls.map((call) => call.body), [{ appUserId: 'user_42', code: CODE }, { appUserId: 'user_42', checkoutId: 'chk_1' }]);
    assert.equal((await failure(monaryo.redeemWebPurchase('user_42', { code: '' }))).code, 'validation_failed');
  });

  it('kullanıcıya özel bağlantı adresi üretir', async () => {
    const url = { url: 'https://api.monaryo.com/pay/l/lnk_1?t=x', expiresAt: '2026-12-15T09:30:00Z' };
    const { fetch, calls } = mockFetch(() => json(201, url));
    const monaryo = server(fetch);
    assert.deepEqual(await monaryo.createWebLinkUrl('lnk_1', { appUserId: 'user_42' }), url);
    await monaryo.createWebLinkUrl('lnk_1', { appUserId: 'user_42', expiresInSeconds: 600 });
    assert.equal(calls[0]!.url, `${BASE}/server/v1/web-links/lnk_1/urls`);
    assert.deepEqual(calls[0]!.body, { appUserId: 'user_42' });
    assert.deepEqual(calls[1]!.body, { appUserId: 'user_42', expiresInSeconds: 600 });
    assert.equal((await failure(monaryo.createWebLinkUrl('lnk_1', { appUserId: '' }))).code, 'invalid_app_user_id');
  });
});
