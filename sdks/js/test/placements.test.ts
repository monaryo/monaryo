import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { MemoryStorage, Monaryo, isMonaryoError, renderPlacementPaywall } from '@monaryo/sdk';
import type { PaywallEvent } from '@monaryo/sdk';
import { createContainer } from './dom.ts';
import { json, mockFetch, offeringsWithPaywall, offline, subscriberFor, type RecordedCall } from './helpers.ts';

const placementOf = (call: RecordedCall) => new URL(call.url).searchParams.get('placement');

function respond(call: RecordedCall): Response {
  if (call.url.endsWith('/sdk/v1/events')) return json(200, { accepted: 1, duplicates: 0 });
  if (!call.url.includes('/offerings')) return json(200, { ...(subscriberFor('user_43') as object), created: false });
  const body = offeringsWithPaywall();
  const placement = placementOf(call);
  if (placement === 'empty') return json(200, { currentOfferingId: null, offerings: [] });
  if (placement !== null) {
    body.offerings[0].paywall.id = `pw_${placement}`;
    body.offerings[0].paywall.placement = placement;
  }
  return json(200, body);
}

function configure(fetch: ReturnType<typeof mockFetch>['fetch'], storage = new MemoryStorage()) {
  return Monaryo.configure({ apiKey: 'mpk_test', appUserId: 'user_42', fetch, storage, retryBaseDelayMs: 1 });
}

describe('yerleşimler (placement)', () => {
  it('yerleşim sorguya eklenir ve yerleşim başına önbelleğe alınır', async () => {
    const storage = new MemoryStorage();
    const { fetch, calls } = mockFetch(respond);
    const client = configure(fetch, storage);
    const settings = await client.getOfferings({ placement: 'ayarlar & profil' });
    assert.equal(settings.current!.paywall!.placement, 'ayarlar & profil');
    await client.getOfferings({ placement: 'onboarding' });
    assert.equal((await client.getOfferings()).current!.paywall!.placement, undefined);
    assert.deepEqual(calls.map(placementOf), ['ayarlar & profil', 'onboarding', null]);
    // Taze önbellek yerleşimler arasında paylaşılmaz ama aynı yerleşimde kullanılır.
    await client.getOfferings({ placement: 'onboarding' });
    assert.equal(calls.length, 3);

    const later = configure(mockFetch(offline).fetch, storage);
    const cached = await later.getOfferings({ placement: 'onboarding', forceRefresh: true });
    assert.equal(cached.current!.paywall!.id, 'pw_onboarding');
    await assert.rejects(later.getOfferings({ placement: 'yeni' }), (error) => isMonaryoError(error) && error.code === 'network_error');
  });

  it('kimlik değişince bütün yerleşim önbellekleri silinir, sayıları sınırlıdır', async () => {
    const storage = new MemoryStorage();
    const client = configure(mockFetch(respond).fetch, storage);
    for (let i = 0; i <= 20; i++) await client.getOfferings({ placement: `p${i}` });
    assert.equal(storage.getItem('monaryo.offerings.placement.p0'), null);
    assert.notEqual(storage.getItem('monaryo.offerings.placement.p20'), null);
    await client.logIn('user_43');
    assert.equal(storage.getItem('monaryo.offerings.placement.p20'), null);
    assert.equal(storage.getItem('monaryo.offerings.placements'), null);
  });

  it('boş yerleşim istek gönderilmeden reddedilir', async () => {
    const { fetch, calls } = mockFetch(respond);
    await assert.rejects(configure(fetch).getOfferings({ placement: ' ' }), (error) => isMonaryoError(error) && error.code === 'validation_failed');
    assert.equal(calls.length, 0);
  });

  it('renderPlacementPaywall yerleşimin paywall\'unu çizer ve olayda yerleşimi bildirir', async () => {
    const { fetch, calls } = mockFetch(respond);
    const client = configure(fetch);
    const { element } = createContainer();
    const handle = await renderPlacementPaywall(element, 'onboarding', { monaryo: client });
    await new Promise((resolve) => setTimeout(resolve, 10));
    handle.destroy();
    const sent = calls.filter((call) => call.url.endsWith('/events')).flatMap((call) => (call.body as { events: PaywallEvent[] }).events);
    assert.equal(sent[0]!.placement, 'onboarding');
    assert.equal(sent[0]!.paywallId, 'pw_onboarding');
    await assert.rejects(renderPlacementPaywall(element, 'empty', { monaryo: client }), (error) => isMonaryoError(error) && error.code === 'paywall_not_found');
  });
});
