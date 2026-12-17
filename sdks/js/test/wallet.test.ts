import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { MemoryStorage, Monaryo, isMonaryoError, type MonaryoError } from '@monaryo/sdk';
import { MonaryoServer } from '@monaryo/sdk/server';
import { json, mockFetch, offline } from './helpers.ts';
import { signatureVectors, signedJson, signerFromSeed } from './signing.ts';

const BASE = 'http://localhost:8080';
const vectors = signatureVectors();
const signer = signerFromSeed(vectors.testSeed);
type Fetch = ReturnType<typeof mockFetch>['fetch'];

const WALLET = {
  appUserId: 'user_42',
  balances: [
    { currency: 'coins', name: 'Altın', balance: 0, updatedAt: null },
    { currency: 'gems', name: 'Gems', balance: 350, updatedAt: '2026-12-12T09:30:00Z' },
  ],
};
const TRANSACTION = {
  id: '0c6f', currency: 'gems', amount: -50, reason: 'spend', balanceAfter: 300, reference: 'sword_of_dawn', createdAt: '2026-12-12T09:31:00Z',
};
const OPERATION = { appUserId: 'user_42', transaction: TRANSACTION, balance: { currency: 'gems', balance: 300 } };

function client(fetch: Fetch, extra: Partial<Parameters<typeof Monaryo.configure>[0]> = {}) {
  return Monaryo.configure({
    apiKey: 'mpk_test', baseUrl: BASE, fetch, storage: new MemoryStorage(), retryBaseDelayMs: 1, appUserId: 'user_42',
    entitlementVerification: 'disabled', ...extra,
  });
}

async function failure(promise: Promise<unknown>): Promise<MonaryoError> {
  try {
    await promise;
  } catch (error) {
    assert.ok(isMonaryoError(error), String(error));
    return error;
  }
  assert.fail('hata bekleniyordu');
}

