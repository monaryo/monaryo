import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import {
  MemoryStorage,
  Monaryo,
  buildPaywallModel,
  fillPaywallPlaceholders,
  isMonaryoError,
  isRtlLocale,
  parsePaywallDocument,
  renderPaywall,
  selectPaywallLocale,
} from '@monaryo/sdk';
import type { Offering, PaywallDocument, PaywallEventInput, PaywallPackagePrice } from '@monaryo/sdk';
import { createContainer, type FakeElement } from './dom.ts';
import { fixture, json, mockFetch, offeringsWithPaywall, paywallExample } from './helpers.ts';

const PRICES: Record<string, PaywallPackagePrice> = {
  $annual: { price: '₺399,99', period: 'yıl', pricePerMonth: '₺33,33/ay', trialDays: 7, productName: 'Yıllık' },
  $monthly: { price: '₺49,99', period: 'ay', productName: 'Aylık' },
};

async function loadOfferings(body: unknown = offeringsWithPaywall()) {
  const { fetch } = mockFetch(json(200, body));
  const client = Monaryo.configure({ apiKey: 'mpk_test', appUserId: 'user_42', fetch, storage: new MemoryStorage() });
  return client.getOfferings();
}

async function exampleOffering(document: unknown = paywallExample()): Promise<Offering> {
  return (await loadOfferings(offeringsWithPaywall(document))).current!;
}

function exampleDocument(): PaywallDocument {
  return parsePaywallDocument(paywallExample());
}

function isCode(code: string) {
  return (error: unknown) => isMonaryoError(error) && error.code === code && error.status === 0;
}

describe('paywall: offerings çözümleme', () => {
  it('teklifteki paywall belgesini ve deney bilgisini tip güvenli çözer', async () => {
    const offerings = await loadOfferings();
    assert.deepEqual(offerings.experiment, { id: 'exp_1', variant: 'b' });
    const paywall = offerings.current!.paywall!;
    assert.equal(paywall.id, 'default');
    assert.equal(paywall.version, 3);
    assert.equal(paywall.experimentId, 'exp_1');
    assert.equal(paywall.variant, 'b');
    assert.equal(paywall.documentError, undefined);
    const document = paywall.document!;
    assert.equal(document.schemaVersion, 1);
    assert.equal(document.defaultLocale, 'tr');
    assert.equal(document.closeButton, true);
    assert.equal(document.theme.cornerRadius, 12);
    assert.equal(document.theme.dark.accent, '#6B8BFF');
    assert.deepEqual(
      document.components.map((c) => c.type),
      ['image', 'title', 'subtitle', 'features', 'packages', 'cta', 'legal'],
    );
    const packages = document.components.find((c) => c.type === 'packages');
    assert.deepEqual(packages, {
      type: 'packages',
      packageIds: ['$annual', '$monthly'],
      defaultPackageId: '$annual',
      style: 'list',
      showPricePerMonth: true,
      badges: { $annual: 'badgeBestValue' },
    });
    assert.equal(document.strings['ar']!['title'], 'انتقل إلى بريميوم');
  });

  it('paywall ve deney yoksa alanlar hiç eklenmez (eski davranış)', async () => {
    const offerings = await loadOfferings(fixture('offerings.json'));
    assert.equal('experiment' in offerings, false);
    assert.equal('paywall' in offerings.current!, false);
    assert.equal('paywall' in offerings.all['black_friday']!, false);
  });

  it('isteğe bağlı alanların varsayılanlarını uygular, deney alanları yoksa eklemez', async () => {
    const document = paywallExample();
    delete document.closeButton;
    delete document.theme.cornerRadius;
    const packages = document.components.find((c: any) => c.type === 'packages');
    delete packages.style;
    delete packages.showPricePerMonth;
    delete packages.badges;
    delete document.strings.tr.badgeBestValue;
    delete document.strings.en.badgeBestValue;
    delete document.strings.ar.badgeBestValue;
    const body = offeringsWithPaywall(document);
    delete body.offerings[0].paywall.experimentId;
    delete body.offerings[0].paywall.variant;
    delete body.experiment;
    const offerings = await loadOfferings(body);
    const paywall = offerings.current!.paywall!;
    assert.equal('experimentId' in paywall, false);
    assert.equal('variant' in paywall, false);
    assert.equal(paywall.document!.closeButton, true);
    assert.equal(paywall.document!.theme.cornerRadius, 12);
    const parsed = paywall.document!.components.find((c) => c.type === 'packages')!;
    assert.deepEqual(parsed, {
      type: 'packages',
      packageIds: ['$annual', '$monthly'],
      defaultPackageId: '$annual',
      style: 'list',
      showPricePerMonth: true,
      badges: {},
    });
  });

  it('schemaVersion > 1 ise teklif bozulmaz, paywall unsupported_paywall_schema hatasıyla çizilmez', async () => {
    const document = paywallExample();
    document.schemaVersion = 2;
    const offering = await exampleOffering(document);
    assert.equal(offering.packages.length, 2, 'paketler yine kullanılabilir');
    assert.equal(offering.paywall!.document, null);
    assert.equal(offering.paywall!.documentError!.code, 'unsupported_paywall_schema');
    assert.throws(() => parsePaywallDocument(document), isCode('unsupported_paywall_schema'));
    const { element } = createContainer();
    assert.throws(() => renderPaywall(element, offering), isCode('unsupported_paywall_schema'));
  });

  it('kapsayıcı alanları bozuksa unexpected_response döner', async () => {
    const body = offeringsWithPaywall();
    body.offerings[0].paywall.version = '3';
    await assert.rejects(loadOfferings(body), (e: unknown) => isMonaryoError(e) && e.code === 'unexpected_response');
  });
});

