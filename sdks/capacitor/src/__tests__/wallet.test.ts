import { MemoryStorage } from '@monaryo/sdk';

import { MonaryoError } from '../errors';
import { MonaryoClient } from '../MonaryoClient';
import { MonaryoWeb } from '../web';
import { asPlugin, createFakePlugin, nativeError, walletFixture, walletOperationFixture } from './fakePlugin';

const API_KEY = 'mpk_ornek_test_anahtari'; // örnek anahtar; gerçek değil

async function setup() {
  const native = createFakePlugin();
  const client = new MonaryoClient(asPlugin(native), 'ios');
  await client.configure({ apiKey: API_KEY });
  const requests = () => native.spendCurrency.mock.calls.map(([options]) => JSON.parse(options.requestJson) as Record<string, unknown>);
  const queries = () => native.getWalletTransactions.mock.calls.map(([options]) => JSON.parse(options.queryJson) as unknown);
  return { client, native, requests, queries };
}

async function failure(promise: Promise<unknown>): Promise<MonaryoError> {
  const error = await promise.then(
    () => null,
    (reason: unknown) => reason,
  );
  expect(error).toBeInstanceOf(MonaryoError);
  return error as MonaryoError;
}

describe('cüzdan', () => {
  it('bakiyeleri ve imza sonucunu okur', async () => {
    const { client } = await setup();
    const wallet = await client.getWallet();
    expect(wallet.appUserId).toBe('user_42');
    expect(wallet.balances).toEqual([
      { currency: 'coins', name: 'Coins', balance: 0, updatedAt: null },
      { currency: 'gems', name: 'Gems', balance: 350, updatedAt: '2026-12-12T09:30:00Z' },
    ]);
    expect(wallet.verification).toBe('verified');
  });

  it.each(['9007199254740993', '1.5', '"5"', 'null'])('güvenli tamsayı olmayan bakiyeyi yuvarlamadan reddeder: %s', async (balance) => {
    const { client, native } = await setup();
    native.getWallet.mockResolvedValueOnce({ value: JSON.stringify(walletFixture).replace('350', balance) });
    expect((await failure(client.getWallet())).code).toBe('unexpected_response');
  });

  it('harcamada çağrı başına yeni anahtar üretir', async () => {
    const { client, requests } = await setup();
    const result = await client.spendCurrency({ currency: 'gems', amount: 50, reference: 'sword' });
    expect(result.balance).toBe(300);
    expect(result.transaction).toMatchObject({ amount: -50, reason: 'spend', store: null, storeTransactionId: null });
    await client.spendCurrency({ currency: 'gems', amount: 50 });
    const [first, second] = requests();
    expect(first).toEqual({ currency: 'gems', amount: 50, reference: 'sword', idempotencyKey: expect.any(String) });
    expect(first?.idempotencyKey).toMatch(/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/);
    expect(second?.reference).toBeNull();
    expect(second?.idempotencyKey).not.toBe(first?.idempotencyKey);
  });

  it('Web Crypto olmadan da geçerli UUID üretir', async () => {
    const original = Object.getOwnPropertyDescriptor(globalThis, 'crypto');
    Object.defineProperty(globalThis, 'crypto', { value: undefined, configurable: true });
    try {
      const { client, requests } = await setup();
      await client.spendCurrency({ currency: 'gems', amount: 1 });
      expect(requests()[0]?.idempotencyKey).toMatch(/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/);
    } finally {
      if (original) Object.defineProperty(globalThis, 'crypto', original);
    }
  });

  it('belirsiz sonuçta anahtarı hataya ekler ve aynı anahtarla yinelenebilir', async () => {
    const { client, native, requests } = await setup();
    native.spendCurrency.mockRejectedValueOnce(nativeError('network_error', 'ağ yok', { code: 'network_error' }));
    const error = await failure(client.spendCurrency({ currency: 'gems', amount: 50 }));
    expect(error.isRetryable).toBe(true);
    expect(error.idempotencyKey).toBe(requests()[0]?.idempotencyKey);
    native.spendCurrency.mockResolvedValueOnce({ value: '{}' });
    const malformed = await failure(client.spendCurrency({ currency: 'gems', amount: 50, idempotencyKey: error.idempotencyKey }));
    expect(malformed.code).toBe('unexpected_response');
    expect(malformed.idempotencyKey).toBe(error.idempotencyKey);
    expect(requests()[1]).toEqual(requests()[0]);
  });

  it.each([
    ['insufficient_balance', 409],
    ['idempotency_key_reused', 409],
    ['client_spend_disabled', 403],
    ['currency_not_found', 404],
    ['balance_limit_exceeded', 409],
  ])('sunucu kodunu korur: %s', async (code, status) => {
    const { client, native } = await setup();
    native.spendCurrency.mockRejectedValueOnce(nativeError(code, 'ret', { code, status, traceId: 't-1' }));
    expect(await failure(client.spendCurrency({ currency: 'gems', amount: 50, idempotencyKey: 'order-1' }))).toMatchObject({
      code,
      status,
      traceId: 't-1',
      idempotencyKey: 'order-1',
    });
  });

  it.each([
    [{ currency: ' ', amount: 1 }, 'currency'],
    [{ currency: 'gems', amount: 0 }, 'amount'],
    [{ currency: 'gems', amount: 1.5 }, 'amount'],
    [{ currency: 'gems', amount: 1_000_000_001 }, 'amount'],
    [{ currency: 'gems', amount: 1, idempotencyKey: 'ş' }, 'Idempotency-Key'],
    [{ currency: 'gems', amount: 1, idempotencyKey: '' }, 'Idempotency-Key'],
  ])('geçersiz harcamayı köprüye göndermez: %p', async (options, field) => {
    const { client, native } = await setup();
    const error = await failure(client.spendCurrency(options));
    expect(error.code).toBe('validation_failed');
    expect(error.fields).toEqual({ [field]: 'invalid' });
    expect(native.spendCurrency).not.toHaveBeenCalled();
  });

  it('geçmişi sayfalar ve bilinmeyen nedeni korur', async () => {
    const { client, native, queries } = await setup();
    native.getWalletTransactions.mockResolvedValueOnce({
      value:
      JSON.stringify({
        transactions: [{ ...walletOperationFixture.transaction, reason: 'season_bonus', store: 'apple', storeTransactionId: '2000' }],
        nextCursor: '17',
        verification: 'failed',
      }),
     });
    const first = await client.getWalletTransactions({ currency: 'gems', limit: 1 });
    expect(first.transactions[0]).toMatchObject({ reason: 'season_bonus', store: 'apple', storeTransactionId: '2000' });
    expect(first.verification).toBe('failed');
    const second = await client.getWalletTransactions({ currency: 'gems', limit: 1, cursor: first.nextCursor });
    expect(second.nextCursor).toBeNull();
    await client.getWalletTransactions();
    expect(queries()).toEqual([
      { currency: 'gems', limit: 1, cursor: null },
      { currency: 'gems', limit: 1, cursor: '17' },
      { currency: null, limit: null, cursor: null },
    ]);
    expect((await failure(client.getWalletTransactions({ limit: 201 }))).fields).toEqual({ limit: 'invalid' });
  });
});