describe('cüzdan (istemci)', () => {
  it('bakiyeleri okur; önbelleğe almaz ve ağ yoksa eski değeri döndürmez', async () => {
    const { fetch, calls } = mockFetch(json(200, WALLET), offline);
    const monaryo = client(fetch);
    assert.deepEqual(await monaryo.getWallet(), { ...WALLET, verification: 'notRequested' });
    assert.equal(calls[0]!.method, 'GET');
    assert.equal(calls[0]!.url, `${BASE}/sdk/v1/subscribers/user_42/wallet`);
    assert.equal((await failure(monaryo.getWallet())).code, 'network_error');
  });

  it('güvenli tamsayı aralığı dışındaki bakiyeyi sessizce yuvarlamaz', async () => {
    const raw = JSON.stringify(WALLET).replace('350', '9007199254740993');
    const { fetch } = mockFetch(new Response(raw, { status: 200 }));
    assert.equal((await failure(client(fetch).getWallet())).code, 'unexpected_response');
  });

  it('harcar: yol, gövde ve üretilen Idempotency-Key', async () => {
    const { fetch, calls } = mockFetch(json(200, OPERATION));
    const monaryo = client(fetch);
    const result = await monaryo.spendCurrency({ currency: 'gems', amount: 50, reference: 'sword_of_dawn' });
    assert.equal(result.balance, 300);
    assert.deepEqual(result.transaction, { ...TRANSACTION, store: null, storeTransactionId: null });
    assert.equal(calls[0]!.url, `${BASE}/sdk/v1/subscribers/user_42/wallet/spend`);
    assert.deepEqual(calls[0]!.body, { currency: 'gems', amount: 50, reference: 'sword_of_dawn' });
    assert.match(calls[0]!.headers['idempotency-key']!, /^[0-9a-f-]{36}$/);
    await monaryo.spendCurrency({ currency: 'gems', amount: 50 });
    assert.notEqual(calls[1]!.headers['idempotency-key'], calls[0]!.headers['idempotency-key'], 'her çağrı yeni bir niyettir');
  });

  it('5xx ve ağ hatasından sonra aynı anahtarla yeniden dener', async () => {
    const { fetch, calls } = mockFetch(json(503, {}), offline, json(200, OPERATION));
    await client(fetch).spendCurrency({ currency: 'gems', amount: 50 });
    assert.equal(calls.length, 3);
    assert.equal(new Set(calls.map((c) => c.headers['idempotency-key'])).size, 1);
  });

  it('belirsiz sonuçta anahtar hatadan okunur ve aynı anahtarla yinelenir', async () => {
    const { fetch, calls } = mockFetch(offline, offline, offline, json(200, OPERATION));
    const monaryo = client(fetch);
    const error = await failure(monaryo.spendCurrency({ currency: 'gems', amount: 50 }));
    assert.equal(error.code, 'network_error');
    assert.equal(calls.length, 3);
    assert.equal(error.idempotencyKey, calls[0]!.headers['idempotency-key']);
    await monaryo.spendCurrency({ currency: 'gems', amount: 50, idempotencyKey: error.idempotencyKey! });
    assert.equal(calls[3]!.headers['idempotency-key'], error.idempotencyKey);
  });

  it('sunucu ret kodlarını yeniden denemeden taşır', async () => {
    for (const [status, code] of [
      [409, 'insufficient_balance'],
      [403, 'client_spend_disabled'],
      [404, 'currency_not_found'],
      [409, 'idempotency_key_reused'],
    ] as const) {
      const { fetch, calls } = mockFetch(json(status, { status, code, trace_id: 't1' }));
      const error = await failure(client(fetch).spendCurrency({ currency: 'gems', amount: 50, idempotencyKey: 'order-1' }));
      assert.equal(error.code, code);
      assert.equal(error.status, status);
      assert.equal(error.idempotencyKey, 'order-1');
      assert.equal(calls.length, 1);
    }
  });

  it('geçersiz girdiyi istek göndermeden reddeder', async () => {
    const { fetch, calls } = mockFetch(json(200, OPERATION));
    const monaryo = client(fetch);
    for (const amount of [0, -1, 1.5, NaN, 1_000_000_001]) {
      const error = await failure(monaryo.spendCurrency({ currency: 'gems', amount }));
      assert.equal(error.code, 'validation_failed');
      assert.deepEqual(error.fields, { amount: 'invalid' });
    }
    for (const idempotencyKey of ['', ' a', 'ş', 'a\nb', 'x'.repeat(201)]) {
      const error = await failure(monaryo.spendCurrency({ currency: 'gems', amount: 1, idempotencyKey }));
      assert.deepEqual(error.fields, { 'Idempotency-Key': 'invalid' });
    }
    assert.equal((await failure(monaryo.getWalletTransactions({ limit: 201 }))).fields?.['limit'], 'invalid');
    assert.equal(calls.length, 0);
  });

  it('işlem geçmişini sayfalar; bilinmeyen reason ham değeriyle gelir', async () => {
    const { fetch, calls } = mockFetch(
      json(200, { transactions: [{ ...TRANSACTION, reason: 'season_bonus', store: 'apple', storeTransactionId: '2000' }], nextCursor: '17' }),
      json(200, { transactions: [] }),
    );
    const monaryo = client(fetch);
    const first = await monaryo.getWalletTransactions({ currency: 'gems', limit: 1 });
    assert.equal(first.transactions[0]!.reason, 'season_bonus');
    assert.equal(first.transactions[0]!.storeTransactionId, '2000');
    assert.equal(first.nextCursor, '17');
    const second = await monaryo.getWalletTransactions({ currency: 'gems', limit: 1, cursor: first.nextCursor });
    assert.deepEqual(second, { transactions: [], nextCursor: null, verification: 'notRequested' });
    assert.equal(calls[0]!.url, `${BASE}/sdk/v1/subscribers/user_42/wallet/transactions?currency=gems&limit=1`);
    assert.equal(calls[1]!.url, `${BASE}/sdk/v1/subscribers/user_42/wallet/transactions?currency=gems&limit=1&cursor=17`);
  });

  it('imza: geçerli yanıt verified, değiştirilmiş bakiye enforced kipte reddedilir', async () => {
    const keys = { signingPublicKeys: [vectors.publicKey], entitlementVerification: 'enforced' } as const;
    const good = mockFetch((call) => signedJson(signer, call, 200, WALLET), (call) => signedJson(signer, call, 200, OPERATION),
      (call) => signedJson(signer, call, 200, { transactions: [] }));
    const monaryo = client(good.fetch, keys);
    assert.equal((await monaryo.getWallet()).verification, 'verified');
    assert.equal((await monaryo.spendCurrency({ currency: 'gems', amount: 50 })).verification, 'verified');
    assert.equal((await monaryo.getWalletTransactions({ limit: 5 })).verification, 'verified');

    const tamperedBody = JSON.stringify(WALLET).replace('350', '999999');
    const bad = mockFetch((call) => signedJson(signer, call, 200, WALLET, { tamperedBody }));
    assert.equal((await failure(client(bad.fetch, keys).getWallet())).code, 'signature_verification_failed');
    const informational = client(bad.fetch, { ...keys, entitlementVerification: 'informational' });
    assert.equal((await informational.getWallet()).verification, 'failed');
  });
});

