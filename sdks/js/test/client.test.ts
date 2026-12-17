import { afterEach, describe, it, mock } from 'node:test';
import assert from 'node:assert/strict';
import { MemoryStorage, Monaryo, MonaryoError, isMonaryoError, CACHE_TTL_MS } from '@monaryo/sdk';
import type { CustomerInfo, MonaryoStorage } from '@monaryo/sdk';
import { decodedPathId, fixture, json, mockFetch, offline, subscriberFor } from './helpers.ts';

const API_KEY = 'mpk_test_123';
const BASE = 'http://localhost:8080';

function configure(fetch: ReturnType<typeof mockFetch>['fetch'], extra: Partial<Parameters<typeof Monaryo.configure>[0]> = {}) {
  return Monaryo.configure({ apiKey: API_KEY, baseUrl: BASE, fetch, storage: new MemoryStorage(), retryBaseDelayMs: 1, ...extra });
}

afterEach(() => {
  mock.timers.reset();
});

describe('anahtar doğrulama (istemci)', () => {
  it('msk_ anahtarını reddeder', () => {
    assert.throws(
      () => Monaryo.configure({ apiKey: 'msk_secret', storage: new MemoryStorage() }),
      (error: unknown) => isMonaryoError(error) && error.code === 'secret_key_not_allowed',
    );
  });

  it('boş ya da önekleri tanınmayan anahtarı reddeder', () => {
    for (const apiKey of ['', 'abc', 'whsec_x']) {
      assert.throws(
        () => Monaryo.configure({ apiKey, storage: new MemoryStorage() }),
        (error: unknown) => error instanceof MonaryoError && error.code === 'invalid_api_key',
      );
    }
  });

  it('geçersiz appUserId ve baseUrl reddedilir', () => {
    assert.throws(() => Monaryo.configure({ apiKey: API_KEY, appUserId: 'boşluk var', storage: new MemoryStorage() }), /appUserId/);
    assert.throws(() => Monaryo.configure({ apiKey: API_KEY, appUserId: 'a'.repeat(129), storage: new MemoryStorage() }), /appUserId/);
    assert.throws(() => Monaryo.configure({ apiKey: API_KEY, baseUrl: 'ftp://x', storage: new MemoryStorage() }), /baseUrl/);
  });

  it('mpk_ anahtarıyla yapılandırılır ve paylaşılan örnek atanır', () => {
    const { fetch } = mockFetch(json(200, {}));
    const client = configure(fetch);
    assert.equal(Monaryo.shared, client);
    assert.equal(Monaryo.isConfigured, true);
  });
});

describe('istekler ve başlıklar', () => {
  it('getCustomerInfo doğru uç, başlık ve yüzde-kodlanmış kimlik kullanır', async () => {
    const { fetch, calls } = mockFetch(json(200, subscriberFor('user:42@acme')));
    const client = configure(fetch, { appUserId: 'user:42@acme' });
    assert.equal(await client.getCachedCustomerInfo(), null);
    const info = await client.getCustomerInfo();
    assert.deepEqual(await client.getCachedCustomerInfo(), info);
    assert.equal(info.appUserId, 'user:42@acme');
    assert.equal(calls.length, 1);
    const call = calls[0]!;
    assert.equal(call.method, 'GET');
    assert.equal(call.url, `${BASE}/sdk/v1/subscribers/user%3A42%40acme`);
    assert.equal(call.headers['authorization'], `Bearer ${API_KEY}`);
    assert.equal(call.headers['x-monaryo-sdk'], 'js/1.4.0');
    assert.equal(call.headers['x-monaryo-platform'], 'web');
  });

  it('hata gövdesini code/status/traceId/fields ile MonaryoError olarak taşır', async () => {
    const { fetch } = mockFetch(
      json(422, {
        status: 422,
        code: 'validation_failed',
        title: 'Unprocessable Entity',
        detail: '',
        fields: { appUserId: 'required' },
        trace_id: '6a94f0',
      }),
    );
    const client = configure(fetch, { appUserId: 'user_42' });
    await assert.rejects(client.getCustomerInfo(), (error: unknown) => {
      assert.ok(error instanceof MonaryoError);
      assert.equal(error.code, 'validation_failed');
      assert.equal(error.status, 422);
      assert.equal(error.traceId, '6a94f0');
      assert.equal(error.title, 'Unprocessable Entity');
      assert.equal(error.detail, null);
      assert.deepEqual(error.fields, { appUserId: 'required' });
      return true;
    });
  });

  it('JSON olmayan hata yanıtı http_error olur', async () => {
    const { fetch } = mockFetch(new Response('<html>bad</html>', { status: 400 }));
    const client = configure(fetch, { appUserId: 'user_42' });
    await assert.rejects(client.getCustomerInfo(), (e: unknown) => isMonaryoError(e) && e.code === 'http_error' && e.status === 400);
  });

  it('beklenmeyen yanıt şekli unexpected_response olur', async () => {
    const { fetch } = mockFetch(json(200, { subscriber: { appUserId: 1 } }));
    const client = configure(fetch, { appUserId: 'user_42' });
    await assert.rejects(client.getCustomerInfo(), (e: unknown) => isMonaryoError(e) && e.code === 'unexpected_response');
  });
});

