import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { MonaryoServer, MonaryoError, isMonaryoError } from '@monaryo/sdk/server';
import { json, mockFetch, subscriberFor } from './helpers.ts';

const SECRET = 'msk_test_secret';
const BASE = 'http://localhost:8080';

describe('anahtar doğrulama (sunucu)', () => {
  it('mpk_ anahtarını reddeder', () => {
    assert.throws(
      () => new MonaryoServer({ secretKey: 'mpk_public' }),
      (e: unknown) => isMonaryoError(e) && e.code === 'public_key_not_allowed',
    );
  });

  it('boş ya da msk_ ile başlamayan anahtarı reddeder', () => {
    for (const secretKey of ['', 'sk_live_x', 'whsec_x']) {
      assert.throws(() => new MonaryoServer({ secretKey }), (e: unknown) => e instanceof MonaryoError && e.code === 'invalid_api_key');
    }
  });

  it('msk_ anahtarıyla oluşturulur', () => {
    const { fetch } = mockFetch(json(200, {}));
    assert.ok(new MonaryoServer({ secretKey: SECRET, fetch }));
  });
});

describe('getSubscriber', () => {
  it('aboneyi döndürür; platform başlığı server', async () => {
    const { fetch, calls } = mockFetch(json(200, subscriberFor('$anon:3f1c2b8e-6a8b-4c1d-9e2f-0a1b2c3d4e5f')));
    const server = new MonaryoServer({ secretKey: SECRET, baseUrl: `${BASE}/`, fetch });
    const info = await server.getSubscriber('$anon:3f1c2b8e-6a8b-4c1d-9e2f-0a1b2c3d4e5f');
    assert.equal(info?.entitlements['premium']?.isActive, true);
    const call = calls[0]!;
    assert.equal(call.url, `${BASE}/sdk/v1/subscribers/%24anon%3A3f1c2b8e-6a8b-4c1d-9e2f-0a1b2c3d4e5f`);
    assert.equal(call.headers['authorization'], `Bearer ${SECRET}`);
    assert.equal(call.headers['x-monaryo-sdk'], 'js/1.4.2');
    assert.equal(call.headers['x-monaryo-platform'], 'server');
  });

  it('404 subscriber_not_found yanıtında null döner', async () => {
    const { fetch } = mockFetch(json(404, { status: 404, code: 'subscriber_not_found', title: 'Not Found', trace_id: 'abc' }));
    const server = new MonaryoServer({ secretKey: SECRET, fetch });
    assert.equal(await server.getSubscriber('nobody'), null);
  });

  it('diğer hataları MonaryoError olarak fırlatır', async () => {
    const { fetch } = mockFetch(json(403, { status: 403, code: 'secret_key_required', trace_id: 'tr-1' }));
    const server = new MonaryoServer({ secretKey: SECRET, fetch });
    await assert.rejects(server.getSubscriber('user_42'), (e: unknown) => {
      assert.ok(isMonaryoError(e));
      assert.equal(e.code, 'secret_key_required');
      assert.equal(e.status, 403);
      assert.equal(e.traceId, 'tr-1');
      return true;
    });
  });

  it('429 yanıtında yeniden dener (en çok 3 deneme)', async () => {
    const ok = mockFetch(json(429, { status: 429, code: 'rate_limited' }), json(200, subscriberFor('user_42')));
    const server = new MonaryoServer({ secretKey: SECRET, fetch: ok.fetch, retryBaseDelayMs: 1 });
    assert.equal((await server.getSubscriber('user_42'))?.appUserId, 'user_42');
    assert.equal(ok.calls.length, 2);

    const fail = mockFetch(() => json(502, { status: 502, code: 'http_error' }));
    const failing = new MonaryoServer({ secretKey: SECRET, fetch: fail.fetch, retryBaseDelayMs: 1 });
    await assert.rejects(failing.getSubscriber('user_42'));
    assert.equal(fail.calls.length, 3);
  });

  it('geçersiz appUserId reddedilir', async () => {
    const { fetch } = mockFetch(json(200, {}));
    const server = new MonaryoServer({ secretKey: SECRET, fetch });
    await assert.rejects(server.getSubscriber(''), (e: unknown) => isMonaryoError(e) && e.code === 'invalid_app_user_id');
  });
});

describe('setAttributes (sunucu)', () => {
  it('aynı uca gizli anahtarla gövdeyi gönderir ve sonucu döndürür', async () => {
    const { fetch, calls } = mockFetch(json(200, { updated: 1, deleted: 1, ignored: ['$ip'] }));
    const server = new MonaryoServer({ secretKey: SECRET, baseUrl: BASE, fetch });
    const result = await server.setAttributes('user:42', { $email: 'ayse@example.com', plan_hint: null });
    assert.deepEqual(result, { updated: 1, deleted: 1, ignored: ['$ip'] });
    const call = calls[0]!;
    assert.equal(call.method, 'POST');
    assert.equal(call.url, `${BASE}/sdk/v1/subscribers/user%3A42/attributes`);
    assert.deepEqual(call.body, { attributes: { $email: 'ayse@example.com', plan_hint: null } });
    assert.equal(call.headers['authorization'], `Bearer ${SECRET}`);
    assert.equal(call.headers['x-monaryo-platform'], 'server');
  });

  it('geçersiz anahtarları ve appUserId değerini istek göndermeden reddeder', async () => {
    const { fetch, calls } = mockFetch(json(200, {}));
    const server = new MonaryoServer({ secretKey: SECRET, fetch });
    await assert.rejects(server.setAttributes('user_42', { $ip: '1.2.3.4' }), (e: unknown) => isMonaryoError(e) && e.code === 'validation_failed');
    await assert.rejects(server.setAttributes('user_42', { '-x': 'y' }), (e: unknown) => isMonaryoError(e) && e.code === 'validation_failed');
    await assert.rejects(server.setAttributes('', { a: 'b' }), (e: unknown) => isMonaryoError(e) && e.code === 'invalid_app_user_id');
    assert.equal(calls.length, 0);
  });
});