describe('cüzdan (sunucu)', () => {
  const server = (fetch: Fetch) => new MonaryoServer({ secretKey: 'msk_test', baseUrl: BASE, fetch, retryBaseDelayMs: 1 });

  it('okuma ve sayfalama /server/v1 uçlarına gizli anahtarla gider', async () => {
    const { fetch, calls } = mockFetch(json(200, WALLET), json(200, { transactions: [TRANSACTION], nextCursor: '3' }));
    const monaryo = server(fetch);
    assert.equal((await monaryo.getWallet('user@42')).balances[1]!.balance, 350);
    assert.equal((await monaryo.getWalletTransactions('user@42', { limit: 1 })).nextCursor, '3');
    assert.equal(calls[0]!.url, `${BASE}/server/v1/subscribers/user%4042/wallet`);
    assert.equal(calls[1]!.url, `${BASE}/server/v1/subscribers/user%4042/wallet/transactions?limit=1`);
    assert.equal(calls[0]!.headers['authorization'], 'Bearer msk_test');
  });

  it('spend, grant ve revoke: gövde ve yol', async () => {
    const { fetch, calls } = mockFetch(json(200, OPERATION));
    const monaryo = server(fetch);
    await monaryo.spendCurrency('user_42', { currency: 'gems', amount: 5 });
    await monaryo.grantCurrency('user_42', { currency: 'gems', amount: 200, reference: 'season_3', note: 'Sezon sonu ödülü', idempotencyKey: 'season-3-user_42' });
    await monaryo.revokeCurrency('user_42', { currency: 'gems', amount: 10, reason: 'expire' });
    assert.deepEqual(calls.map((c) => c.url.split('/wallet/')[1]), ['spend', 'grant', 'revoke']);
    assert.deepEqual(calls[0]!.body, { currency: 'gems', amount: 5 });
    assert.deepEqual(calls[1]!.body, { currency: 'gems', amount: 200, reference: 'season_3', note: 'Sezon sonu ödülü' });
    assert.equal(calls[1]!.headers['idempotency-key'], 'season-3-user_42');
    assert.deepEqual(calls[2]!.body, { currency: 'gems', amount: 10, reason: 'expire' });
  });

  it('hata kodlarını ve anahtarı taşır; yeniden denemede anahtar aynı kalır', async () => {
    const limit = mockFetch(json(502, {}), json(409, { status: 409, code: 'balance_limit_exceeded' }));
    const error = await failure(server(limit.fetch).grantCurrency('user_42', { currency: 'gems', amount: 1 }));
    assert.equal(error.code, 'balance_limit_exceeded');
    assert.equal(limit.calls.length, 2);
    assert.ok(limit.calls.every((c) => c.headers['idempotency-key'] === error.idempotencyKey));

    const missing = mockFetch(json(404, { status: 404, code: 'subscriber_not_found' }));
    assert.equal((await failure(server(missing.fetch).getWallet('yok'))).code, 'subscriber_not_found');
  });
});
