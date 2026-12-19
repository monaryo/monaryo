import { describe, it } from 'node:test';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import assert from 'node:assert/strict';
import {
  CUSTOMER_CENTER_STRINGS,
  MemoryStorage,
  Monaryo,
  MonaryoError,
  buildCustomerCenterModel,
  isMonaryoError,
  renderCustomerCenter,
  selectCustomerCenterLocale,
  subscriptionStatusLabel,
} from '@monaryo/sdk';
import type { CustomerCenterClient, CustomerInfo, SubscriptionInfo } from '@monaryo/sdk';
import { createContainer, type FakeElement } from './dom.ts';
import { fixture, json, mockFetch, subscriberFor } from './helpers.ts';

function customerInfo(patch: Partial<CustomerInfo> = {}): CustomerInfo {
  const raw = fixture('subscriber.json').subscriber;
  const entitlements = raw.entitlements;
  const active: Record<string, any> = {};
  for (const [key, value] of Object.entries<any>(entitlements)) if (value.isActive) active[key] = value;
  return { ...raw, activeEntitlements: active, verification: 'verified', ...patch };
}

function subscription(patch: Partial<SubscriptionInfo>): SubscriptionInfo {
  return { ...customerInfo().subscriptions[0]!, ...patch };
}

const UTC = { timeZone: 'UTC' };