describe('paywall: belge doğrulama', () => {
  const cases: Array<[string, (doc: any) => void]> = [
    ['schemaVersion 0', (doc) => (doc.schemaVersion = 0)],
    ['geçersiz defaultLocale', (doc) => (doc.defaultLocale = 'TR_tr')],
    ['defaultLocale metinleri yok', (doc) => (doc.defaultLocale = 'de')],
    ['zorunlu yasal anahtar eksik', (doc) => delete doc.strings.tr['legal.restore']],
    ['başvurulan anahtar eksik', (doc) => delete doc.strings.tr.f1Body],
    ['diğer yerel ayarda fazladan anahtar', (doc) => (doc.strings.en.extra = 'x')],
    ['izin verilmeyen yer tutucu', (doc) => (doc.strings.tr.cta = '{{amount}} öde')],
    ['başlık 60 karakteri aşıyor', (doc) => (doc.strings.en.title = 'x'.repeat(61))],
    ['geçersiz renk', (doc) => (doc.theme.light.accent = 'red')],
    ['https olmayan bağlantı', (doc) => (doc.components[6].termsUrl = 'http://monaryo.com/terms')],
    ['javascript: görsel adresi', (doc) => (doc.components[0].url = 'javascript:alert(1)')],
    ['kapaksız video', (doc) => doc.components.push({ type: 'video', url: 'https://x', aspectRatio: 1 })],
    ['iki cta', (doc) => doc.components.push({ type: 'cta', textKey: 'cta' })],
    ['title yok', (doc) => (doc.components = doc.components.filter((c: any) => c.type !== 'title'))],
    ['defaultPackageId listede yok', (doc) => (doc.components[4].defaultPackageId = '$weekly')],
    ['rozet listede olmayan pakete', (doc) => (doc.components[4].badges = { $weekly: 'badgeBestValue' })],
    ['restore false', (doc) => (doc.components[6].restore = false)],
    ['spacer aralık dışı', (doc) => doc.components.push({ type: 'spacer', size: 100 })],
    ['bilinmeyen ikon', (doc) => (doc.components[3].items[0].icon = 'rocket')],
  ];
  for (const [name, mutate] of cases) {
    it(`reddeder: ${name}`, () => {
      const document = paywallExample();
      mutate(document);
      assert.throws(() => parsePaywallDocument(document), isCode('invalid_paywall_document'));
    });
  }

  it('örnek belgeyi kabul eder ve bilinmeyen ek alanları yok sayar', () => {
    const document = paywallExample();
    document.futureField = { a: 1 };
    const parsed = parsePaywallDocument(document);
    assert.equal('futureField' in parsed, false);
  });
});

