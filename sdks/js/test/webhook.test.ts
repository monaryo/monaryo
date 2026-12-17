import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { createHmac } from 'node:crypto';
import { MonaryoWebhookError, verifyWebhook } from '@monaryo/sdk/server';
import type { WebhookEvent } from '@monaryo/sdk/server';
import { fixtureText } from './helpers.ts';

const SECRET = 'whsec_test_5f3c1a';
const BODY = fixtureText('webhook-event.json');

function sign(body: string | Buffer, timestamp: number, secret = SECRET): string {
  const mac = createHmac('sha256', secret);
  mac.update(`${timestamp}.`);
  mac.update(body);
  return `v1=${mac.digest('hex')}`;
}

function headersFor(body: string | Buffer, timestamp = Math.floor(Date.now() / 1000), secret = SECRET) {
  return {
    'content-type': 'application/json',
    'monaryo-event-id': 'evt_01JF8Z3K4M',
    'monaryo-timestamp': String(timestamp),
    'monaryo-signature': sign(body, timestamp, secret),
  };
}

function expectCode(fn: () => unknown, code: MonaryoWebhookError['code']) {
  assert.throws(fn, (e: unknown) => {
    assert.ok(e instanceof MonaryoWebhookError, String(e));
    assert.equal(e.code, code);
    return true;
  });
}

