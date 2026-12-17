import { afterEach, describe, it, mock } from 'node:test';
import assert from 'node:assert/strict';
import { MemoryStorage, Monaryo, isMonaryoError } from '@monaryo/sdk';
import { fixture, json, mockFetch, subscriberFor, type RecordedCall } from './helpers.ts';
import { randomSigner, signatureVectors, signedJson, signerFromSeed, type TestSigner } from './signing.ts';

const API_KEY = 'mpk_test_123';
const BASE = 'http://localhost:8080';
const vectors = signatureVectors();
const signer = signerFromSeed(vectors.testSeed);
const NONCE_PATTERN = /^[A-Za-z0-9+/=]{24,}$/;

type Fetch = ReturnType<typeof mockFetch>['fetch'];

function configure(fetch: Fetch, extra: Partial<Parameters<typeof Monaryo.configure>[0]> = {}) {
  return Monaryo.configure({
    apiKey: API_KEY,
    baseUrl: BASE,
    fetch,
    storage: new MemoryStorage(),
    retryBaseDelayMs: 1,
    appUserId: 'user_42',
    ...extra,
  });
}

const keysBody = (...signers: TestSigner[]) => ({
  signatureVersion: 'monaryo-sdk-signature-v1',
  keys: signers.map((s) => ({ keyId: s.keyId, algorithm: 'Ed25519', publicKey: s.publicKey })),
});

const isKeys = (call: RecordedCall) => new URL(call.url).pathname === '/sdk/v1/keys';

afterEach(() => {
  mock.timers.reset();
});