describe('paywall: görüntü modeli', () => {
  it('yerel ayar: tam etiket → dil → defaultLocale', () => {
    const document = exampleDocument();
    assert.equal(selectPaywallLocale(document, 'en-GB'), 'en');
    assert.equal(selectPaywallLocale(document, 'EN_us'), 'en');
    assert.equal(selectPaywallLocale(document, 'ar-EG'), 'ar');
    assert.equal(selectPaywallLocale(document, 'de-DE'), 'tr');
    assert.equal(selectPaywallLocale(document, ['de-DE', 'en-US']), 'en');
    assert.equal(selectPaywallLocale(document), 'tr');
    document.strings['pt-BR'] = { title: 'Seja Premium' };
    document.strings['pt'] = { title: 'Torne-se Premium' };
    assert.equal(selectPaywallLocale(document, 'pt-BR'), 'pt-BR');
    assert.equal(selectPaywallLocale(document, 'pt-PT'), 'pt');
  });

  it('eksik anahtar defaultLocale metninden alınır', () => {
    const model = buildPaywallModel(exampleDocument(), { locale: 'ar' });
    const features = model.components.find((c) => c.type === 'features')!;
    assert.equal(features.type === 'features' && features.items[0]!.title, 'مشاريع غير محدودة');
    // `f1Body` ve `heroAlt` arapçada yok; Türkçe varsayılandan gelir.
    assert.equal(features.type === 'features' && features.items[0]!.body, 'Projelerini sınır olmadan oluştur.');
    const image = model.components.find((c) => c.type === 'image')!;
    assert.equal(image.type === 'image' && image.alt, 'Premium özelliklerini gösteren görsel');
  });

  it('RTL dilleri sağdan sola çizilir', () => {
    for (const locale of ['ar', 'fa', 'he', 'ur', 'ps', 'sd', 'yi', 'dv', 'ug', 'ar-EG', 'fa_IR']) assert.equal(isRtlLocale(locale), true, locale);
    for (const locale of ['tr', 'en', 'arn', 'de-DE']) assert.equal(isRtlLocale(locale), false, locale);
    assert.equal(buildPaywallModel(exampleDocument(), { locale: 'ar-SA' }).dir, 'rtl');
    assert.equal(buildPaywallModel(exampleDocument(), { locale: 'en' }).dir, 'ltr');
    // Belgede farsça yok: seçilen yerel ayar Türkçe olduğu için yön soldan sağa kalır.
    assert.equal(buildPaywallModel(exampleDocument(), { locale: 'fa' }).dir, 'ltr');
  });

  it('palet renk düzenine göre seçilir ve CSS değişkenlerine çevrilir', () => {
    const light = buildPaywallModel(exampleDocument(), { colorScheme: 'light' });
    assert.equal(light.palette.background, '#FFFFFF');
    assert.deepEqual(light.cssVariables, {
      '--monaryo-background': '#FFFFFF',
      '--monaryo-surface': '#F3F5F9',
      '--monaryo-text': '#0B1220',
      '--monaryo-secondary-text': '#5B6474',
      '--monaryo-accent': '#4268EA',
      '--monaryo-on-accent': '#FFFFFF',
      '--monaryo-border': '#D9DEE7',
      '--monaryo-radius': '12px',
    });
    const dark = buildPaywallModel(exampleDocument(), { colorScheme: 'dark' });
    assert.equal(dark.colorScheme, 'dark');
    assert.equal(dark.cssVariables['--monaryo-background'], '#0B1220');
  });

  it('yer tutucuları seçili paketin metinleriyle doldurur, deneme varsa trialTextKey kullanır', () => {
    const annual = buildPaywallModel(exampleDocument(), { prices: PRICES });
    const cta = annual.components.find((c) => c.type === 'cta')!;
    assert.equal(cta.type === 'cta' && cta.text, '7 gün ücretsiz dene');
    const monthly = buildPaywallModel(exampleDocument(), { prices: PRICES, selectedPackageId: '$monthly' });
    const monthlyCta = monthly.components.find((c) => c.type === 'cta')!;
    assert.equal(monthlyCta.type === 'cta' && monthlyCta.text, '₺49,99 / ay ile devam et');
    const packages = monthly.components.find((c) => c.type === 'packages')!;
    assert.ok(packages.type === 'packages');
    assert.deepEqual(packages.packages[0], {
      id: '$annual',
      label: 'Yıllık',
      badge: 'En avantajlı',
      priceText: '₺399,99 / yıl',
      pricePerMonthText: '₺33,33/ay',
      trialDays: 7,
      selected: false,
    });
    assert.equal(packages.packages[1]!.selected, true);
    assert.equal(packages.packages[1]!.pricePerMonthText, null);
  });

  it('fiyat verilmezse yer tutucular ayraçlarıyla birlikte temizce kaldırılır', () => {
    const model = buildPaywallModel(exampleDocument());
    const cta = model.components.find((c) => c.type === 'cta')!;
    assert.equal(cta.type === 'cta' && cta.text, 'ile devam et');
    const packages = model.components.find((c) => c.type === 'packages')!;
    assert.ok(packages.type === 'packages');
    assert.equal(packages.packages[0]!.label, 'annual');
    assert.equal(packages.packages[0]!.priceText, null);
    assert.equal(packages.packages[0]!.pricePerMonthText, null);

    assert.equal(fillPaywallPlaceholders('{{price}} / {{period}} ile devam et', {}), 'ile devam et');
    assert.equal(fillPaywallPlaceholders('Continue for {{price}} / {{period}}', { price: '$9.99' }), 'Continue for $9.99');
    assert.equal(fillPaywallPlaceholders('{{price}} · {{pricePerMonth}} · {{period}}', { price: 'A', period: 'B' }), 'A · B');
    assert.equal(fillPaywallPlaceholders('Sadece {{productName}} ({{pricePerMonth}})', { productName: 'Pro' }), 'Sadece Pro');
    assert.equal(fillPaywallPlaceholders('Metin değişmez', {}), 'Metin değişmez');
  });

  it('teklifte olmayan paket atlanır; hiç paket kalmazsa paywall_no_packages', () => {
    const model = buildPaywallModel(exampleDocument(), { availablePackageIds: ['$monthly'] });
    assert.deepEqual(model.packageIds, ['$monthly']);
    assert.equal(model.selectedPackageId, '$monthly');
    assert.throws(() => buildPaywallModel(exampleDocument(), { availablePackageIds: ['$weekly'] }), isCode('paywall_no_packages'));
  });
});