describe('Customer Center: görüntü modeli', () => {
  it('yerel ayar: yalnız ilk etiket, bölge eki atılır, eski kodlar eşlenir, bilinmeyen dil en', () => {
    const expected: [string | string[] | undefined, string][] = [
      ['tr-TR', 'tr'], [['TR_tr', 'en'], 'tr'], [['de-DE', 'tr-TR'], 'de'], ['pt-BR', 'pt'], ['zh-Hans-CN', 'zh'], ['zh-TW', 'zh'],
      ['nb-NO', 'nb'], ['no', 'nb'], ['nn-NO', 'nb'], ['iw', 'he'], ['he-IL', 'he'], ['in', 'id'],
      [['sw-KE', 'tr'], 'en'], ['constructor', 'en'], [undefined, 'en'],
    ];
    for (const [tag, locale] of expected) assert.equal(selectCustomerCenterLocale(tag), locale, String(tag));
  });

  it('30 dilin hepsinde aynı anahtarlar, dolu metin ve aynı yer tutucular vardır', () => {
    // Anahtar yolu → metin; iç içe neden ve teklif metinleri de düzleştirilir.
    const flatten = (value: object, prefix = ''): Map<string, string> =>
      new Map(Object.entries(value).flatMap(([key, item]) =>
        typeof item === 'string' ? [[prefix + key, item] as [string, string]] : [...flatten(item as object, `${prefix}${key}.`)]));
    const placeholders = (text: string) => (text.match(/\{\w+\}/g) ?? []).sort();
    const english = flatten(CUSTOMER_CENTER_STRINGS.en);
    assert.equal(Object.keys(CUSTOMER_CENTER_STRINGS).length, 30);
    for (const [locale, strings] of Object.entries(CUSTOMER_CENTER_STRINGS)) {
      const table = flatten(strings);
      assert.deepEqual([...table.keys()].sort(), [...english.keys()].sort(), locale);
      assert.ok(locale === 'en' || strings.cancelSubscription !== CUSTOMER_CENTER_STRINGS.en.cancelSubscription, locale);
      for (const [key, text] of table) {
        // Yalnız İngilizce metnin de boş olduğu alan (mesaj teklifinin gövdesi) boş olabilir.
        assert.equal(text.trim() === '', english.get(key) === '', `${locale}.${key}`);
        assert.deepEqual(placeholders(text), placeholders(english.get(key)!), `${locale}.${key}`);
      }
    }
  });

  it("SDK'ların üretilen metin dosyaları sdks/i18n kaynağıyla günceldir", () => {
    const script = fileURLToPath(new URL('../../i18n/generate.mjs', import.meta.url));
    const result = spawnSync(process.execPath, [script, '--check'], { encoding: 'utf8' });
    assert.equal(result.status, 0, result.stderr);
  });

  it('Arapça ve İbranicede model sağdan sola çizilir; tarih istenen bölgenin biçimindedir', () => {
    const build = (locale: string) => buildCustomerCenterModel({ status: 'loaded', customerInfo: customerInfo() }, { locale, ...UTC });
    assert.equal(build('ar-EG').dir, 'rtl');
    assert.equal(build('iw-IL').dir, 'rtl');
    assert.equal(build('iw-IL').formattingLocale, 'iw-IL');
    assert.equal(build('de-AT').dir, 'ltr');
    assert.equal(build('de-AT').formattingLocale, 'de-AT');
  });

  it('etkin aboneliği durum, yenilenme tarihi, mağaza ve eylemlerle gösterir (tr)', () => {
    const model = buildCustomerCenterModel({ status: 'loaded', customerInfo: customerInfo() }, { locale: 'tr-TR', ...UTC, supportEmail: 'destek@acme.com' });
    assert.equal(model.status, 'loaded');
    assert.equal(model.title, 'Aboneliğim');
    assert.equal(model.message, null);
    assert.deepEqual(model.subscriptions, [
      {
        productId: 'com.acme.premium.annual',
        title: 'com.acme.premium.annual',
        status: 'active',
        statusLabel: 'Etkin',
        dateLabel: `Yenilenme: ${new Intl.DateTimeFormat('tr-TR', { dateStyle: 'medium', timeZone: 'UTC' }).format(new Date('2027-12-01T10:05:00Z'))}`,
        store: 'apple',
        storeLabel: 'App Store',
        badge: null,
      },
    ]);
    assert.deepEqual(model.entitlements, [], 'abonelikle gösterilen hak tekrar listelenmez');
    assert.deepEqual(model.actions.map((a) => a.id), ['manage', 'restore', 'support']);
    assert.equal(model.actions[0]!.url, 'https://apps.apple.com/account/subscriptions');
    assert.equal(model.actions[2]!.url, `mailto:destek@acme.com?subject=${encodeURIComponent('Destek talebi (user_42)')}`);
    assert.equal(model.formattingLocale, 'tr-TR');
  });

  it('İngilizce metinler, bitiş tarihi, Test/Sandbox rozetleri ve abonelik dışı haklar', () => {
    const info = customerInfo({
      managementUrl: 'http://insecure.example',
      subscriptions: [
        subscription({ store: 'test', status: 'in_billing_retry', willRenew: false }),
        subscription({ productId: 'com.acme.old', status: 'expired' }),
        subscription({ productId: 'com.acme.sandbox', isSandbox: true, status: 'paused', expiresAt: null }),
      ],
      activeEntitlements: {
        lifetime: { ...customerInfo().activeEntitlements['premium']!, identifier: 'lifetime', productId: 'com.acme.lifetime', expiresAt: null, store: 'amazon' },
      },
    });
    const model = buildCustomerCenterModel({ status: 'loaded', customerInfo: info }, { locale: ['en-GB'], ...UTC, supportUrl: 'https://acme.com/help' });
    assert.deepEqual(
      model.subscriptions.map((r) => [r.productId, r.statusLabel, r.badge, r.dateLabel?.startsWith('Expires on ') ?? null, r.storeLabel]),
      [
        ['com.acme.premium.annual', 'Billing issue', 'Test', true, 'Test Store'],
        ['com.acme.sandbox', 'Paused', 'Sandbox', null, 'App Store'],
      ],
      'süresi dolmuş abonelik listelenmez',
    );
    assert.deepEqual(model.entitlements, [
      { identifier: 'lifetime', productId: 'com.acme.lifetime', dateLabel: 'No expiration', storeLabel: 'Amazon Appstore', badge: null },
    ]);
    assert.deepEqual(model.actions.map((a) => [a.id, a.url]), [
      ['restore', null],
      ['support', 'https://acme.com/help'],
    ], 'https olmayan managementUrl kullanılmaz');
  });

  it('boş, yükleniyor ve hata durumları; geri yükleme mesajları; metin geçersiz kılma', () => {
    const empty = buildCustomerCenterModel(
      { status: 'loaded', customerInfo: customerInfo({ subscriptions: [], activeEntitlements: {}, managementUrl: null }) },
      { locale: 'tr', strings: { emptyTitle: 'Henüz abonelik yok' } },
    );
    assert.equal(empty.status, 'empty');
    assert.deepEqual(empty.message, { title: 'Henüz abonelik yok', body: CUSTOMER_CENTER_STRINGS.tr.emptyMessage });
    assert.deepEqual(empty.actions.map((a) => a.id), ['restore']);

    const loading = buildCustomerCenterModel({ status: 'loading' }, { locale: 'en', supportEmail: 'help@acme.com' });
    assert.equal(loading.status, 'loading');
    assert.deepEqual(loading.actions, []);

    const error = buildCustomerCenterModel({ status: 'error', error: new Error('x') }, { locale: 'en', supportEmail: 'help@acme.com', appUserId: 'u1' });
    assert.equal(error.status, 'error');
    assert.deepEqual(error.actions.map((a) => a.id), ['retry', 'support']);
    assert.equal(error.actions[1]!.url, `mailto:help@acme.com?subject=${encodeURIComponent('Support request (u1)')}`);

    const restoring = buildCustomerCenterModel({ status: 'loaded', customerInfo: customerInfo() }, { locale: 'tr', restoreState: 'inProgress' });
    const restoreAction = restoring.actions.find((a) => a.id === 'restore')!;
    assert.equal(restoreAction.disabled, true);
    assert.equal(restoreAction.label, 'Satın alımlar geri yükleniyor…');
    assert.deepEqual(restoring.restoreMessage, { text: 'Satın alımlar geri yükleniyor…', tone: 'info' });
    const failed = buildCustomerCenterModel({ status: 'loaded', customerInfo: customerInfo() }, { locale: 'en', restoreState: 'failed' });
    assert.equal(failed.restoreMessage!.tone, 'error');
    const invalidEmail = buildCustomerCenterModel({ status: 'loaded', customerInfo: customerInfo() }, { supportEmail: 'not an email' });
    assert.equal(invalidEmail.actions.some((a) => a.id === 'support'), false);
  });

  it('durum etiketleri ve koyu palet', () => {
    const strings = CUSTOMER_CENTER_STRINGS.tr;
    assert.deepEqual(
      (['active', 'in_grace_period', 'in_billing_retry', 'paused', 'expired', 'revoked'] as const).map((s) => subscriptionStatusLabel(s, strings)),
      ['Etkin', 'Ödeme bekleniyor (ek süre)', 'Ödeme sorunu', 'Duraklatıldı', 'Süresi doldu', 'İptal edildi'],
    );
    const dark = buildCustomerCenterModel({ status: 'loading' }, { colorScheme: 'dark' });
    assert.equal(dark.colorScheme, 'dark');
    assert.equal(dark.cssVariables['--monaryo-cc-background'], '#121318');
  });
});

