import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import {
  CUSTOMER_CENTER_STRINGS,
  CustomerCenterFlowSession,
  MemoryStorage,
  Monaryo,
  buildCustomerCenterModel,
  customerCenterTarget,
  isMonaryoError,
  parseCustomerCenterConfig,
  renderCustomerCenter,
} from '@monaryo/sdk';
import type { CustomerCenterClient, CustomerCenterEventInput, CustomerInfo } from '@monaryo/sdk';
import { createContainer, type FakeElement } from './dom.ts';
import { fixture, json, mockFetch, subscriberFor } from './helpers.ts';

const SESSION = '3a0c1f9e-0000-4000-8000-000000000001';
const CONFIG = {
  version: 2,
  cancel: {
    survey: true,
    title: null,
    defaultOfferId: null,
    gelecekAlani: {},
    reasons: [
      { id: 'too_expensive', title: 'Pahalı', freeText: false, offerId: 'indirim' },
      { id: 'technical_issues', title: null, freeText: true, offerId: 'destek' },
      { id: 'temporary', title: null, freeText: false, offerId: 'ara' },
    ],
  },
  refund: { survey: false, title: null, reasons: [], defaultOfferId: 'erisim' },
  offers: [
    { id: 'indirim', type: 'promotional', title: null, message: null, buttonTitle: null, productId: 'p', offerIdentifier: 'kal50' },
    { id: 'destek', type: 'support', title: null, message: null, buttonTitle: null },
    { id: 'ara', type: 'pause', url: 'https://play.google.com/store/account/subscriptions?sku=p' },
    { id: 'erisim', type: 'promotional_access', entitlementId: 'premium', duration: 'P7D' },
    { type: 'message' },
  ],
  support: { email: 'destek@example.com', url: null },
};
const config = parseCustomerCenterConfig(CONFIG);

function customerInfo(patch: Partial<CustomerInfo> = {}): CustomerInfo {
  const raw = fixture('subscriber.json').subscriber;
  return { ...raw, activeEntitlements: {}, verification: 'verified', ...patch };
}
const target = customerCenterTarget(customerInfo())!;

function sessionOf(kind: 'cancel' | 'refund' = 'cancel', patch: Partial<Parameters<typeof CustomerCenterFlowSession.start>[0]> = {}) {
  const events: CustomerCenterEventInput[] = [];
  const session = CustomerCenterFlowSession.start({ kind, target, sessionId: SESSION, config, onEvent: (event) => events.push(event), ...patch })!;
  return { session, events, types: () => events.map((event) => event.type) };
}

describe('Customer Center akışı: adımlar', () => {
  it('web’de uygulanamayan mağaza teklifi gösterilmeden atlanır; nedeni olan yanıt bildirilir', () => {
    const { session, events, types } = sessionOf();
    assert.deepEqual(session.step, { type: 'survey' });
    session.answer('yok');
    session.answer('too_expensive', 'gönderilmez');
    assert.deepEqual(session.step, { type: 'store' });
    assert.deepEqual(types(), ['cancel_flow_started', 'cancel_survey_answered', 'cancel_flow_continued']);
    assert.equal(events[1]!.comment, undefined);
    assert.equal(events[2]!.reasonId, 'too_expensive');
    assert.equal(sessionOf('cancel', { offerTypes: ['promotional'] }).session.flow.reasons.length, 3);
  });

  it('her adımda mağazaya geçilir; teklif ret ve kabulü bir kez yazılır', () => {
    const skipped = sessionOf();
    skipped.session.skip();
    assert.deepEqual(skipped.types(), ['cancel_flow_started', 'cancel_flow_continued']);

    const declined = sessionOf();
    declined.session.answer('temporary');
    declined.session.skip();
    declined.session.skip();
    assert.deepEqual(declined.types().slice(2), ['cancel_offer_shown', 'cancel_offer_declined', 'cancel_flow_continued']);

    const accepted = sessionOf('refund');
    accepted.session.accept();
    accepted.session.accept();
    accepted.session.skip();
    assert.deepEqual(accepted.types(), ['refund_flow_started', 'refund_offer_shown', 'refund_offer_accepted', 'refund_flow_continued']);
  });

  it('açıklama 500 kod noktasıyla sınırlanır; kapalı akış başlamaz; bozuk kayıt atlanır', () => {
    const { session, events } = sessionOf();
    session.answer('technical_issues', ' ' + '😀'.repeat(600));
    assert.equal([...events[1]!.comment!].length, 500);
    assert.equal(CustomerCenterFlowSession.start({ kind: 'refund', target, sessionId: SESSION, config: { ...config, refund: null }, onEvent: () => {} }), null);
    assert.equal(config.offers.length, 4);
    assert.throws(() => parseCustomerCenterConfig(null));
  });

  it('hazır metinler her neden ve web teklifi için iki dilde vardır', () => {
    const { tr, en } = CUSTOMER_CENTER_STRINGS;
    assert.deepEqual(Object.keys(tr.flowReasons), Object.keys(en.flowReasons));
    assert.deepEqual(Object.keys(tr.flowOffers), Object.keys(en.flowOffers));
    for (const strings of [tr, en]) {
      assert.ok(Object.values(strings.flowReasons).every((value) => value !== ''));
      assert.ok(Object.values(strings.flowOffers).every((offer) => offer.title !== ''));
    }
  });
});