function texts(root: FakeElement, className: string): string[] {
  return root.byClass(className).map((element) => element.textContent);
}

function tracker() {
  const events: PaywallEventInput[] = [];
  return {
    events,
    monaryo: {
      trackPaywallEvent: async (input: PaywallEventInput) => {
        events.push(input);
        return input;
      },
    },
  };
}

describe('paywall: DOM çizimi', () => {
  it('başlık, özellikler, paketler, CTA ve yasal bağlantıları çizer', async () => {
    const offering = await exampleOffering();
    const { container, element, document } = createContainer();
    const handle = renderPaywall(element, offering, { prices: PRICES, colorScheme: 'light' });
    const root = container.children[0]!;
    assert.equal(root.getAttribute('class'), 'monaryo-paywall');
    assert.equal(root.getAttribute('dir'), 'ltr');
    assert.equal(root.getAttribute('lang'), 'tr');
    assert.equal(root.style.getPropertyValue('--monaryo-accent'), '#4268EA');
    assert.equal(handle.locale, 'tr');

    const title = root.byTag('h2')[0]!;
    assert.equal(title.textContent, "Premium'a geç");
    assert.equal(root.getAttribute('aria-labelledby'), title.getAttribute('id'));
    assert.deepEqual(texts(root, 'monaryo-paywall__subtitle'), ['Tüm özelliklerin kilidini aç, istediğin zaman iptal et.']);
    assert.deepEqual(texts(root, 'monaryo-paywall__feature-title'), ['Sınırsız proje', 'Bulut yedekleme', 'Reklamsız deneyim']);
    assert.deepEqual(texts(root, 'monaryo-paywall__feature-body'), ['Projelerini sınır olmadan oluştur.']);
    for (const icon of root.byClass('monaryo-paywall__feature-icon')) assert.equal(icon.getAttribute('aria-hidden'), 'true');

    const img = root.byTag('img')[0]!;
    assert.equal(img.getAttribute('src'), 'https://cdn.monaryo.com/paywall/hero.png');
    assert.equal(img.getAttribute('alt'), 'Premium özelliklerini gösteren görsel');
    assert.equal(img.hasAttribute('aria-hidden'), false);

    const group = root.byRole('radiogroup')[0]!;
    const radios = group.byRole('radio');
    assert.equal(radios.length, 2);
    assert.deepEqual(radios.map((r) => r.getAttribute('aria-checked')), ['true', 'false']);
    assert.deepEqual(radios.map((r) => r.getAttribute('tabindex')), ['0', '-1']);
    assert.deepEqual(texts(root, 'monaryo-paywall__package-label'), ['Yıllık', 'Aylık']);
    assert.deepEqual(texts(root, 'monaryo-paywall__badge'), ['En avantajlı']);
    assert.deepEqual(texts(root, 'monaryo-paywall__price'), ['₺399,99 / yıl', '₺49,99 / ay']);

    const cta = root.byClass('monaryo-paywall__cta')[0]!;
    assert.equal(cta.tagName, 'BUTTON');
    assert.equal(cta.textContent, '7 gün ücretsiz dene');

    const links = root.byTag('a');
    assert.deepEqual(links.map((a) => a.textContent), ['Kullanım Koşulları', 'Gizlilik Politikası']);
    assert.deepEqual(links.map((a) => a.getAttribute('href')), ['https://monaryo.com/legal/terms', 'https://monaryo.com/legal/privacy']);
    for (const a of links) {
      assert.equal(a.getAttribute('target'), '_blank');
      assert.equal(a.getAttribute('rel'), 'noopener noreferrer');
    }
    const restore = root.byClass('monaryo-paywall__restore')[0]!;
    assert.equal(restore.tagName, 'BUTTON');
    assert.equal(restore.textContent, 'Satın alımları geri yükle');
    assert.ok(texts(root, 'monaryo-paywall__footnote')[0]!.startsWith('Abonelik, dönem bitiminden'));

    const close = root.byClass('monaryo-paywall__close')[0]!;
    assert.equal(close.getAttribute('aria-label'), 'Kapat');
    assert.equal(close.getAttribute('type'), 'button');
    assert.equal(document.activeElement, null, 'çizim odağı çalmaz');
  });

  it('fiyatsız çizimde boş fiyat öğeleri eklenmez', async () => {
    const { container, element } = createContainer();
    renderPaywall(element, await exampleOffering(), { colorScheme: 'light' });
    const root = container.children[0]!;
    assert.equal(root.byClass('monaryo-paywall__price').length, 0);
    assert.equal(root.byClass('monaryo-paywall__price-per-month').length, 0);
    assert.equal(root.byClass('monaryo-paywall__cta')[0]!.textContent, 'ile devam et');
    assert.deepEqual(texts(root, 'monaryo-paywall__package-label'), ['annual', 'monthly']);
  });

  it('metinler HTML olarak yorumlanmaz (XSS yok)', async () => {
    const document = paywallExample();
    document.strings.tr.title = '<img src=x onerror=alert(1)>';
    const { container, element } = createContainer();
    renderPaywall(element, await exampleOffering(document));
    const root = container.children[0]!;
    assert.equal(root.byTag('h2')[0]!.textContent, '<img src=x onerror=alert(1)>');
    assert.equal(root.byTag('img').length, 1, 'yalnız belgedeki görsel var');
  });

  it('altKey yoksa görsel dekoratiftir: alt="" ve aria-hidden', async () => {
    const document = paywallExample();
    delete document.components[0].altKey;
    const { container, element } = createContainer();
    renderPaywall(element, await exampleOffering(document));
    const img = container.children[0]!.byTag('img')[0]!;
    assert.equal(img.getAttribute('alt'), '');
    assert.equal(img.getAttribute('aria-hidden'), 'true');
  });

  it('klavye: ok tuşları, Home/End, Enter/Space ile seçim; CTA metni güncellenir', async () => {
    const { container, element, document } = createContainer();
    const handle = renderPaywall(element, await exampleOffering(), { prices: PRICES });
    const root = container.children[0]!;
    const group = root.byRole('radiogroup')[0]!;
    const radios = group.byRole('radio');
    const cta = root.byClass('monaryo-paywall__cta')[0]!;

    const down = radios[0]!.keydown('ArrowDown');
    assert.equal(down.defaultPrevented, true);
    assert.equal(handle.selectedPackageId, '$monthly');
    assert.deepEqual(radios.map((r) => r.getAttribute('aria-checked')), ['false', 'true']);
    assert.deepEqual(radios.map((r) => r.getAttribute('tabindex')), ['-1', '0']);
    assert.equal(document.activeElement, radios[1]);
    assert.equal(cta.textContent, '₺49,99 / ay ile devam et');

    radios[1]!.keydown('ArrowDown');
    assert.equal(handle.selectedPackageId, '$annual', 'sona gelince başa döner');
    radios[0]!.keydown('ArrowLeft');
    assert.equal(handle.selectedPackageId, '$monthly');
    radios[1]!.keydown('Home');
    assert.equal(handle.selectedPackageId, '$annual');
    radios[0]!.keydown('End');
    assert.equal(handle.selectedPackageId, '$monthly');

    radios[0]!.focus();
    const space = radios[0]!.keydown(' ');
    assert.equal(space.defaultPrevented, true);
    assert.equal(handle.selectedPackageId, '$annual');
    radios[1]!.keydown('Enter');
    assert.equal(handle.selectedPackageId, '$monthly');
    assert.equal(radios[0]!.keydown('a').defaultPrevented, false);

    radios[0]!.click();
    assert.equal(handle.selectedPackageId, '$annual');
    handle.selectPackage('$monthly');
    assert.equal(cta.textContent, '₺49,99 / ay ile devam et');
    assert.throws(() => handle.selectPackage('$weekly'), isCode('validation_failed'));
  });

  it('RTL yerel ayarda dir="rtl" çizer ve yatay ok tuşları ters çalışır', async () => {
    const { container, element } = createContainer({ languages: ['ar-EG'] });
    const handle = renderPaywall(element, await exampleOffering());
    const root = container.children[0]!;
    assert.equal(root.getAttribute('dir'), 'rtl');
    assert.equal(root.getAttribute('lang'), 'ar');
    assert.equal(root.byTag('h2')[0]!.textContent, 'انتقل إلى بريميوم');
    assert.equal(root.byClass('monaryo-paywall__close')[0]!.getAttribute('aria-label'), 'إغلاق');
    const radios = root.byRole('radio');
    radios[0]!.keydown('ArrowLeft');
    assert.equal(handle.selectedPackageId, '$monthly');
    radios[1]!.keydown('ArrowRight');
    assert.equal(handle.selectedPackageId, '$annual');
  });

  it('options.locale tarayıcı dilini geçersiz kılar', async () => {
    const { container, element } = createContainer({ languages: ['ar'] });
    renderPaywall(element, await exampleOffering(), { locale: 'en-US' });
    assert.equal(container.children[0]!.byTag('h2')[0]!.textContent, 'Go Premium');
  });

  it('colorScheme auto: prefers-color-scheme izlenir, destroy dinleyiciyi kaldırır', async () => {
    const { container, element, document } = createContainer({ dark: true });
    const handle = renderPaywall(element, await exampleOffering());
    const root = container.children[0]!;
    assert.equal(root.getAttribute('data-color-scheme'), 'dark');
    assert.equal(root.style.getPropertyValue('--monaryo-background'), '#0B1220');
    document.darkQuery.set(false);
    assert.equal(root.getAttribute('data-color-scheme'), 'light');
    assert.equal(root.style.getPropertyValue('--monaryo-background'), '#FFFFFF');
    assert.equal(document.darkQuery.listenerCount, 1);
    handle.destroy();
    assert.equal(document.darkQuery.listenerCount, 0);
    assert.equal(container.children.length, 0);
    assert.equal(root.listenerCount(), 0);
    handle.destroy();
  });

  it('closeButton false ise kapatma düğmesi çizilmez', async () => {
    const document = paywallExample();
    document.closeButton = false;
    const { container, element } = createContainer();
    renderPaywall(element, await exampleOffering(document));
    assert.equal(container.children[0]!.byClass('monaryo-paywall__close').length, 0);
  });

  it('olaylar: çizimde impression, CTA ile purchase_started + onPurchase, kapatınca close + onClose', async () => {
    const { events, monaryo } = tracker();
    const purchases: string[] = [];
    let restored = 0;
    let closed = 0;
    const { container, element } = createContainer();
    renderPaywall(element, await exampleOffering(), {
      monaryo,
      onPurchase: (id) => purchases.push(id),
      onRestore: () => restored++,
      onClose: () => closed++,
    });
    const root = container.children[0]!;
    assert.deepEqual(events, [
      { type: 'paywall_impression', offeringId: 'default', paywallId: 'default', paywallVersion: 3, locale: 'tr', experimentId: 'exp_1', variant: 'b' },
    ]);
    root.byRole('radio')[1]!.click();
    root.byClass('monaryo-paywall__cta')[0]!.click();
    assert.deepEqual(purchases, ['$monthly']);
    assert.equal(events[1]!.type, 'purchase_started');
    assert.equal(events[1]!.packageId, '$monthly');
    root.byClass('monaryo-paywall__restore')[0]!.click();
    assert.equal(restored, 1);
    root.byClass('monaryo-paywall__close')[0]!.click();
    assert.equal(events[2]!.type, 'paywall_close');
    assert.equal(events[2]!.packageId, undefined);
    assert.equal(closed, 1);
    assert.equal(container.children.length, 1, 'onClose verildiyse kaldırmak uygulamanın işidir');
    root.keydown('Escape');
    assert.equal(closed, 2);
  });

  it('onClose yoksa kapatınca kendini kaldırır; sendEvents false olay göndermez', async () => {
    const { events, monaryo } = tracker();
    const { container, element } = createContainer();
    renderPaywall(element, await exampleOffering(), { monaryo, sendEvents: false });
    container.children[0]!.byClass('monaryo-paywall__close')[0]!.click();
    assert.equal(container.children.length, 0);
    assert.deepEqual(events, []);
  });

  it('geri çağrı hatası çiziciyi durdurmaz', async () => {
    const { container, element } = createContainer();
    const originalError = console.error;
    const logged: unknown[] = [];
    console.error = (...args: unknown[]) => logged.push(args);
    try {
      renderPaywall(element, await exampleOffering(), {
        onPurchase: () => {
          throw new Error('boom');
        },
      });
      container.children[0]!.byClass('monaryo-paywall__cta')[0]!.click();
    } finally {
      console.error = originalError;
    }
    assert.equal(logged.length, 1);
  });

  it('paywall yoksa ya da paket kalmazsa tipli hata fırlatır', async () => {
    const plain = (await loadOfferings(fixture('offerings.json'))).current!;
    const { element } = createContainer();
    assert.throws(() => renderPaywall(element, plain), isCode('paywall_not_found'));
    const offering = await exampleOffering();
    assert.throws(() => renderPaywall(element, { ...offering, packages: [] }), isCode('paywall_no_packages'));
  });
});