describe('imzalı yanıt: kipler', () => {
  it('varsayılan informational: nonce gönderir, gömülü anahtarla verified', async () => {
    const { fetch, calls } = mockFetch((call) => signedJson(signer, call, 200, subscriberFor('user_42')));
    const client = configure(fetch, { signingPublicKeys: [vectors.publicKey] });
    assert.equal(client.entitlementVerification, 'informational');
    const info = await client.getCustomerInfo();
    assert.equal(info.verification, 'verified');
    assert.match(calls[0]!.headers['x-monaryo-nonce']!, NONCE_PATTERN);
    assert.ok(Buffer.from(calls[0]!.headers['x-monaryo-nonce']!, 'base64').length >= 16);
    assert.equal(calls.length, 1, 'gömülü anahtar varken /keys çağrılmaz');
  });

  it('temel adresteki yol öneki ve sorgu imzaya girer (sunucunun gördüğü tam yol)', async () => {
    const { fetch, calls } = mockFetch((call) => signedJson(signer, call, 200, fixture('offerings.json')));
    const client = configure(fetch, { baseUrl: 'http://localhost:8080/api/', signingPublicKeys: [vectors.publicKey], country: 'TR' });
    await client.getOfferings();
    assert.equal(new URL(calls[0]!.url).pathname, '/api/sdk/v1/offerings');
    // İmzalayıcı tam yolu kullandı; doğrulama da aynısıyla başarılı olmalı (enforced kipte hata yok).
    const strict = configure(fetch, { baseUrl: 'http://localhost:8080/api', signingPublicKeys: [vectors.publicKey], entitlementVerification: 'enforced', country: 'TR' });
    const offerings = await strict.getOfferings();
    assert.equal(offerings.currentOfferingId, 'default');
  });

  it('informational: değiştirilmiş gövde ya da eksik başlık failed, haklar yine döner', async () => {
    const tampered = JSON.stringify(subscriberFor('user_42', { managementUrl: 'https://evil.example' }));
    const { fetch } = mockFetch(
      (call) => signedJson(signer, call, 200, subscriberFor('user_42'), { tamperedBody: tampered }),
      (call) => signedJson(signer, call, 200, subscriberFor('user_42'), { omit: ['signature'] }),
    );
    const client = configure(fetch, { signingPublicKeys: [vectors.publicKey] });
    const first = await client.getCustomerInfo();
    assert.equal(first.verification, 'failed');
    assert.equal(first.managementUrl, 'https://evil.example');
    const second = await client.getCustomerInfo({ forceRefresh: true });
    assert.equal(second.verification, 'failed');
  });

  it('informational: başka nonce ile imzalanmış yanıt (yeniden oynatma) failed', async () => {
    const { fetch } = mockFetch((call) => signedJson(signer, call, 200, subscriberFor('user_42'), { nonce: vectors.cases[0].nonce }));
    const client = configure(fetch, { signingPublicKeys: [vectors.publicKey] });
    assert.equal((await client.getCustomerInfo()).verification, 'failed');
  });

  it('saat kayması 5 dakikayı aşarsa failed', async () => {
    mock.timers.enable({ apis: ['Date'], now: Number(vectors.timestamp) });
    const { fetch } = mockFetch((call) => signedJson(signer, call, 200, subscriberFor('user_42'), { timestamp: Date.now() - 6 * 60 * 1000 }));
    const client = configure(fetch, { signingPublicKeys: [vectors.publicKey] });
    assert.equal((await client.getCustomerInfo()).verification, 'failed');
  });

  it('disabled: nonce gönderilmez, sonuç notRequested', async () => {
    const { fetch, calls } = mockFetch((call) => signedJson(signer, call, 200, subscriberFor('user_42')));
    const client = configure(fetch, { entitlementVerification: 'disabled' });
    const info = await client.getCustomerInfo();
    assert.equal(info.verification, 'notRequested');
    assert.equal(calls[0]!.headers['x-monaryo-nonce'], undefined);
    assert.equal(calls.length, 1);
  });

  it('enforced: güvenilmez yanıt signature_verification_failed fırlatır ve önbellek güncellenmez', async () => {
    const changed = subscriberFor('user_42', { managementUrl: 'https://changed.example' });
    const { fetch } = mockFetch(
      (call) => signedJson(signer, call, 200, subscriberFor('user_42')),
      (call) => signedJson(signer, call, 200, changed, { omit: ['timestamp'] }),
      (call) => signedJson(signer, call, 200, changed, { tamperedBody: JSON.stringify(changed).replace('user_42', 'user_43') }),
    );
    const client = configure(fetch, { signingPublicKeys: [vectors.publicKey], entitlementVerification: 'enforced' });
    const verified = await client.getCustomerInfo();
    assert.equal(verified.verification, 'verified');
    await assert.rejects(client.getCustomerInfo({ forceRefresh: true }), (e: unknown) => {
      assert.ok(isMonaryoError(e));
      assert.equal(e.code, 'signature_verification_failed');
      assert.equal(e.status, 0);
      assert.equal(e.detail, 'missing_headers');
      return true;
    });
    await assert.rejects(client.getCustomerInfo({ forceRefresh: true }), (e: unknown) => isMonaryoError(e) && e.detail === 'invalid_signature');
    const cached = await client.getCustomerInfo();
    assert.equal(cached.managementUrl, verified.managementUrl);
    assert.equal(cached.verification, 'verified');
  });

  it('enforced: imzasız hata yanıtı sunucu hatası yerine signature_verification_failed olur; imzalı hata aynen gelir', async () => {
    const { fetch } = mockFetch(
      () => json(404, { status: 404, code: 'offer_not_found' }),
      (call) => signedJson(signer, call, 403, { status: 403, code: 'offer_not_eligible', trace_id: 't9' }),
    );
    const client = configure(fetch, { signingPublicKeys: [vectors.publicKey], entitlementVerification: 'enforced' });
    await assert.rejects(client.getOffers(), (e: unknown) => isMonaryoError(e) && e.code === 'signature_verification_failed');
    await assert.rejects(client.getOffers(), (e: unknown) => isMonaryoError(e) && e.code === 'offer_not_eligible' && e.traceId === 't9');
  });

  it('enforced: imzasız 429/5xx gövdesi okunmadan geçici sunucu hatası olur; önbelleğe dönülür', async () => {
    // Gövde başka bir hata gibi davranmaya çalışır; güvenilmediği için kodu ve durumu dikkate alınmaz.
    const forged = { status: 404, code: 'subscriber_not_found', trace_id: 'sahte' };
    for (const status of [429, 500, 502, 503]) {
      const client = configure(mockFetch(() => json(status, forged)).fetch, {
        signingPublicKeys: [vectors.publicKey],
        entitlementVerification: 'enforced',
      });
      await assert.rejects(client.getOffers(), (e: unknown) => {
        assert.ok(isMonaryoError(e));
        assert.deepEqual([e.code, e.status, e.traceId], ['http_error', status, null]);
        return true;
      });
    }
    let down = false;
    const { fetch } = mockFetch((call) => (down ? json(502, forged) : signedJson(signer, call, 200, subscriberFor('user_42'))));
    const client = configure(fetch, { signingPublicKeys: [vectors.publicKey], entitlementVerification: 'enforced' });
    await client.getCustomerInfo();
    down = true;
    assert.equal((await client.getCustomerInfo({ forceRefresh: true })).verification, 'verified');
  });

  it('enforced: imzasız 2xx ve 429 dışındaki 4xx reddedilir; imzalı 5xx sunucu kodunu korur', async () => {
    const extra = { signingPublicKeys: [vectors.publicKey], entitlementVerification: 'enforced' } as const;
    for (const status of [200, 400, 401, 404, 409, 422]) {
      const client = configure(mockFetch(() => json(status, { status, code: 'x', offers: [] })).fetch, extra);
      await assert.rejects(client.getOffers(), (e: unknown) => isMonaryoError(e) && e.code === 'signature_verification_failed');
    }
    const { fetch } = mockFetch((call) => signedJson(signer, call, 503, { status: 503, code: 'store_unavailable' }));
    await assert.rejects(configure(fetch, extra).getOffers(), (e: unknown) => isMonaryoError(e) && e.code === 'store_unavailable' && e.status === 503);
  });

  it('enforced: teklifler (offerings) güvenilmezse önbelleğe yazılmaz', async () => {
    const { fetch, calls } = mockFetch(
      () => json(200, fixture('offerings.json')),
      (call) => signedJson(signer, call, 200, fixture('offerings.json')),
    );
    const client = configure(fetch, { signingPublicKeys: [vectors.publicKey], entitlementVerification: 'enforced' });
    await assert.rejects(client.getOfferings(), (e: unknown) => isMonaryoError(e) && e.code === 'signature_verification_failed');
    const offerings = await client.getOfferings();
    assert.equal(offerings.currentOfferingId, 'default');
    assert.equal(calls.length, 2, 'ilk (güvenilmez) yanıt önbelleğe alınmadığı için ikinci çağrı ağa gider');
  });

  it('yeniden denemelerde her denemede yeni nonce', async () => {
    const { fetch, calls } = mockFetch(
      () => json(503, { status: 503, code: 'store_unavailable' }),
      (call) => signedJson(signer, call, 200, subscriberFor('user_42')),
    );
    const client = configure(fetch, { signingPublicKeys: [vectors.publicKey] });
    const info = await client.getCustomerInfo();
    assert.equal(info.verification, 'verified');
    assert.notEqual(calls[0]!.headers['x-monaryo-nonce'], calls[1]!.headers['x-monaryo-nonce']);
  });

  it('geçersiz yapılandırma reddedilir', () => {
    const { fetch } = mockFetch(json(200, {}));
    assert.throws(() => configure(fetch, { entitlementVerification: 'strict' as never }), (e: unknown) => isMonaryoError(e) && e.code === 'configuration_error');
    assert.throws(() => configure(fetch, { signingPublicKeys: ['AAAA'] }), /signingPublicKeys\[0\]/);
  });
});