describe('yeniden deneme', () => {
  for (const status of [429, 502, 503, 504]) {
    it(`${status} yanıtında yeniden dener ve başarıya ulaşır`, async () => {
      const { fetch, calls } = mockFetch(json(status, { status, code: 'rate_limited' }), json(200, subscriberFor('user_42')));
      const client = configure(fetch, { appUserId: 'user_42' });
      const info = await client.getCustomerInfo();
      assert.equal(info.appUserId, 'user_42');
      assert.equal(calls.length, 2);
    });
  }

  it('en çok 3 deneme yapar, sonra son hatayı fırlatır', async () => {
    const { fetch, calls } = mockFetch(() => json(503, { status: 503, code: 'store_unavailable', trace_id: 't1' }));
    const client = configure(fetch, { appUserId: 'user_42' });
    await assert.rejects(client.getCustomerInfo(), (e: unknown) => isMonaryoError(e) && e.code === 'store_unavailable' && e.traceId === 't1');
    assert.equal(calls.length, 3);
  });

  it('diğer 4xx ve 500 yanıtlarını yeniden denemez', async () => {
    for (const status of [400, 401, 404, 422, 500]) {
      const { fetch, calls } = mockFetch(() => json(status, { status, code: 'x' }));
      const client = configure(fetch, { appUserId: 'user_42' });
      await assert.rejects(client.getCustomerInfo());
      assert.equal(calls.length, 1, `status ${status}`);
    }
  });

  it('zaman aşımında timeout hatası verir', async () => {
    const fetch = (_url: string, init: RequestInit) =>
      new Promise<Response>((_resolve, reject) => {
        init.signal?.addEventListener('abort', () => reject(new DOMException('aborted', 'AbortError')));
      });
    const client = Monaryo.configure({ apiKey: API_KEY, appUserId: 'user_42', fetch, storage: new MemoryStorage(), timeoutMs: 20 });
    await assert.rejects(client.getCustomerInfo(), (e: unknown) => isMonaryoError(e) && e.code === 'timeout' && e.status === 0);
  });
});