describe('Customer Center akışı: model ve istemci', () => {
  it('iptal ve iade eylemleri yalnız konsolda açıksa görünür', () => {
    const state = { status: 'loaded', customerInfo: customerInfo() } as const;
    const ids = (centerConfig: typeof config | null) => buildCustomerCenterModel(state, { centerConfig }).actions.map((action) => action.id);
    assert.deepEqual(ids(null), ['manage', 'restore']);
    assert.deepEqual(ids(config), ['manage', 'cancel', 'restore', 'refund']);
    assert.deepEqual(ids({ ...config, cancel: null, refund: null }), ['manage', 'restore']);
    const ended = customerInfo();
    ended.subscriptions = ended.subscriptions.map((sub) => ({ ...sub, willRenew: false }));
    assert.ok(!buildCustomerCenterModel({ status: 'loaded', customerInfo: ended }, { centerConfig: config }).actions.some((a) => a.id === 'cancel'));
    const web = customerInfo({ managementUrl: null });
    web.subscriptions = web.subscriptions.map((sub) => ({ ...sub, store: 'stripe' }));
    const webIds = (canManageWebSubscription: boolean) =>
      buildCustomerCenterModel({ status: 'loaded', customerInfo: web }, { centerConfig: config, canManageWebSubscription }).actions.map((a) => a.id);
    assert.deepEqual(webIds(false), ['restore']);
    assert.deepEqual(webIds(true), ['manageWeb', 'cancel', 'restore']);
  });

  it('istekler ve olaylar sözleşmedeki alanlarla gider; geçersiz olay reddedilir', async () => {
    const { fetch, calls } = mockFetch(
      json(200, CONFIG),
      json(200, { accepted: 1, duplicates: 0 }),
      json(200, { grant: {} }),
      json(200, subscriberFor('user_42')),
    );
    const monaryo = Monaryo.configure({ apiKey: 'mpk_test', appUserId: 'user_42', fetch, storage: new MemoryStorage() });
    assert.deepEqual(await monaryo.getCustomerCenterConfig({ target, sessionId: SESSION, locale: 'tr-TR' }), config);
    const url = new URL(calls[0]!.url);
    assert.equal(url.pathname, '/sdk/v1/customer-center');
    assert.deepEqual(Object.fromEntries(url.searchParams), { appUserId: 'user_42', store: target.store, productId: target.productId, sessionId: SESSION, locale: 'tr-TR' });
    const base = { sessionId: SESSION, ...target };
    await monaryo.trackCustomerCenterEvent({ type: 'cancel_survey_answered', ...base, reasonId: 'other', comment: 'Not' });
    await monaryo.flushPaywallEvents();
    const sent = (calls[1]!.body as any).events[0];
    assert.deepEqual(Object.keys(sent).sort(), ['appUserId', 'comment', 'id', 'occurredAt', 'productId', 'reasonId', 'sessionId', 'store', 'type']);
    await monaryo.claimCustomerCenterAccess({ target, sessionId: SESSION, offerId: 'erisim' });
    assert.deepEqual((calls[2]!.body as any), { appUserId: 'user_42', sessionId: SESSION, offerId: 'erisim', ...target });
    for (const bad of [
      { type: 'cancel_survey_answered', ...base },
      { type: 'cancel_offer_shown', ...base },
      { type: 'cancel_flow_started', ...base, comment: 'x' },
      { type: 'cancel_flow_started', ...base, offerId: 'x' },
      { type: 'cancel_bilinmeyen', ...base },
    ]) {
      await assert.rejects(monaryo.trackCustomerCenterEvent(bad as never), (e: unknown) => isMonaryoError(e) && e.code === 'validation_failed');
    }
  });
});