describe('imzalı yanıt: anahtar önbelleği ve döndürme', () => {
  it('TOFU: anahtar /sdk/v1/keys ile bir kez alınır (nonce yok) ve depolamada saklanır', async () => {
    const storage = new MemoryStorage();
    const { fetch, calls } = mockFetch((call) => (isKeys(call) ? json(200, keysBody(signer)) : signedJson(signer, call, 200, subscriberFor('user_42'))));
    const client = configure(fetch, { storage });
    assert.equal((await client.getCustomerInfo()).verification, 'verified');
    assert.deepEqual(calls.map((c) => new URL(c.url).pathname), ['/sdk/v1/subscribers/user_42', '/sdk/v1/keys']);
    assert.equal(calls[1]!.headers['x-monaryo-nonce'], undefined);
    assert.deepEqual(JSON.parse(storage.getItem('monaryo.signingKeys')!), { [signer.keyId]: signer.publicKey });

    // Aynı depolamayla yeni oturum: anahtar cihazdan okunur, uç yeniden çağrılmaz.
    const second = configure(fetch, { storage });
    assert.equal((await second.getCustomerInfo({ forceRefresh: true })).verification, 'verified');
    assert.equal(calls.filter(isKeys).length, 1);
  });

  it('döndürme: bilinmeyen keyId /keys yeniden okunarak doğrulanır; aynı keyId için dakikada en çok bir kez', async () => {
    mock.timers.enable({ apis: ['Date'], now: Number(vectors.timestamp) });
    const storage = new MemoryStorage();
    storage.setItem('monaryo.signingKeys', JSON.stringify({ [signer.keyId]: signer.publicKey }));
    const next = randomSigner();
    let rotated = false;
    const { fetch, calls } = mockFetch((call) => {
      if (isKeys(call)) return json(200, rotated ? keysBody(signer, next) : keysBody(signer));
      return signedJson(next, call, 200, subscriberFor('user_42'));
    });
    const client = configure(fetch, { storage });
    // Sunucu henüz yeni anahtarı yayınlamadı: bilinmeyen anahtar → failed.
    assert.equal((await client.getCustomerInfo()).verification, 'failed');
    assert.equal(calls.filter(isKeys).length, 1);
    // Bir dakika dolmadan aynı keyId için uç yeniden çağrılmaz.
    rotated = true;
    assert.equal((await client.getCustomerInfo({ forceRefresh: true })).verification, 'failed');
    assert.equal(calls.filter(isKeys).length, 1);
    // Bir dakika sonra yeniden okunur; yeni anahtar listede olduğu için doğrulanır.
    mock.timers.tick(61_000);
    assert.equal((await client.getCustomerInfo({ forceRefresh: true })).verification, 'verified');
    assert.equal(calls.filter(isKeys).length, 2);
    assert.deepEqual(Object.keys(JSON.parse(storage.getItem('monaryo.signingKeys')!)).sort(), [signer.keyId, next.keyId].sort());
  });

  it('/keys yanıtında kimliği uymayan, 32 bayt olmayan ya da Ed25519 olmayan anahtar atılır', async () => {
    const bad = {
      keys: [
        { keyId: '0000000000000000', algorithm: 'Ed25519', publicKey: signer.publicKey },
        { keyId: signer.keyId, algorithm: 'RSA', publicKey: signer.publicKey },
        { keyId: signer.keyId, algorithm: 'Ed25519', publicKey: 'AAAA' },
      ],
    };
    const storage = new MemoryStorage();
    const { fetch } = mockFetch((call) => (isKeys(call) ? json(200, bad) : signedJson(signer, call, 200, subscriberFor('user_42'))));
    const client = configure(fetch, { storage });
    assert.equal((await client.getCustomerInfo()).verification, 'failed');
    assert.equal(storage.getItem('monaryo.signingKeys'), null);
  });

  it('gömülü anahtar verilirse önbellekteki ya da uçtaki anahtar kullanılmaz', async () => {
    const other = randomSigner();
    const storage = new MemoryStorage();
    storage.setItem('monaryo.signingKeys', JSON.stringify({ [other.keyId]: other.publicKey }));
    const { fetch, calls } = mockFetch((call) => (isKeys(call) ? json(200, keysBody(other)) : signedJson(other, call, 200, subscriberFor('user_42'))));
    const client = configure(fetch, { storage, signingPublicKeys: [vectors.publicKey] });
    assert.equal((await client.getCustomerInfo()).verification, 'failed');
    assert.equal(calls.filter(isKeys).length, 0);
  });
});