describe('cüzdan (web, @monaryo/sdk)', () => {
  const PATH = 'http://localhost:8080/sdk/v1/subscribers/user_42/wallet';
  type Call = { url: string; key: string | null; body: unknown };

  async function web(...answers: Array<[number, unknown]>) {
    const calls: Call[] = [];
    const fetch = async (url: string, init: RequestInit): Promise<Response> => {
      calls.push({
        url,
        key: new Headers(init.headers).get('idempotency-key'),
        body: typeof init.body === 'string' ? (JSON.parse(init.body) as unknown) : undefined,
      });
      const [status, body] = answers[calls.length - 1] ?? [500, {}];
      return new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });
    };
    const client = new MonaryoClient(new MonaryoWeb({ fetch, storage: new MemoryStorage() }), 'web');
    await client.configure({ apiKey: API_KEY, appUserId: 'user_42', baseUrl: 'http://localhost:8080', entitlementVerification: 'disabled' });
    return { client, calls };
  }

  it('okur, sayfalar ve harcar', async () => {
    const { client, calls } = await web(
      [200, walletFixture],
      [200, { transactions: [{ ...walletOperationFixture.transaction, reason: 'season_bonus' }], nextCursor: '17' }],
      [200, walletOperationFixture],
    );
    const wallet = await client.getWallet();
    expect(wallet.balances[1]?.balance).toBe(350);
    // Sonuç gövdeden değil, istemcinin kendi imza doğrulamasından gelir.
    expect(wallet.verification).toBe('notRequested');
    const page = await client.getWalletTransactions({ currency: 'gems', limit: 10 });
    expect(page.transactions[0]?.reason).toBe('season_bonus');
    expect(page.nextCursor).toBe('17');
    expect((await client.spendCurrency({ currency: 'gems', amount: 50, reference: 'sword' })).balance).toBe(300);
    expect(calls.map((call) => call.url)).toEqual([PATH, `${PATH}/transactions?currency=gems&limit=10`, `${PATH}/spend`]);
    expect(calls[2]?.body).toEqual({ currency: 'gems', amount: 50, reference: 'sword' });
  });

  it('yeniden denemede aynı anahtarı gönderir ve sunucu reddini taşır', async () => {
    const { client, calls } = await web([503, {}], [409, { status: 409, code: 'insufficient_balance', detail: 'yetersiz' }]);
    const error = await failure(client.spendCurrency({ currency: 'gems', amount: 50 }));
    expect(error.code).toBe('insufficient_balance');
    expect(error.status).toBe(409);
    expect(calls).toHaveLength(2);
    expect(calls.map((call) => call.key)).toEqual([error.idempotencyKey, error.idempotencyKey]);
  });
});