function deferred<T>() {
  let resolve!: (value: T) => void;
  let reject!: (error: unknown) => void;
  const promise = new Promise<T>((res, rej) => {
    resolve = res;
    reject = rej;
  });
  return { promise, resolve, reject };
}

const settle = () => new Promise((resolve) => setTimeout(resolve, 0));

function fakeClient(responses: Array<() => Promise<CustomerInfo>>) {
  const calls: Array<{ method: string; options?: unknown }> = [];
  let listener: ((info: CustomerInfo) => void) | null = null;
  const client: CustomerCenterClient = {
    getCustomerInfo(options) {
      calls.push({ method: 'getCustomerInfo', options });
      return responses.shift()!();
    },
    restorePurchases() {
      calls.push({ method: 'restorePurchases' });
      return responses.shift()!();
    },
    getAppUserId: async () => 'user_42',
    subscribe(callback) {
      listener = callback;
      return () => {
        listener = null;
      };
    },
  };
  return { client, calls, emit: (info: CustomerInfo) => listener?.(info), hasListener: () => listener !== null };
}

const action = (root: FakeElement, id: string) => root.find((el) => el.getAttribute('data-action') === id);

describe('Customer Center: DOM çizimi', () => {
  it('yükleniyor → liste; erişilebilirlik öznitelikleri ve güvenli bağlantılar', async () => {
    const pending = deferred<CustomerInfo>();
    const { client } = fakeClient([() => pending.promise]);
    const { container, element } = createContainer({ languages: ['tr-TR'] });
    const handle = renderCustomerCenter(element, { monaryo: client, supportEmail: 'destek@acme.com', timeZone: 'UTC' });
    const root = container.children[0]!;
    assert.equal(root.getAttribute('role'), 'region');
    assert.equal(root.getAttribute('aria-busy'), 'true');
    assert.equal(root.getAttribute('data-state'), 'loading');
    assert.equal(root.byRole('status')[0]!.textContent, 'Abonelik bilgileri yükleniyor…');
    assert.equal(root.getAttribute('aria-labelledby'), root.byTag('h2')[0]!.getAttribute('id'));

    pending.resolve(customerInfo());
    await settle();
    assert.equal(root.getAttribute('data-state'), 'loaded');
    assert.equal(root.getAttribute('aria-busy'), 'false');
    assert.equal(root.getAttribute('lang'), 'tr-TR');
    const list = root.byTag('ul')[0]!;
    assert.equal(list.getAttribute('aria-labelledby'), root.byTag('h3')[0]!.getAttribute('id'));
    assert.equal(root.byClass('monaryo-cc__status')[0]!.textContent, 'Etkin');
    const manage = action(root, 'manage')!;
    assert.equal(manage.tagName, 'A');
    assert.equal(manage.getAttribute('href'), 'https://apps.apple.com/account/subscriptions');
    assert.equal(manage.getAttribute('target'), '_blank');
    assert.equal(manage.getAttribute('rel'), 'noopener noreferrer');
    assert.equal(manage.textContent, 'Aboneliği yönet');
    const support = action(root, 'support')!;
    assert.ok(support.getAttribute('href')!.startsWith('mailto:destek@acme.com?subject='));
    assert.equal(support.getAttribute('target'), null);
    assert.equal(action(root, 'refund'), undefined, "web'de iade eylemi yok");
    assert.equal(handle.model.status, 'loaded');
  });

  it('geri yükleme: düğme devre dışı, canlı bölge sonucu bildirir, onRestoreCompleted çağrılır', async () => {
    const restore = deferred<CustomerInfo>();
    const { client, calls } = fakeClient([async () => customerInfo(), () => restore.promise, async () => Promise.reject(new MonaryoError({ code: 'network_error', status: 0 }))]);
    const { container, element } = createContainer({ languages: ['en-US'] });
    const completed: CustomerInfo[] = [];
    renderCustomerCenter(element, { monaryo: client, onRestoreCompleted: (info) => completed.push(info) });
    await settle();
    const root = container.children[0]!;
    action(root, 'restore')!.click();
    const busyButton = action(root, 'restore')!;
    assert.equal(busyButton.hasAttribute('disabled'), true);
    assert.equal(busyButton.getAttribute('aria-disabled'), 'true');
    assert.equal(root.getAttribute('aria-busy'), 'true');
    busyButton.click();
    assert.equal(calls.filter((c) => c.method === 'restorePurchases').length, 1, 'sürerken yeniden tetiklenmez');
    restore.resolve(customerInfo({ subscriptions: [] }));
    await settle();
    const live = root.find((el) => el.getAttribute('aria-live') === 'polite')!;
    assert.equal(live.textContent, 'Your purchases are up to date.');
    assert.equal(live.getAttribute('data-tone'), 'success');
    assert.equal(completed.length, 1);
    action(root, 'restore')!.click();
    await settle();
    assert.equal(live.textContent, 'Couldn’t restore purchases. Please try again.');
    assert.equal(live.getAttribute('data-tone'), 'error');
  });

  it('hata durumu role="alert" ve yeniden dene ile zorla yenileme', async () => {
    const { client, calls } = fakeClient([async () => Promise.reject(new Error('offline')), async () => customerInfo()]);
    const { container, element } = createContainer({ languages: ['tr'] });
    renderCustomerCenter(element, { monaryo: client });
    await settle();
    const root = container.children[0]!;
    assert.equal(root.getAttribute('data-state'), 'error');
    assert.equal(root.byRole('alert')[0]!.textContent, 'Abonelik bilgileri alınamadıBağlantınızı kontrol edip yeniden deneyin.');
    action(root, 'retry')!.click();
    await settle();
    assert.equal(root.getAttribute('data-state'), 'loaded');
    assert.deepEqual(calls.map((c) => c.options), [{}, { forceRefresh: true }]);
  });

  it('tema prefers-color-scheme izler; kapatma düğmesi ve Escape; dinleyici güncellemesi; destroy temizler', async () => {
    const { client, emit, hasListener } = fakeClient([async () => customerInfo()]);
    const { document, container, element } = createContainer({ dark: true, languages: ['en'] });
    let closed = 0;
    const handle = renderCustomerCenter(element, { monaryo: client, onClose: () => closed++ });
    await settle();
    const root = container.children[0]!;
    assert.equal(root.getAttribute('data-color-scheme'), 'dark');
    assert.equal(root.style.getPropertyValue('--monaryo-cc-background'), '#121318');
    document.darkQuery.set(false);
    assert.equal(root.getAttribute('data-color-scheme'), 'light');
    const close = root.byClass('monaryo-cc__close')[0]!;
    assert.equal(close.getAttribute('aria-label'), 'Close');
    close.click();
    root.keydown('Escape');
    assert.equal(closed, 2);
    emit(customerInfo({ subscriptions: [], activeEntitlements: {} }));
    assert.equal(root.getAttribute('data-state'), 'empty');
    handle.destroy();
    handle.destroy();
    assert.equal(container.children.length, 0);
    assert.equal(document.darkQuery.listenerCount, 0);
    assert.equal(hasListener(), false);
    assert.equal(root.listenerCount(), 0);
  });

  it('metinler HTML olarak yorumlanmaz; geçersiz girdide tipli hata', async () => {
    const { client } = fakeClient([async () => customerInfo({ subscriptions: [subscription({ productId: '<img src=x onerror=alert(1)>' })] })]);
    const { container, element } = createContainer();
    renderCustomerCenter(element, { monaryo: client });
    await settle();
    const root = container.children[0]!;
    assert.equal(root.byClass('monaryo-cc__row-title')[0]!.textContent, '<img src=x onerror=alert(1)>');
    assert.equal(root.byTag('img').length, 0);
    assert.throws(() => renderCustomerCenter({} as HTMLElement, { monaryo: client }), (e: unknown) => isMonaryoError(e) && e.code === 'configuration_error');
    assert.throws(() => renderCustomerCenter(element, {} as never), (e: unknown) => isMonaryoError(e) && e.code === 'configuration_error');
  });
});