describe('önbellek ve çevrimdışı', () => {
  it('5 dakika içinde önbellekten döner, sonra yeniden ister', async () => {
    mock.timers.enable({ apis: ['Date'], now: 1_000_000 });
    const { fetch, calls } = mockFetch(() => json(200, subscriberFor('user_42')));
    const client = configure(fetch, { appUserId: 'user_42' });
    await client.getCustomerInfo();
    mock.timers.tick(CACHE_TTL_MS - 1);
    await client.getCustomerInfo();
    assert.equal(calls.length, 1);
    mock.timers.tick(1);
    await client.getCustomerInfo();
    assert.equal(calls.length, 2);
  });

  it('forceRefresh taze önbelleği atlar', async () => {
    const { fetch, calls } = mockFetch(() => json(200, subscriberFor('user_42')));
    const client = configure(fetch, { appUserId: 'user_42' });
    await client.getCustomerInfo();
    await client.getCustomerInfo({ forceRefresh: true });
    assert.equal(calls.length, 2);
  });

  it('ağ yoksa süresi geçmiş önbelleği döndürür', async () => {
    mock.timers.enable({ apis: ['Date'], now: 1_000_000 });
    const { fetch } = mockFetch(json(200, subscriberFor('user_42')), offline);
    const client = configure(fetch, { appUserId: 'user_42' });
    const first = await client.getCustomerInfo();
    mock.timers.tick(CACHE_TTL_MS * 10);
    const second = await client.getCustomerInfo();
    assert.deepEqual(second, first);
  });

  it('üç günden eski önbellekte süresi dolmuş hak etkin sayılmaz', async () => {
    const start = Date.parse('2026-12-12T09:30:00Z');
    const day = 24 * 60 * 60 * 1000;
    mock.timers.enable({ apis: ['Date'], now: start });
    const body = subscriberFor('user_42') as any;
    body.subscriber.entitlements.premium.expiresAt = '2026-12-13T09:30:00Z';
    const { fetch } = mockFetch(json(200, body), offline);
    const client = configure(fetch, { appUserId: 'user_42' });
    await client.getCustomerInfo();
    const seen: boolean[] = [];
    client.subscribe((info) => seen.push('premium' in info.activeEntitlements));
    // Üç gün dolmadan sunucunun son hesabı geçerlidir.
    mock.timers.tick(3 * day);
    assert.equal('premium' in (await client.getCustomerInfo()).activeEntitlements, true);
    mock.timers.tick(1000);
    const info = await client.getCustomerInfo();
    assert.equal(info.entitlements['premium']?.isActive, false);
    assert.equal('premium' in info.activeEntitlements, false);
    assert.equal('premium' in (await client.getCachedCustomerInfo())!.activeEntitlements, false);
    assert.equal(seen.at(-1), false);
  });

  it('yeniden denemeler tükenince (503) önbelleğe döner', async () => {
    const { fetch } = mockFetch(json(200, subscriberFor('user_42')), () => json(503, { status: 503, code: 'store_unavailable' }));
    const client = configure(fetch, { appUserId: 'user_42' });
    const first = await client.getCustomerInfo();
    const second = await client.getCustomerInfo({ forceRefresh: true });
    assert.deepEqual(second, first);
  });

  it('önbellek yoksa ağ hatası network_error olarak fırlatılır', async () => {
    const { fetch } = mockFetch(offline);
    const client = configure(fetch, { appUserId: 'user_42' });
    await assert.rejects(client.getCustomerInfo(), (e: unknown) => isMonaryoError(e) && e.code === 'network_error');
  });

  it('401 gibi kalıcı hatalarda önbelleğe dönmez', async () => {
    const { fetch } = mockFetch(json(200, subscriberFor('user_42')), json(401, { status: 401, code: 'invalid_api_key' }));
    const client = configure(fetch, { appUserId: 'user_42' });
    await client.getCustomerInfo();
    await assert.rejects(client.getCustomerInfo({ forceRefresh: true }), (e: unknown) => isMonaryoError(e) && e.code === 'invalid_api_key');
  });

  it('önbellek depolamada kalıcıdır ve yeni örnek çevrimdışıyken onu kullanır', async () => {
    const storage = new MemoryStorage();
    const online = mockFetch(json(200, subscriberFor('user_42')));
    await configure(online.fetch, { appUserId: 'user_42', storage }).getCustomerInfo();
    const down = mockFetch(offline);
    const info = await configure(down.fetch, { appUserId: 'user_42', storage }).getCustomerInfo();
    assert.equal(info.appUserId, 'user_42');
    assert.equal(down.calls.length, 0, 'taze önbellek ağa gitmeden döner');
  });

  it('getOfferings önbelleğe alınır ve çevrimdışıyken önbellekten döner', async () => {
    const { fetch, calls } = mockFetch(json(200, fixture('offerings.json')), offline);
    const client = configure(fetch, { appUserId: 'user_42' });
    const first = await client.getOfferings();
    assert.equal(calls[0]!.url, `${BASE}/sdk/v1/offerings?appUserId=user_42`);
    const cached = await client.getOfferings();
    assert.equal(calls.length, 1);
    const fallback = await client.getOfferings({ forceRefresh: true });
    assert.equal(calls.length, 2);
    assert.deepEqual(cached, first);
    assert.deepEqual(fallback, first);
  });
});