describe('imzalı yanıt: önbellek', () => {
  it('önbellekten dönen CustomerInfo kaydedildiği andaki sonucu taşır; 1.0.0 kaydı notRequested olur', async () => {
    const storage = new MemoryStorage();
    const { fetch } = mockFetch((call) => signedJson(signer, call, 200, subscriberFor('user_42')));
    const client = configure(fetch, { storage, signingPublicKeys: [vectors.publicKey] });
    await client.getCustomerInfo();
    const again = configure(fetch, { storage, signingPublicKeys: [vectors.publicKey] });
    assert.equal((await again.getCustomerInfo()).verification, 'verified');

    const legacy = new MemoryStorage();
    const old = fixture('subscriber.json').subscriber;
    old.appUserId = 'user_42';
    legacy.setItem(
      'monaryo.customerInfo',
      JSON.stringify({ appUserId: 'user_42', savedAt: Date.now(), value: { ...old, activeEntitlements: {} } }),
    );
    const legacyClient = configure(fetch, { storage: legacy });
    assert.equal((await legacyClient.getCustomerInfo()).verification, 'notRequested');
  });

  it('logIn sonucu doğrulama sonucunu taşır', async () => {
    const { fetch } = mockFetch((call) =>
      signedJson(signer, call, 200, { subscriber: (subscriberFor('user_99') as any).subscriber, created: true }),
    );
    const client = configure(fetch, { appUserId: undefined, signingPublicKeys: [vectors.publicKey] });
    const result = await client.logIn('user_99');
    assert.equal(result.customerInfo.verification, 'verified');
  });
});
