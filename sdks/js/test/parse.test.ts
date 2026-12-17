import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { MemoryStorage, Monaryo } from '@monaryo/sdk';
import type { CustomerInfo, EntitlementInfo, Offerings, Package } from '@monaryo/sdk';
import { fixture, json, mockFetch } from './helpers.ts';

function client(body: unknown) {
  const { fetch } = mockFetch(json(200, body));
  return Monaryo.configure({ apiKey: 'mpk_test', appUserId: 'user_42', fetch, storage: new MemoryStorage() });
}

describe('örnek JSON çözümleme', () => {
  it('sözleşme 3.1 abone yanıtını CustomerInfo olarak çözer', async () => {
    const info: CustomerInfo = await client(fixture('subscriber.json')).getCustomerInfo();
    assert.equal(info.appUserId, 'user_42');
    assert.equal(info.originalAppUserId, '$anon:3f1c2b8e-6a8b-4c1d-9e2f-0a1b2c3d4e5f');
    assert.equal(info.firstSeenAt, '2026-12-01T10:00:00Z');
    assert.equal(info.managementUrl, 'https://apps.apple.com/account/subscriptions');

    const premium: EntitlementInfo = info.entitlements['premium']!;
    assert.deepEqual(premium, {
      identifier: 'premium',
      isActive: true,
      productId: 'com.acme.premium.annual',
      store: 'apple',
      periodType: 'normal',
      purchasedAt: '2026-12-01T10:05:00Z',
      expiresAt: '2027-12-01T10:05:00Z',
      willRenew: true,
      isSandbox: false,
      billingIssueDetectedAt: null,
      unsubscribeDetectedAt: null,
    });
    assert.deepEqual(Object.keys(info.entitlements).sort(), ['premium', 'pro_tools']);
    assert.deepEqual(Object.keys(info.activeEntitlements), ['premium']);
    assert.equal(info.entitlements['pro_tools']!.unsubscribeDetectedAt, '2026-10-15T08:00:00Z');

    assert.equal(info.subscriptions.length, 1);
    assert.equal(info.subscriptions[0]!.status, 'active');
    assert.equal(info.subscriptions[0]!.priceMicros, 59_990_000);
    assert.equal(info.subscriptions[0]!.currency, 'USD');
    assert.deepEqual(info.nonSubscriptions[0], {
      productId: 'com.acme.coins.100',
      store: 'google',
      purchasedAt: '2026-12-03T08:00:00Z',
      transactionId: 'GPA.1234-5678',
      isSandbox: false,
    });
  });

  it('boş haklı yeni aboneyi çözer; eksik nullable alanlar null olur', async () => {
    const info = await client({
      subscriber: {
        appUserId: 'user_42',
        originalAppUserId: 'user_42',
        firstSeenAt: '2026-12-12T09:30:00Z',
        requestedAt: '2026-12-12T09:30:00Z',
        entitlements: {},
        subscriptions: [],
        nonSubscriptions: [],
      },
    }).getCustomerInfo();
    assert.equal(info.managementUrl, null);
    assert.deepEqual(info.entitlements, {});
    assert.deepEqual(info.activeEntitlements, {});
  });

  it('sözleşme 3.4 offerings yanıtını paket ürün kimlikleriyle çözer', async () => {
    const offerings: Offerings = await client(fixture('offerings.json')).getOfferings();
    assert.equal(offerings.currentOfferingId, 'default');
    assert.equal(offerings.current?.identifier, 'default');
    assert.equal(offerings.current?.description, 'Standart teklif');
    assert.deepEqual(Object.keys(offerings.all), ['default', 'black_friday']);

    const annual: Package = offerings.current!.packages[0]!;
    assert.deepEqual(annual, {
      identifier: '$annual',
      packageType: 'annual',
      offeringIdentifier: 'default',
      platformProductIds: { apple: 'com.acme.premium.annual', google: 'premium_annual:annual-base' },
    });
    assert.equal(offerings.current!.packages[1]!.packageType, 'monthly');

    const custom = offerings.all['black_friday']!;
    assert.deepEqual(custom.metadata, { badge: '-%50' });
    assert.equal(custom.packages[0]!.packageType, 'custom');
    assert.equal(custom.packages[0]!.platformProductIds.google, 'lifetime');
  });

  it('currentOfferingId eşleşmezse current null olur', async () => {
    const body = fixture('offerings.json');
    body.currentOfferingId = 'missing';
    const offerings = await client(body).getOfferings();
    assert.equal(offerings.current, null);
  });
});