describe('anonim kimlik, logIn ve logOut', () => {
  it('appUserId verilmezse $anon:<uuid-v4> üretir ve depolamada saklar', async () => {
    const storage = new MemoryStorage();
    const { fetch } = mockFetch(json(200, {}));
    const id = await configure(fetch, { storage }).getAppUserId();
    assert.match(id, /^\$anon:[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/);
    assert.equal(storage.getItem('monaryo.appUserId'), id);
    const again = await configure(fetch, { storage }).getAppUserId();
    assert.equal(again, id, 'yeniden açılışta aynı kimlik kullanılır');
  });

  it('asenkron depolamayı destekler', async () => {
    const map = new Map<string, string>();
    const storage: MonaryoStorage = {
      getItem: async (key) => map.get(key) ?? null,
      setItem: async (key, value) => void map.set(key, value),
      removeItem: async (key) => void map.delete(key),
    };
    const { fetch } = mockFetch((call) => json(200, subscriberFor(decodedPathId(call.url))));
    const client = configure(fetch, { storage });
    const info = await client.getCustomerInfo();
    assert.ok(info.appUserId.startsWith('$anon:'));
    assert.equal(map.get('monaryo.appUserId'), info.appUserId);
  });

  it('logIn anonim kimliği /identify ile bağlar ve yeni kimliğe geçer', async () => {
    const storage = new MemoryStorage();
    const { fetch, calls } = mockFetch((call) =>
      call.url.endsWith('/identify')
        ? json(200, { ...(subscriberFor('user_42') as object), created: true })
        : json(200, subscriberFor(decodedPathId(call.url))),
    );
    const client = configure(fetch, { storage });
    const anon = await client.getAppUserId();
    assert.equal(await client.isAnonymous(), true);
    const result = await client.logIn('user_42');
    assert.equal(result.created, true);
    assert.equal(result.customerInfo.appUserId, 'user_42');
    const identify = calls.at(-1)!;
    assert.equal(identify.method, 'POST');
    assert.equal(identify.url, `${BASE}/sdk/v1/subscribers/${encodeURIComponent(anon)}/identify`);
    assert.deepEqual(identify.body, { newAppUserId: 'user_42' });
    assert.equal(identify.headers['content-type'], 'application/json');
    assert.equal(await client.getAppUserId(), 'user_42');
    assert.equal(storage.getItem('monaryo.appUserId'), 'user_42');
    // logIn yanıtı önbelleğe yazıldığı için ağa gidilmez.
    const before = calls.length;
    await client.getCustomerInfo();
    assert.equal(calls.length, before);
  });

  it('logIn aynı kimlikle çağrılırsa identify yapmaz', async () => {
    const { fetch, calls } = mockFetch(() => json(200, subscriberFor('user_42')));
    const client = configure(fetch, { appUserId: 'user_42' });
    const result = await client.logIn('user_42');
    assert.equal(result.created, false);
    assert.ok(calls.every((c) => !c.url.endsWith('/identify')));
  });

  it('logIn geçersiz ya da anonim kimliği reddeder', async () => {
    const { fetch } = mockFetch(json(200, {}));
    const client = configure(fetch);
    assert.throws(() => client.logIn(''), (e: unknown) => isMonaryoError(e) && e.code === 'invalid_app_user_id');
    assert.throws(() => client.logIn('$anon:3f1c2b8e-6a8b-4c1d-9e2f-0a1b2c3d4e5f'), /appUserId/);
  });

  it('logIn başarısız olursa kimlik değişmez', async () => {
    const { fetch } = mockFetch(json(422, { status: 422, code: 'validation_failed' }));
    const client = configure(fetch);
    const anon = await client.getAppUserId();
    await assert.rejects(client.logIn('user_42'));
    assert.equal(await client.getAppUserId(), anon);
  });

  it('logOut yeni anonim kimlik üretir ve önceki önbelleği temizler', async () => {
    const storage = new MemoryStorage();
    const { fetch, calls } = mockFetch((call) => json(200, subscriberFor(decodedPathId(call.url))));
    const client = configure(fetch, { appUserId: 'user_42', storage });
    await client.getCustomerInfo();
    const info = await client.logOut();
    const id = await client.getAppUserId();
    assert.ok(id.startsWith('$anon:'));
    assert.equal(info.appUserId, id);
    assert.equal(decodedPathId(calls.at(-1)!.url), id);
    assert.equal(storage.getItem('monaryo.appUserId'), id);
    const second = await client.logOut();
    assert.notEqual(second.appUserId, id, 'her logOut yeni kimlik üretir');
  });
});

describe('dinleyici', () => {
  it('CustomerInfo değiştiğinde bildirir, aynı veride bildirmez, abonelik kaldırılabilir', async () => {
    let premiumActive = true;
    const { fetch } = mockFetch(() => {
      const body = subscriberFor('user_42', { requestedAt: new Date().toISOString() }) as any;
      body.subscriber.entitlements.premium.isActive = premiumActive;
      return json(200, body);
    });
    const client = configure(fetch, { appUserId: 'user_42' });
    const received: CustomerInfo[] = [];
    const unsubscribe = client.subscribe((info) => received.push(info));

    await client.getCustomerInfo();
    assert.equal(received.length, 1);
    await client.getCustomerInfo({ forceRefresh: true });
    assert.equal(received.length, 1, 'yalnız requestedAt farklıysa bildirim yok');

    premiumActive = false;
    await client.getCustomerInfo({ forceRefresh: true });
    assert.equal(received.length, 2);
    assert.deepEqual(Object.keys(received[1]!.activeEntitlements), []);

    unsubscribe();
    premiumActive = true;
    await client.getCustomerInfo({ forceRefresh: true });
    assert.equal(received.length, 2);
  });

  it('logIn sonrası yeni kullanıcı için bildirir; hata fırlatan dinleyici diğerlerini durdurmaz', async () => {
    const { fetch } = mockFetch((call) =>
      call.url.endsWith('/identify')
        ? json(200, { ...(subscriberFor('user_42') as object), created: false })
        : json(200, subscriberFor(decodedPathId(call.url))),
    );
    const client = configure(fetch);
    const ids: string[] = [];
    const originalError = console.error;
    console.error = () => {};
    try {
      client.subscribe(() => {
        throw new Error('dinleyici hatası');
      });
      client.subscribe((info) => ids.push(info.appUserId));
      await client.getCustomerInfo();
      await client.logIn('user_42');
    } finally {
      console.error = originalError;
    }
    assert.equal(ids.length, 2);
    assert.equal(ids[1], 'user_42');
  });
});

describe('öznitelikler (setAttributes)', () => {
  const RESULT = { updated: 2, deleted: 1, ignored: [] };

  it('geçerli kimlik için doğru yol ve gövdeyle POST yapar; null JSON null olarak gider', async () => {
    const { fetch, calls } = mockFetch(json(200, RESULT));
    const client = configure(fetch, { appUserId: 'user:42@acme' });
    const result = await client.setAttributes({ $email: 'ayse@example.com', favorite_team: 'Fenerbahçe', plan_hint: null });
    assert.deepEqual(result, { updated: 2, deleted: 1, ignored: [] });
    const call = calls[0]!;
    assert.equal(call.method, 'POST');
    assert.equal(call.url, `${BASE}/sdk/v1/subscribers/user%3A42%40acme/attributes`);
    assert.deepEqual(call.body, { attributes: { $email: 'ayse@example.com', favorite_team: 'Fenerbahçe', plan_hint: null } });
    assert.equal(call.headers['authorization'], `Bearer ${API_KEY}`);
    assert.equal(call.headers['x-monaryo-sdk'], 'js/1.4.0');
    assert.equal(call.headers['x-monaryo-platform'], 'web');
    assert.equal(call.headers['content-type'], 'application/json');
  });

  it('anonim kimlik için yüzde-kodlanmış anonim kimliği kullanır', async () => {
    const { fetch, calls } = mockFetch(json(200, RESULT));
    const client = configure(fetch);
    await client.setAttributes({ plan_hint: 'pro' });
    assert.match(decodedPathId(calls[0]!.url), /^\$anon:/);
    assert.ok(calls[0]!.url.includes('/sdk/v1/subscribers/%24anon%3A'));
    assert.ok(calls[0]!.url.endsWith('/attributes'));
  });

  it('yanıttaki ignored listesini döndürür', async () => {
    const { fetch } = mockFetch(json(200, { updated: 1, deleted: 0, ignored: ['$ip'] }));
    const client = configure(fetch, { appUserId: 'user_42' });
    assert.deepEqual((await client.setAttributes({ a: 'b' })).ignored, ['$ip']);
  });

  it('$ip, bilinmeyen $ anahtarı ve desen dışı anahtarı istek göndermeden reddeder', async () => {
    const { fetch, calls } = mockFetch(json(200, RESULT));
    const client = configure(fetch, { appUserId: 'user_42' });
    const cases: Array<Record<string, string>> = [{ $ip: '1.2.3.4' }, { $unknown: 'x' }, { '1abc': 'x' }, { 'has space': 'x' }, { ['a'.repeat(41)]: 'x' }];
    for (const attributes of cases) {
      await assert.rejects(client.setAttributes(attributes), (e: unknown) => {
        assert.ok(isMonaryoError(e));
        assert.equal(e.code, 'validation_failed');
        assert.equal(e.status, 0);
        assert.ok(e.fields && Object.keys(attributes)[0]! in e.fields);
        return true;
      });
    }
    assert.equal(calls.length, 0);
  });

  it('uzun değeri, 50 üstü anahtarı ve metin olmayan değeri reddeder', async () => {
    const { fetch, calls } = mockFetch(json(200, RESULT));
    const client = configure(fetch, { appUserId: 'user_42' });
    await assert.rejects(client.setAttributes({ note: 'x'.repeat(501) }), (e: unknown) => isMonaryoError(e) && e.code === 'validation_failed');
    const many = Object.fromEntries(Array.from({ length: 51 }, (_, i) => [`k${i}`, 'v']));
    await assert.rejects(client.setAttributes(many), (e: unknown) => isMonaryoError(e) && e.code === 'validation_failed');
    await assert.rejects(client.setAttributes({ n: 5 as unknown as string }), (e: unknown) => isMonaryoError(e) && e.code === 'validation_failed');
    assert.equal(calls.length, 0);
    // Sınır değerler kabul edilir.
    const okFetch = mockFetch(json(200, RESULT));
    const okClient = configure(okFetch.fetch, { appUserId: 'user_42' });
    const fifty = Object.fromEntries(Array.from({ length: 50 }, (_, i) => [`k${i}`, 'x'.repeat(500)]));
    await okClient.setAttributes(fifty);
    assert.equal(okFetch.calls.length, 1);
  });

  it('kısayollar doğru rezerve anahtara yazar', async () => {
    const { fetch, calls } = mockFetch(() => json(200, RESULT));
    const client = configure(fetch, { appUserId: 'user_42' });
    await client.setEmail('ayse@example.com');
    await client.setDisplayName('Ayşe');
    await client.setPhoneNumber(null);
    assert.deepEqual(
      calls.map((c) => c.body),
      [{ attributes: { $email: 'ayse@example.com' } }, { attributes: { $displayName: 'Ayşe' } }, { attributes: { $phoneNumber: null } }],
    );
  });

  it('logIn sonrası yeni kimliğe yazar', async () => {
    const { fetch, calls } = mockFetch(json(200, { subscriber: (subscriberFor('user_42') as any).subscriber, created: true }), json(200, RESULT));
    const client = configure(fetch);
    await client.logIn('user_42');
    await client.setAttributes({ a: 'b' });
    assert.equal(calls[1]!.url, `${BASE}/sdk/v1/subscribers/user_42/attributes`);
  });

  it('sunucu hatasını MonaryoError olarak, bozuk yanıtı unexpected_response olarak fırlatır', async () => {
    const failing = mockFetch(json(422, { status: 422, code: 'validation_failed', fields: { $email: 'email' }, trace_id: 't1' }));
    const client = configure(failing.fetch, { appUserId: 'user_42' });
    await assert.rejects(client.setEmail('bozuk'), (e: unknown) => isMonaryoError(e) && e.status === 422 && e.fields?.['$email'] === 'email');
    const bad = mockFetch(json(200, { updated: 'x' }));
    const badClient = configure(bad.fetch, { appUserId: 'user_42' });
    await assert.rejects(badClient.setAttributes({ a: 'b' }), (e: unknown) => isMonaryoError(e) && e.code === 'unexpected_response');
  });
});