describe('Customer Center akışı: çizici', () => {
  const tick = () => new Promise((resolve) => setTimeout(resolve, 5));
  async function open(patch: Partial<CustomerCenterClient> = {}) {
    const events: string[] = [];
    const client: CustomerCenterClient = {
      getCustomerInfo: async () => customerInfo(),
      restorePurchases: async () => customerInfo(),
      getAppUserId: async () => 'user_42',
      getCustomerCenterConfig: async () => config,
      trackCustomerCenterEvent: async (event) => void events.push(event.type),
      claimCustomerCenterAccess: async () => customerInfo(),
      ...patch,
    };
    const { container, document, element } = createContainer({ languages: ['tr-TR'] });
    const visited: string[] = [];
    (document.defaultView as any).location = { assign: (url: string) => visited.push(url) };
    renderCustomerCenter(element, { monaryo: client });
    await tick();
    const button = (key: string) => container.find((node: FakeElement) => node.getAttribute('data-action') === key);
    return { container, document, visited, events, button };
  }

  it('anket → açıklama → destek teklifi → destek adresi', async () => {
    const { container, document, visited, events, button } = await open();
    button('cancel')!.click();
    assert.equal(container.byClass('monaryo-cc__flow-title')[0]!.textContent, 'Neden iptal etmek istiyorsunuz?');
    assert.equal(document.activeElement, container.byClass('monaryo-cc__flow-title')[0]);
    assert.ok(button('flowContinue') && button('flowBack'));
    button('reason:technical_issues')!.click();
    assert.equal(button('reason:technical_issues')!.getAttribute('aria-pressed'), 'true');
    assert.equal(container.byTag('textarea').length, 1);
    button('flowNext')!.click();
    assert.equal(container.byClass('monaryo-cc__flow-title')[0]!.textContent, 'Yardımcı olabiliriz');
    button('acceptOffer')!.click();
    assert.ok(visited[0]!.startsWith('mailto:destek@example.com?subject='));
    assert.deepEqual(events, ['cancel_flow_started', 'cancel_survey_answered', 'cancel_offer_shown', 'cancel_offer_accepted']);
    assert.ok(button('cancel'));
  });

  it('teklif geçilince mağaza açılır; geri dönmek listeyi gösterir', async () => {
    const { visited, button } = await open();
    button('cancel')!.click();
    button('flowBack')!.click();
    assert.ok(button('manage'));
    assert.equal(visited.length, 0);
    await tick();
    button('cancel')!.click();
    button('reason:temporary')!.click();
    assert.ok(button('acceptOffer'));
    button('flowContinue')!.click();
    assert.deepEqual(visited, [customerInfo().managementUrl]);
  });

  it('iade akışı süreli erişim verir; başarısız istekte kullanıcı adımda kalır ve devam edebilir', async () => {
    let fail = true;
    const { container, visited, button } = await open({
      claimCustomerCenterAccess: async () => {
        if (fail) throw new Error('403');
        return customerInfo();
      },
    });
    const live = () => container.find((el: FakeElement) => el.getAttribute('aria-live') === 'polite')!;
    button('refund')!.click();
    button('acceptOffer')!.click();
    assert.equal(button('acceptOffer')!.hasAttribute('disabled'), true);
    await tick();
    assert.equal(live().getAttribute('data-tone'), 'error');
    fail = false;
    button('acceptOffer')!.click();
    await tick();
    assert.equal(live().textContent, CUSTOMER_CENTER_STRINGS.tr.flowAccessGranted);
    button('refund')!.click();
    button('flowContinue')!.click();
    assert.equal(visited[0], 'https://reportaproblem.apple.com/');
  });

  it('ayar okunamazsa ekran eskisi gibi kalır; akışı tanımayan istemci bozulmaz', async () => {
    const failed = await open({ getCustomerCenterConfig: async () => Promise.reject(new Error('500')) });
    assert.ok(failed.button('manage') && !failed.button('cancel') && !failed.button('refund'));
    const old = await open({ getCustomerCenterConfig: undefined as never, trackCustomerCenterEvent: undefined as never });
    assert.ok(old.button('manage') && !old.button('cancel'));
    // İlk okumadan sonra hizmet kesilirse kullanıcı beklemeden mağazaya gider.
    let calls = 0;
    const later = await open({ getCustomerCenterConfig: async () => (calls++ === 0 ? config : Promise.reject(new Error('503'))) });
    later.button('cancel')!.click();
    later.button('flowBack')!.click();
    await tick();
    later.button('cancel')!.click();
    await tick();
    assert.deepEqual(later.visited, [customerInfo().managementUrl]);
    assert.deepEqual(later.events, ['cancel_flow_started']);
  });
});