describe('verifyWebhook', () => {
  it('geçerli imzayı doğrular ve tiplenmiş olay döndürür', () => {
    const event: WebhookEvent = verifyWebhook(BODY, headersFor(BODY), SECRET);
    assert.equal(event.id, 'evt_01JF8Z3K4M');
    assert.equal(event.environment, 'production');
    assert.equal(event.type, 'subscriber.updated');
    if (event.type === 'subscriber.updated') {
      assert.equal(event.data.appUserId, 'user_42');
      assert.equal(event.data.reason, 'renewed');
      assert.equal(event.data.store, 'apple');
      assert.equal(event.data.entitlements['premium']?.isActive, true);
    }
  });

  it('Buffer ve Uint8Array gövdeyi kabul eder', () => {
    const buffer = Buffer.from(BODY, 'utf8');
    assert.equal(verifyWebhook(buffer, headersFor(buffer), SECRET).id, 'evt_01JF8Z3K4M');
    const bytes = new Uint8Array(buffer);
    assert.equal(verifyWebhook(bytes, headersFor(buffer), SECRET).id, 'evt_01JF8Z3K4M');
  });

  it('fetch Headers nesnesi ve büyük/küçük harf farkıyla çalışır', () => {
    const plain = headersFor(BODY);
    const upper = Object.fromEntries(Object.entries(plain).map(([k, v]) => [k.toUpperCase(), v]));
    assert.equal(verifyWebhook(BODY, upper, SECRET).type, 'subscriber.updated');
    assert.equal(verifyWebhook(BODY, new Headers(plain), SECRET).type, 'subscriber.updated');
  });

  it('birden çok imzadan biri eşleşirse kabul eder', () => {
    const headers = headersFor(BODY);
    headers['monaryo-signature'] = `v1=${'0'.repeat(64)}, ${headers['monaryo-signature']}`;
    assert.equal(verifyWebhook(BODY, headers, SECRET).id, 'evt_01JF8Z3K4M');
  });

  it('yanlış imzayı reddeder', () => {
    expectCode(() => verifyWebhook(BODY, headersFor(BODY, undefined, 'whsec_other'), SECRET), 'invalid_signature');
  });

  it('değiştirilmiş gövdeyi reddeder', () => {
    const tampered = BODY.replace('"renewed"', '"refunded"');
    expectCode(() => verifyWebhook(tampered, headersFor(BODY), SECRET), 'invalid_signature');
  });

  it('zaman damgası tolerans dışındaysa reddeder (geçmiş ve gelecek)', () => {
    const now = Math.floor(Date.now() / 1000);
    expectCode(() => verifyWebhook(BODY, headersFor(BODY, now - 301), SECRET), 'timestamp_out_of_tolerance');
    expectCode(() => verifyWebhook(BODY, headersFor(BODY, now + 301), SECRET), 'timestamp_out_of_tolerance');
    assert.equal(verifyWebhook(BODY, headersFor(BODY, now - 290), SECRET).id, 'evt_01JF8Z3K4M');
  });

  it('toleranceSeconds seçeneğine uyar', () => {
    const old = Math.floor(Date.now() / 1000) - 120;
    expectCode(() => verifyWebhook(BODY, headersFor(BODY, old), SECRET, { toleranceSeconds: 60 }), 'timestamp_out_of_tolerance');
    assert.ok(verifyWebhook(BODY, headersFor(BODY, old), SECRET, { toleranceSeconds: 180 }));
  });

  it('eksik başlıkları reddeder', () => {
    for (const name of ['monaryo-timestamp', 'monaryo-signature'] as const) {
      const headers: Record<string, string | undefined> = headersFor(BODY);
      delete headers[name];
      expectCode(() => verifyWebhook(BODY, headers, SECRET), 'missing_header');
    }
  });

  it('bozuk başlıkları reddeder', () => {
    const badTimestamp = { ...headersFor(BODY), 'monaryo-timestamp': 'abc' };
    expectCode(() => verifyWebhook(BODY, badTimestamp, SECRET), 'invalid_header');
    const noV1 = { ...headersFor(BODY), 'monaryo-signature': 'v0=deadbeef' };
    expectCode(() => verifyWebhook(BODY, noV1, SECRET), 'invalid_header');
  });

  it('whsec_ ile başlamayan gizli anahtarı reddeder', () => {
    expectCode(() => verifyWebhook(BODY, headersFor(BODY, undefined, 'msk_x'), 'msk_x'), 'invalid_secret');
  });

  it('imzası geçerli ama JSON olmayan ya da şekli bozuk gövdeyi reddeder', () => {
    const notJson = 'not json';
    expectCode(() => verifyWebhook(notJson, headersFor(notJson), SECRET), 'invalid_payload');
    const noId = JSON.stringify({ ...JSON.parse(BODY), id: undefined });
    expectCode(() => verifyWebhook(noId, headersFor(noId), SECRET), 'invalid_payload');
  });

  it('test olayını çözer', () => {
    const body = JSON.stringify({ id: 'evt_test', type: 'test', createdAt: '2026-12-12T09:30:00Z', appId: 'a', environment: 'sandbox', data: {} });
    const event = verifyWebhook(body, headersFor(body), SECRET);
    assert.equal(event.type, 'test');
    assert.equal(event.environment, 'sandbox');
  });

  it('5.1 ayrıntılı türlerini ve yeni nedenleri çözer', () => {
    const base = JSON.parse(BODY);
    const cases: Array<[string, string]> = [
      ['subscriber.initial_purchase', 'initial_purchase'],
      ['subscriber.renewal', 'renewed'],
      ['subscriber.cancellation', 'cancelled'],
      ['subscriber.uncancellation', 'uncancelled'],
      ['subscriber.billing_issue', 'billing_issue'],
      ['subscriber.expiration', 'expired'],
      ['subscriber.product_change', 'product_change'],
      ['subscriber.refund', 'revoked'],
      ['subscriber.transfer', 'transferred'],
      ['subscriber.alias', 'alias'],
      ['subscriber.promotional_grant', 'promotional_granted'],
      ['subscriber.promotional_revoke', 'promotional_revoked'],
      ['subscriber.subscription_extended', 'extended'],
    ];
    for (const [type, reason] of cases) {
      const body = JSON.stringify({ ...base, type, data: { ...base.data, reason } });
      const event = verifyWebhook(body, headersFor(body), SECRET);
      assert.ok(event.type !== 'test');
      assert.equal(event.type, type);
      assert.equal(event.data.reason, reason);
    }
  });

  it('1.4 türlerini, nedenlerini ve işlem özetini çözer', () => {
    const base = JSON.parse(BODY);
    const transaction = {
      transactionId: 'GPA.3345-1234-5678-90123',
      productId: 'premium_annual',
      store: 'google',
      productType: 'subscription',
      periodType: 'normal',
      purchasedAt: '2026-12-01T10:05:00Z',
      expiresAt: '2027-12-01T10:05:00Z',
      priceMicros: 399990000,
      currency: 'TRY',
      country: 'TR',
      offerId: 'winback-2026',
      offerType: 'offer',
      basePlanId: 'annual-base',
      cancelReason: 'customer',
      cancelSurveyReason: 'too_expensive',
      nextProductId: 'premium_monthly',
      priceChange: { status: 'pending', priceMicros: 449990000, currency: 'TRY', effectiveAt: '2027-12-01T10:05:00Z' },
      pausedUntil: '2027-01-15T00:00:00Z',
      recoveredFromBillingIssue: true,
      offerPeriod: 'P1M',
      refundedMicros: 200000000,
      refundPercentage: 50.5,
      refundReason: 'chargeback',
      refundSource: 'customer',
      purchaseType: 'promo_code',
      commitment: { plan: 'installments', totalPayments: 12, remainingPayments: 0 },
      cancellationScheduled: true,
      addOnProductIds: ['sports_addon'],
    };
    const cases: Array<[string, string]> = [
      ['subscriber.paused', 'paused'],
      ['subscriber.price_change', 'price_change'],
      ['subscriber.product_change_scheduled', 'product_change_scheduled'],
      ['subscriber.cancellation_scheduled', 'cancellation_scheduled'],
      ['subscriber.consent_rescinded', 'consent_rescinded'],
    ];
    for (const [type, reason] of cases) {
      const body = JSON.stringify({ ...base, type, data: { ...base.data, store: 'google', reason, transaction } });
      const event = verifyWebhook(body, headersFor(body), SECRET);
      assert.equal(event.type, type);
      // Yeni türler tür düzeyinde de daraltılabilir.
      if (event.type === 'subscriber.paused' || event.type === 'subscriber.price_change' || event.type === 'subscriber.product_change_scheduled' ||
        event.type === 'subscriber.cancellation_scheduled' || event.type === 'subscriber.consent_rescinded') {
        assert.equal(event.data.reason, reason);
        assert.deepEqual(event.data.transaction, transaction);
        assert.equal(event.data.transaction?.priceChange?.status, 'pending');
      } else {
        assert.fail(`beklenmeyen tür: ${event.type}`);
      }
    }
  });

  it('işlem özeti isteğe bağlıdır; tanınmayan alan, değer ve tip olayı reddettirmez', () => {
    const base = JSON.parse(BODY);
    const parse = (transaction: unknown) => {
      const body = JSON.stringify({ ...base, type: 'subscriber.cancellation', data: { ...base.data, reason: 'cancelled', transaction, yeniAlan: { a: 1 } } });
      const event = verifyWebhook(body, headersFor(body), SECRET);
      assert.ok(event.type !== 'test' && event.type !== 'unknown' && !event.type.startsWith('wallet.'));
      return event.data as { transaction?: unknown };
    };
    assert.equal('transaction' in parse(undefined), false);
    assert.equal('transaction' in parse(null), false);
    assert.equal('transaction' in parse('GPA.1'), false);
    assert.deepEqual(parse({}).transaction, {});
    assert.deepEqual(parse({ productId: 'premium_annual' }).transaction, { productId: 'premium_annual' });
    // Sunucunun ileride ekleyeceği değerler ham metin olarak gelir; yeni alan ve yanlış tip yok sayılır.
    assert.deepEqual(
      parse({
        store: 'yeni_magaza',
        cancelReason: 'yeni_neden',
        offerType: 'yeni_teklif',
        priceMicros: '399990000',
        recoveredFromBillingIssue: 'evet',
        expiresAt: null,
        priceChange: { status: 'yeni_durum', priceMicros: 1.5, yeni: true },
        yeniAlan: 1,
      }).transaction,
      { store: 'yeni_magaza', cancelReason: 'yeni_neden', offerType: 'yeni_teklif', priceChange: { status: 'yeni_durum' } },
    );
    assert.deepEqual(parse({ productId: 'p', priceChange: 'pending' }).transaction, { productId: 'p' });
  });

  it('öznitelikleri ve aktarım alanlarını çözer', () => {
    const base = JSON.parse(BODY);
    const body = JSON.stringify({
      ...base,
      type: 'subscriber.transfer',
      data: { ...base.data, reason: 'transferred', attributes: { $email: 'ayse@example.com', favorite_team: 'Fenerbahçe' }, transferredFrom: ['user_1'], transferredTo: ['user_42'] },
    });
    const event = verifyWebhook(body, headersFor(body), SECRET);
    assert.ok(event.type === 'subscriber.transfer');
    assert.deepEqual(event.data.attributes, { $email: 'ayse@example.com', favorite_team: 'Fenerbahçe' });
    assert.deepEqual(event.data.transferredFrom, ['user_1']);
    assert.deepEqual(event.data.transferredTo, ['user_42']);
    assert.equal('entitlementId' in event.data, false);
  });

  it('promosyon alanlarını çözer (ömür boyu promosyonda expiresAt null)', () => {
    const base = JSON.parse(BODY);
    const body = JSON.stringify({
      ...base,
      type: 'subscriber.promotional_grant',
      data: { ...base.data, reason: 'promotional_granted', attributes: {}, entitlementId: 'premium', expiresAt: null },
    });
    const event = verifyWebhook(body, headersFor(body), SECRET);
    assert.ok(event.type === 'subscriber.promotional_grant');
    assert.equal(event.data.entitlementId, 'premium');
    assert.equal(event.data.expiresAt, null);
    assert.deepEqual(event.data.attributes, {});
  });

  it('isteğe bağlı alanlar yoksa eklemez (geriye uyum)', () => {
    const event = verifyWebhook(BODY, headersFor(BODY), SECRET);
    assert.ok(event.type === 'subscriber.updated');
    for (const key of ['attributes', 'transferredFrom', 'transferredTo', 'entitlementId', 'expiresAt']) {
      assert.equal(key in event.data, false, key);
    }
  });

  it('bilinmeyen subscriber.* türünü subscriber.updated biçiminde çözer', () => {
    const base = JSON.parse(BODY);
    const body = JSON.stringify({ ...base, type: 'subscriber.future_thing' });
    const event = verifyWebhook(body, headersFor(body), SECRET);
    assert.ok(event.type === 'subscriber.future_thing');
    assert.equal(event.data.appUserId, 'user_42');
  });

  it('cüzdan olaylarını çözer; shortfall yalnız iadede gelir', () => {
    const base = JSON.parse(BODY);
    const credited = {
      appUserId: 'user_42', currency: 'gems', amount: 100, reason: 'purchase', balance: 350, source: 'store',
      transactionId: '9d1a', store: 'apple', storeTransactionId: '2000000123456789',
    };
    const body = JSON.stringify({ ...base, type: 'wallet.credited', data: credited });
    const event = verifyWebhook(body, headersFor(body), SECRET);
    assert.ok(event.type === 'wallet.credited');
    assert.deepEqual(event.data, { ...credited, reference: null });

    const debitBody = JSON.stringify({ ...base, type: 'wallet.debited', data: { ...credited, amount: -5, reason: 'yeni_neden', source: 'sdk' } });
    const debited = verifyWebhook(debitBody, headersFor(debitBody), SECRET);
    assert.ok(debited.type === 'wallet.debited');
    assert.equal(debited.data.reason, 'yeni_neden');

    // Bakiyesi sıfır olan cüzdanın iadesi: amount 0, transactionId yok.
    const refundBody = JSON.stringify({
      ...base,
      type: 'wallet.refunded',
      data: { appUserId: 'user_42', currency: 'gems', amount: 0, reason: 'refund', balance: 0, source: 'store', shortfall: 100 },
    });
    const refunded = verifyWebhook(refundBody, headersFor(refundBody), SECRET);
    assert.ok(refunded.type === 'wallet.refunded');
    assert.equal(refunded.data.amount, 0);
    assert.equal(refunded.data.transactionId, null);
    assert.equal(refunded.data.shortfall, 100);
  });

  it('bilinmeyen türü reddetmez; ham tür ve veriyle verir', () => {
    const base = JSON.parse(BODY);
    for (const type of ['customer.updated', 'wallet.expired_soon', 'subscriber.']) {
      const body = JSON.stringify({ ...base, type, data: { x: 1 } });
      const event = verifyWebhook(body, headersFor(body), SECRET);
      assert.ok(event.type === 'unknown');
      assert.equal(event.rawType, type);
      assert.deepEqual(event.data, { x: 1 });
      // İmza yine zorunludur.
      expectCode(() => verifyWebhook(body, headersFor(body, undefined, 'whsec_other'), SECRET), 'invalid_signature');
    }
  });

  it('boş türü ve bozuk alanları reddeder', () => {
    const base = JSON.parse(BODY);
    for (const patch of [
      { type: '' },
      { type: 5 },
      { type: 'wallet.credited', data: { appUserId: 'user_42' } },
      { type: 'wallet.credited', data: { appUserId: 'u', currency: 'gems', amount: 1, reason: 'grant', balance: 2 ** 53, source: 'sdk' } },
      { data: { ...base.data, attributes: { a: 1 } } },
      { data: { ...base.data, transferredFrom: 'user_1' } },
      { data: { ...base.data, entitlementId: 5 } },
    ]) {
      const body = JSON.stringify({ ...base, ...patch });
      expectCode(() => verifyWebhook(body, headersFor(body), SECRET), 'invalid_payload');
    }
  });
});