describe('Customer Center: Monaryo istemcisiyle', () => {
  it('Monaryo örneği istemci olarak kullanılır; geri yükleme sunucudan zorla yeniler', async () => {
    const { fetch, calls } = mockFetch(json(200, subscriberFor('user_42')));
    const monaryo = Monaryo.configure({ apiKey: 'mpk_test', appUserId: 'user_42', fetch, storage: new MemoryStorage(), useTestStore: true });
    const { container, element } = createContainer({ languages: ['tr-TR'] });
    renderCustomerCenter(element, { monaryo });
    await new Promise((resolve) => setTimeout(resolve, 10));
    const root = container.children[0]!;
    assert.equal(root.getAttribute('data-state'), 'loaded');
    action(root, 'restore')!.click();
    await new Promise((resolve) => setTimeout(resolve, 10));
    // Test Store'da geri yükleme ayrıca `restore_completed` olayını gönderir; burada yalnız abone istekleri sayılır.
    assert.equal(calls.filter((call) => call.url.includes('/sdk/v1/subscribers/')).length, 2);
    assert.equal(root.find((el) => el.getAttribute('aria-live') === 'polite')!.textContent, 'Satın alımlarınız güncellendi.');
  });
});

describe('Customer Center: web aboneliği', () => {
  const web = (store: string) =>
    customerInfo({ managementUrl: null, activeEntitlements: {}, subscriptions: [subscription({ store: store as never, productId: 'premium_monthly' })] });

  it('mağaza adı ve yönetim açıklaması seçilen dilde gösterilir', () => {
    for (const locale of ['tr', 'en', 'nl'] as const) {
      for (const store of ['stripe', 'paddle', 'iyzico']) {
        const model = buildCustomerCenterModel({ status: 'loaded', customerInfo: web(store) }, { locale, ...UTC });
        assert.equal(model.subscriptions[0]!.storeLabel, 'Web', store);
        assert.equal(model.webManagementNotice, CUSTOMER_CENTER_STRINGS[locale].webManagementNotice);
        assert.deepEqual(model.actions.map((a) => a.id), ['restore']);
      }
    }
    const unknown = buildCustomerCenterModel({ status: 'loaded', customerInfo: web('mollie') }, UTC);
    assert.equal(unknown.subscriptions[0]!.storeLabel, 'mollie');
    const apple = buildCustomerCenterModel({ status: 'loaded', customerInfo: customerInfo() }, UTC);
    assert.equal(apple.webManagementNotice, null);
  });

  it('getWebManagementUrl verilirse düğme sunucudan alınan https adresine gider; hata canlı bölgede bildirilir', async () => {
    const client: CustomerCenterClient = { getCustomerInfo: async () => web('paddle'), restorePurchases: async () => web('paddle') };
    const { container, document, element } = createContainer();
    const visited: string[] = [];
    (document.defaultView as any).location = { assign: (url: string) => visited.push(url) };
    const urls = ['https://portal.paddle.com/x', 'javascript:alert(1)'];
    renderCustomerCenter(element, { monaryo: client, locale: 'tr', getWebManagementUrl: async () => urls.shift()! });
    const tick = () => new Promise((resolve) => setTimeout(resolve, 5));
    const button = () => container.find((node: FakeElement) => node.getAttribute('data-action') === 'manageWeb')!;
    await tick();
    assert.equal(button().textContent, 'Web aboneliğini yönet');
    assert.equal(container.byClass('monaryo-cc__notice').length, 0);
    button().click();
    await tick();
    assert.deepEqual(visited, ['https://portal.paddle.com/x']);
    button().click();
    await tick();
    assert.equal(visited.length, 1);
    assert.equal(container.byClass('monaryo-cc__live')[0]!.textContent, CUSTOMER_CENTER_STRINGS.tr.manageFailed);
  });
});
