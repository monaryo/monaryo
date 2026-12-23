import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { afterEach, beforeEach, describe, it, mock } from 'node:test';
import { buildPaywallModel, fillPaywallPlaceholders, parsePaywallDocument, renderPaywall } from '../dist/esm/index.js';
import type { Offering, PaywallEventInput, PaywallPackagePrice, RenderPaywallOptions } from '../dist/esm/index.js';
import { parseOfferingsResponse } from '../dist/esm/parse.js';
import { markExitSurveyShown, shouldShowExitSurvey } from '../dist/esm/paywall-blocks.js';
import { PAYWALL_SDK_STRINGS, paywallSdkStrings } from '../dist/esm/paywall-sdk-strings.js';
import { createContainer, type FakeElement } from './dom.ts';

/* eslint-disable @typescript-eslint/no-explicit-any */

const NOW = Date.parse('2026-06-01T12:00:00Z');
const PRICES: Record<string, PaywallPackagePrice> = {
  $annual: { price: '₺399,99', period: 'yıl', trialDays: 7, productName: 'Yıllık' },
  $monthly: { price: '₺49,99', period: 'ay', productName: 'Aylık' },
};

// Çizilen sayaç ve karusel gerçek zamanlayıcıyla açık kalmasın diye bütün testler sahte saatle çalışır.
beforeEach(() => mock.timers.enable({ apis: ['setInterval', 'Date'], now: NOW }));
afterEach(() => mock.timers.reset());

const stored = new Map<string, string>();
(globalThis as any).localStorage = {
  getItem: (key: string) => stored.get(key) ?? null,
  setItem: (key: string, value: string) => void stored.set(key, value),
  removeItem: (key: string) => void stored.delete(key),
};

function blocks(): any {
  return JSON.parse(readFileSync(new URL('../../../contracts/examples/paywall-v1.blocks.example.json', import.meta.url), 'utf8'));
}

/** Çıkış teklifi testleri anketten bağımsız olsun diye anketsiz belge. */
function withoutSurvey(): any {
  const doc = blocks();
  delete doc.exitSurvey;
  return doc;
}

function offeringsWith(document: any, paywall: any = {}): Offering {
  const pkg = (identifier: string) => ({ identifier, platformProductIds: {}, products: {} });
  return parseOfferingsResponse({
    currentOfferingId: 'promo',
    offerings: [
      { identifier: 'promo', description: '', packages: [pkg('$annual'), pkg('$monthly')], paywall: { id: 'p1', version: 4, document, ...paywall } },
      { identifier: 'standard', description: '', packages: [pkg('$annual'), pkg('$monthly')] },
      { identifier: 'winback', description: '', packages: [pkg('$monthly')] },
    ],
  }).current!;
}

let paywallCounter = 0;
/** Sayaç ve çıkış teklifi kaydı paywall kimliğiyle tutulur; testler birbirini etkilemesin diye kimlik her seferinde değişir. */
function setup(document: any = blocks(), options: RenderPaywallOptions = {}, paywall: any = {}) {
  const id = paywall.id ?? `p${++paywallCounter}`;
  const offering = offeringsWith(document, { ...paywall, id });
  const events: PaywallEventInput[] = [];
  const dom = createContainer({ languages: ['tr-TR'] });
  const draw = () =>
    renderPaywall(dom.element, offering, {
      prices: PRICES,
      monaryo: { trackPaywallEvent: async (input: PaywallEventInput) => void events.push(input) },
      ...options,
    });
  return { ...dom, id, offering, events, draw };
}

const visibleText = (container: FakeElement, className: string) =>
  container.byClass(className).filter((node) => !node.hasAttribute('hidden')).map((node) => node.textContent);

describe('paywall: yeni bileşenlerin çözümlenmesi', () => {
  it('sözleşme örneğini çözer ve teklifleri bağlar', () => {
    const offering = offeringsWith(blocks(), { exitOffer: { offeringId: 'winback', frequency: { type: 'days', days: 7 } } });
    const paywall = offering.paywall!;
    assert.equal(paywall.documentError, undefined);
    assert.equal(paywall.document!.components.length, 13);
    assert.deepEqual(Object.keys(paywall.linkedOfferings!), ['standard']);
    assert.equal(paywall.exitOffer!.offering.identifier, 'winback');
    assert.equal(paywall.exitOffer!.offering.paywall!.id, 'p1');
    assert.doesNotThrow(() => JSON.stringify(offering), 'nesne ağacında döngü yok');
  });

  it('olmayan teklife ya da tanınmayan sıklığa bağlı çıkış teklifini yok sayar', () => {
    for (const exitOffer of [
      { offeringId: 'yok', frequency: { type: 'session' } },
      { offeringId: 'winback', frequency: { type: 'always' } },
    ]) {
      assert.equal(offeringsWith(blocks(), { exitOffer }).paywall!.exitOffer, undefined);
    }
  });

  it('tanımadığı bileşeni atlar, tanımadığı koşulu sağlanmamış sayar', () => {
    const doc = blocks();
    doc.components.push({ type: 'hologram', depth: 3 });
    doc.components[7].visibleWhen = { conditions: [{ field: 'mood', operator: 'not_in', values: ['x'] }] };
    const parsed = parsePaywallDocument(doc);
    assert.equal(parsed.components.length, 13);
    const drawn = buildPaywallModel(parsed, { locale: 'tr', prices: PRICES }).components;
    assert.ok(!drawn.some((c) => c.type === 'text' && c.text.startsWith('Deneme bitmeden')));
  });
});

describe('paywall: özel değişkenler', () => {
  it('uygulamanın değerini yazar, yoksa varsayılanı kullanır', () => {
    const doc = parsePaywallDocument(blocks());
    const title = (variables?: Record<string, string | number>) =>
      (buildPaywallModel(doc, { locale: 'en', variables }).components.find((c) => c.type === 'title') as any).text;
    assert.equal(title(), 'Hello, go Premium');
    assert.equal(title({ firstName: 'Ada' }), 'Ada, go Premium');
    assert.equal(title({ firstName: 7 }), '7, go Premium');
    assert.equal(title({ firstName: '   ' }), 'Hello, go Premium');
  });

  it('değerdeki yer tutucuyu ve yön karakterlerini etkisiz bırakır, HTML yorumlamaz', () => {
    const rtlOverride = String.fromCharCode(0x202e);
    const { container, draw } = setup(blocks(), { variables: { firstName: `<b>{{price}}</b>${rtlOverride}x\n` } });
    draw();
    assert.equal(container.byClass('monaryo-paywall__title')[0]!.textContent, "<b>{{price}}</b> x, Premium'a geç");
    assert.equal(container.byTag('b').length, 0);
  });

  it('tanımlanmamış değişkeni doldurmaz', () => {
    assert.equal(fillPaywallPlaceholders('{{custom.toString}}', {}, {}), '{{custom.toString}}');
  });
});

describe('paywall: koşullu görünürlük', () => {
  const notes = (options: Parameters<typeof buildPaywallModel>[1]) =>
    buildPaywallModel(parsePaywallDocument(blocks()), { prices: PRICES, ...options })
      .components.filter((c) => c.type === 'text')
      .map((c: any) => c.text.split(' ')[0]);

  it('deneme, sekme, ülke, dil ve değişkene göre bileşen gösterir', () => {
    assert.deepEqual(notes({ locale: 'en-US' }), ['Cancel', 'The']);
    assert.deepEqual(notes({ locale: 'en-US', country: 'TR', selectedTabId: 'monthly' }), ['Prepared']);
    assert.deepEqual(notes({ locale: 'en-US', variables: { plan: 'pro' }, selectedTabId: 'monthly' }), ['For']);
    assert.deepEqual(notes({ locale: 'tr-TR', selectedTabId: 'monthly' }), ["Türkiye'deki"]);
    assert.deepEqual(notes({ locale: 'en', countdown: { remainingSeconds: 0, ended: true } }), ['Cancel']);
  });

  it('çizilen düğümü seçimle birlikte gizler', () => {
    const { container, draw } = setup();
    const handle = draw();
    assert.ok(visibleText(container, 'monaryo-paywall__text').some((t) => t.startsWith('Deneme')));
    handle.selectPackage('$monthly');
    assert.ok(!visibleText(container, 'monaryo-paywall__text').some((t) => t.startsWith('Deneme')));
    handle.destroy();
  });
});

describe('paywall: sekmeler', () => {
  it('paketleri seçili sekmeye göre gösterir ve klavyeyle yön duyarlı değişir', () => {
    const { container, document, draw } = setup();
    const handle = draw();
    const ids = () => container.byRole('radio').map((node) => node.getAttribute('data-package-id'));
    const tabs = container.byRole('tab');
    assert.deepEqual(tabs.map((tab) => tab.getAttribute('aria-selected')), ['false', 'true']);
    assert.deepEqual(ids(), ['$annual']);
    tabs[0]!.click();
    assert.deepEqual(ids(), ['$monthly']);
    assert.equal(handle.selectedPackageId, '$monthly');
    tabs[0]!.keydown('ArrowRight');
    assert.deepEqual(ids(), ['$annual']);
    assert.equal(document.activeElement, tabs[1]);
    handle.selectPackage('$monthly');
    assert.deepEqual(ids(), ['$monthly']);
    handle.destroy();
  });

  it('tek sekme kalırsa anahtarı gizler', () => {
    const model = buildPaywallModel(parsePaywallDocument(blocks()), { availablePackageIds: ['$monthly'] });
    assert.equal(model.selectedTabId, null);
    assert.ok(!model.components.some((c) => c.type === 'tabs'));
    assert.deepEqual(model.packageIds, ['$monthly']);
  });
});

describe('paywall: geri sayım', () => {
  const clock = (container: FakeElement) => container.byClass('monaryo-paywall__countdown-value')[0]!.textContent.replace(/[^\d:a-zğü ]/gi, '');

  it('yeniden açılınca sıfırlanmaz, bitince teklifi değiştirir ve bir daha başlamaz', () => {
    const { container, draw, events, id } = setup();
    let handle = draw();
    assert.equal(clock(container), '02:00:00');
    mock.timers.tick(60_000);
    assert.equal(clock(container), '01:59:00');
    handle.destroy();

    mock.timers.setTime(NOW + 3_600_000);
    handle = draw();
    assert.equal(clock(container), '01:00:00');
    mock.timers.setTime(NOW + 7_200_000 - 1000);
    mock.timers.tick(1000);
    assert.ok(container.byClass('monaryo-paywall__countdown')[0]!.hasAttribute('hidden'));
    container.byClass('monaryo-paywall__cta')[0]!.click();
    const started = events.at(-1)!;
    assert.equal(started.type, 'purchase_started');
    assert.equal(started.offeringId, 'standard');
    // Ana teklif için verilen fiyat başka teklife yazılmaz.
    assert.equal(container.byClass('monaryo-paywall__price').length, 0);
    handle.destroy();

    // Cihaz saati geri alınsa da biten sayaç yeniden başlamaz.
    assert.equal(stored.get(`monaryo.paywall.countdown.${id}.welcome`), 'ended');
    mock.timers.setTime(NOW);
    handle = draw();
    assert.ok(container.byClass('monaryo-paywall__countdown')[0]!.hasAttribute('hidden'));
    handle.destroy();
  });

  it('sabit bitişte gün ve saati yazar, bitince metni değiştirir', () => {
    const doc = blocks();
    doc.strings.tr.ended = 'Teklif sona erdi';
    doc.components[4] = { type: 'countdown', mode: 'until', endsAt: '2026-06-03T13:00:00Z', labelKey: 'timerLabel', onEnd: 'text', endedTextKey: 'ended' };
    const { container, draw } = setup(doc);
    let handle = draw();
    assert.equal(clock(container), '2 gün 01:00:00');
    assert.equal(container.byRole('timer').length, 1);
    handle.destroy();
    mock.timers.setTime(Date.parse('2026-06-03T13:00:00Z'));
    handle = draw();
    assert.equal(container.byClass('monaryo-paywall__countdown')[0]!.textContent, 'Teklif sona erdi');
    assert.equal(container.byRole('timer').length, 0);
    handle.destroy();
  });

  it('geçilen teklifte belgenin paketleri yoksa o teklifin bütün paketlerini gösterir', () => {
    const model = buildPaywallModel(parsePaywallDocument(blocks()), { availablePackageIds: ['full_year', 'full_month'], usesLinkedOffering: true });
    assert.deepEqual(model.packageIds, ['full_year', 'full_month']);
  });
});

describe('paywall: video', () => {
  const video = (container: FakeElement) => container.byTag('video')[0]!;

  it('sessiz videoyu kendiliğinden başlatır, yüklenemezse kapağı gösterir', () => {
    const { container, draw } = setup();
    const handle = draw();
    assert.ok(video(container).hasAttribute('autoplay') && video(container).hasAttribute('controls'));
    assert.equal(video(container).getAttribute('aria-label'), 'Uygulamanın kısa tanıtımı');
    video(container).dispatch(new (class extends Object {
      type = 'error';
      target = null;
    })() as any);
    assert.equal(container.byTag('video').length, 0);
    const poster = container.byClass('monaryo-paywall__video')[0]!.byTag('img')[0]!;
    assert.equal(poster.getAttribute('src'), 'https://cdn.example.com/paywall/intro.jpg');
    assert.equal(poster.getAttribute('alt'), 'Uygulamanın kısa tanıtımı');
    handle.destroy();
  });

  it('sesli videoda, hareket azaltmada ve veri tasarrufunda beklemede kalır', () => {
    const loud = blocks();
    loud.components[0].muted = false;
    const cases: Array<[any, (view: any) => void]> = [
      [loud, () => undefined],
      [blocks(), (view) => (view.matchMedia = (query: string) => ({ matches: query.includes('motion') }))],
      [blocks(), (view) => (view.navigator.connection = { saveData: true })],
    ];
    for (const [doc, prepare] of cases) {
      const { container, document, draw } = setup(doc);
      prepare(document.defaultView);
      const handle = draw();
      assert.ok(!video(container).hasAttribute('autoplay'));
      assert.equal(video(container).getAttribute('preload'), 'none');
      handle.destroy();
    }
  });
});

describe('paywall: karusel', () => {
  const active = (container: FakeElement) => container.byClass('monaryo-paywall__dot').findIndex((dot) => dot.getAttribute('aria-current') === 'true');

  it('kendiliğinden ilerler, kullanıcı dokununca durur', () => {
    const { container, draw } = setup();
    const handle = draw();
    assert.equal(active(container), 0);
    mock.timers.tick(5000);
    assert.equal(active(container), 1);
    container.byClass('monaryo-paywall__dot')[0]!.click();
    mock.timers.tick(20_000);
    assert.equal(active(container), 0);
    assert.equal(container.byClass('monaryo-paywall__pages')[0]!.getAttribute('aria-label'), '1 / 3');
    handle.destroy();
  });

  it('hareket azaltma açıkken ilerlemez, sağdan sola düzende ters yöne kayar', () => {
    const { container, document, draw } = setup(blocks(), { locale: 'ar' });
    (document.defaultView as any).matchMedia = (query: string) => ({ matches: query.includes('motion') });
    const handle = draw();
    const track = container.byClass('monaryo-paywall__pages')[0] as any;
    track.clientWidth = 300;
    const scrolled: any[] = [];
    track.scrollTo = (to: any) => scrolled.push(to);
    mock.timers.tick(20_000);
    assert.equal(active(container), 0);
    container.byClass('monaryo-paywall__dot')[2]!.click();
    assert.deepEqual(scrolled, [{ left: -600, behavior: 'auto' }]);
    handle.destroy();
  });
});

describe('paywall: çıkış teklifi', () => {
  const exitOffer = { offeringId: 'winback', frequency: { type: 'days', days: 7 } };
  const close = (container: FakeElement) => container.byClass('monaryo-paywall__close')[0]!.click();

  it('kapatınca bir kez gösterilir ve olayları işaretli gönderilir', () => {
    let closed = 0;
    const { container, draw, events } = setup(withoutSurvey(), { onClose: () => closed++ }, { exitOffer, experimentId: 'e1', variant: 'a', placement: 'onboarding' });
    const handle = draw();
    close(container);
    assert.equal(closed, 0);
    assert.equal(container.byClass('monaryo-paywall').length, 1);
    assert.deepEqual(container.byRole('radio').map((r) => r.getAttribute('data-package-id')), ['$monthly']);
    close(container);
    assert.equal(closed, 1);
    assert.deepEqual(
      events.map((e) => [e.type, e.offeringId, e.exitOffer, e.experimentId, e.placement]),
      [
        ['paywall_impression', 'promo', undefined, 'e1', 'onboarding'],
        ['paywall_close', 'promo', undefined, 'e1', 'onboarding'],
        ['paywall_impression', 'winback', true, undefined, 'onboarding'],
        ['paywall_close', 'winback', true, undefined, 'onboarding'],
      ],
    );
    handle.destroy();
    assert.equal(container.byClass('monaryo-paywall').length, 0);

    draw();
    close(container);
    assert.equal(closed, 2, 'aynı oturumda ikinci kez gösterilmez');
  });

  it('gün sınırı dolmadan gösterilmez', () => {
    let closed = 0;
    const { container, draw, id } = setup(withoutSurvey(), { onClose: () => closed++ }, { exitOffer });
    stored.set(`monaryo.paywall.exit.${id}`, String(NOW - 6 * 86_400_000));
    draw().selectPackage('$annual');
    close(container);
    assert.equal(closed, 1);
  });

  it('ayrı paywall belgesini kapatma düğmesiyle çizer', () => {
    const separate = withoutSurvey();
    separate.closeButton = false;
    delete separate.exitOffer;
    separate.strings.tr.title = 'Gitmeden önce';
    const { container, draw, events } = setup(withoutSurvey(), {}, { exitOffer: { ...exitOffer, paywall: { id: 'geri', version: 2, document: separate } } });
    draw();
    close(container);
    assert.equal(container.byClass('monaryo-paywall__title')[0]!.textContent, 'Gitmeden önce');
    assert.equal(events.at(-1)!.paywallId, 'geri');
    close(container);
    assert.equal(container.byClass('monaryo-paywall').length, 0);
  });
});

describe('paywall: çıkış anketi', () => {
  const exitOffer = { offeringId: 'winback', frequency: { type: 'days', days: 7 } };
  const close = (container: FakeElement) => container.byClass('monaryo-paywall__close')[0]!.click();
  const dialog = (document: { body: FakeElement }) => document.body.byRole('dialog')[0];
  const options = (document: { body: FakeElement }) => document.body.byClass('monaryo-paywall-survey__option');
  const skip = (document: { body: FakeElement }) => document.body.byClass('monaryo-paywall-survey__skip')[0]!;
  // Örnek belgede sampleRate 50: testler rastgeleliği sabitler.
  const random = (value: number) => mock.method(Math, 'random', () => value);
  afterEach(() => mock.restoreAll());

  it('belgedeki anketi çözer; sampleRate verilmezse 100, sıklık verilmezse yoktur', () => {
    const parsed = parsePaywallDocument(blocks());
    assert.deepEqual(parsed.exitSurvey, {
      questionKey: 'surveyQuestion',
      options: [
        { id: 'too_expensive', labelKey: 'surveyTooExpensive' },
        { id: 'just_looking', labelKey: 'surveyJustLooking' },
        { id: 'missing_feature', labelKey: 'surveyMissingFeature' },
      ],
      sampleRate: 50,
      frequency: { type: 'days', days: 7 },
    });
    const doc = blocks();
    delete doc.exitSurvey.sampleRate;
    delete doc.exitSurvey.frequency;
    assert.deepEqual(parsePaywallDocument(doc).exitSurvey, { questionKey: 'surveyQuestion', options: parsed.exitSurvey!.options, sampleRate: 100 });
    doc.exitSurvey.frequency = { type: 'session' };
    assert.deepEqual(parsePaywallDocument(doc).exitSurvey!.frequency, { type: 'session' });
    assert.equal(parsePaywallDocument(withoutSurvey()).exitSurvey, undefined);
  });

  it('kurallara uymayan anketi yok sayar; paywall yine çizilir', () => {
    const broken: Array<(doc: any) => void> = [
      (doc) => doc.exitSurvey.options.splice(1),
      (doc) => (doc.exitSurvey.options[1].id = 'too_expensive'),
      (doc) => (doc.exitSurvey.options[0].id = 'Too-Expensive'),
      (doc) => (doc.exitSurvey.options[0].labelKey = 'yok'),
      (doc) => (doc.exitSurvey.questionKey = 'yok'),
      (doc) => (doc.exitSurvey.sampleRate = 0),
      (doc) => (doc.exitSurvey.frequency = { type: 'days' }),
      (doc) => (doc.exitSurvey.frequency = { type: 'always' }),
      (doc) => (doc.closeButton = false),
    ];
    for (const breakIt of broken) {
      const doc = blocks();
      breakIt(doc);
      const parsed = parsePaywallDocument(doc);
      assert.equal(parsed.exitSurvey, undefined);
      assert.ok(parsed.components.length > 0);
    }
  });

  it('"Geç" metni 30 dilde bulunur; bölge dile, bilinmeyen dil İngilizceye düşer', () => {
    const languages = 'tr en de fr es pt it ar ru ja he nl pl uk ro cs hu el bg sv da nb fi zh ko hi id vi th az'.split(' ');
    assert.deepEqual(Object.keys(PAYWALL_SDK_STRINGS).sort(), [...languages].sort());
    for (const language of languages) assert.notEqual((PAYWALL_SDK_STRINGS as any)[language].surveySkip.trim(), '');
    assert.equal(paywallSdkStrings('tr').surveySkip, 'Geç');
    assert.equal(paywallSdkStrings('th').surveySkip, 'ข้าม');
    assert.equal(paywallSdkStrings('pt-BR').surveySkip, 'Pular');
    assert.equal(paywallSdkStrings('zh_Hans_CN').surveySkip, '跳过');
    assert.equal(paywallSdkStrings('sw').surveySkip, 'Skip');
  });

  it('sıklık ve örnekleme cihazda belirlenir', () => {
    const store = new Map<string, string>();
    const state = { get: (key: string) => store.get(key) ?? null, set: (key: string, value: string) => void store.set(key, value) };
    const survey = parsePaywallDocument(blocks()).exitSurvey!;
    const session = new Set<string>();
    const ask = (definition: any, now = NOW, value = 0) => shouldShowExitSurvey(definition, 'pw', session, state, now, () => value);

    assert.equal(ask(survey, NOW, 0.49), true);
    assert.equal(ask(survey, NOW, 0.5), false, 'sampleRate 50: rastgele değer %50 ve üstü sorulmaz');
    markExitSurveyShown('pw', session, state, NOW);
    assert.equal(store.get('monaryo.paywall.survey.pw'), String(NOW));
    session.clear();
    assert.equal(ask(survey, NOW + 6 * 86_400_000), false, 'gün sınırı dolmadan sorulmaz');
    assert.equal(ask(survey, NOW + 7 * 86_400_000), true);

    const once = { ...survey, sampleRate: 100, frequency: { type: 'session' } };
    assert.equal(ask(once), true);
    session.add('pw');
    assert.equal(ask(once), false, 'oturumda bir kez');
    const always = { ...survey, sampleRate: 100, frequency: undefined };
    assert.equal(ask(always, NOW, 0.999), true, 'sıklık yoksa her uygun kapatmada');
  });

  it('seçenek olayı ana paywall alanlarıyla gönderir; kapatma geri çağrısı anketten sonra bir kez gelir', () => {
    random(0);
    let closed = 0;
    const { container, document, draw, events, id } = setup(blocks(), { onClose: () => closed++ }, { experimentId: 'e1', variant: 'a', placement: 'onboarding' });
    draw();
    close(container);
    const panel = dialog(document)!;
    assert.ok(panel, 'anket açılır');
    assert.equal(closed, 0);
    assert.equal(panel.getAttribute('aria-modal'), 'true');
    assert.equal(panel.getAttribute('dir'), 'ltr');
    const question = document.body.byClass('monaryo-paywall-survey__question')[0]!;
    assert.equal(document.activeElement, question, 'odak soruya gelir');
    assert.equal(panel.getAttribute('aria-labelledby'), question.getAttribute('id'));
    assert.equal(question.textContent, 'Neden vazgeçtiniz?');
    assert.deepEqual(options(document).map((b) => [b.tagName, b.textContent]), [
      ['BUTTON', 'Fiyat yüksek'],
      ['BUTTON', 'Sadece bakıyorum'],
      ['BUTTON', 'Aradığım özellik yok'],
    ]);
    assert.equal(skip(document).textContent, 'Geç');

    close(container);
    assert.equal(events.filter((e) => e.type === 'paywall_close').length, 1, 'anket açıkken kapatma yok sayılır');

    options(document)[0]!.click();
    assert.equal(closed, 1);
    assert.equal(dialog(document), undefined);
    const response = events.at(-1)!;
    assert.deepEqual(
      [response.type, response.surveyOption, response.offeringId, response.paywallId, response.paywallVersion, response.experimentId, response.variant, response.placement, response.locale, response.exitOffer],
      ['paywall_survey_response', 'too_expensive', 'promo', id, 4, 'e1', 'a', 'onboarding', 'tr', undefined],
    );
    options(document)[0]?.click();
    assert.equal(closed, 1);
  });

  it('"Geç" ve Escape olay göndermeden kapatır; Tab anketin içinde döner', () => {
    random(0);
    for (const dismiss of ['skip', 'escape'] as const) {
      let closed = 0;
      const { container, document, draw, events } = setup(blocks(), { onClose: () => closed++ });
      draw();
      close(container);
      const first = options(document)[0]!;
      assert.equal(skip(document).keydown('Tab').defaultPrevented, true);
      assert.equal(document.activeElement, first, 'son öğeden Tab ilk seçeneğe döner');
      assert.equal(first.keydown('Tab', true).defaultPrevented, true);
      assert.equal(document.activeElement, skip(document), 'ilk öğeden Shift+Tab son öğeye döner');
      if (dismiss === 'skip') skip(document).click();
      else assert.equal(first.keydown('Escape').defaultPrevented, true);
      assert.equal(closed, 1);
      assert.equal(dialog(document), undefined);
      assert.deepEqual(events.map((e) => e.type), ['paywall_impression', 'paywall_close']);
    }
  });

  it('çıkış teklifi önce gelir; anket o da kapatılınca ana paywall adına sorulur', () => {
    random(0);
    let closed = 0;
    const { container, document, draw, events, id } = setup(blocks(), { onClose: () => closed++ }, { exitOffer });
    draw();
    close(container);
    assert.equal(dialog(document), undefined, 'önce çıkış teklifi');
    assert.deepEqual(container.byRole('radio').map((r) => r.getAttribute('data-package-id')), ['$monthly']);
    close(container);
    assert.equal(closed, 0);
    options(document)[2]!.click();
    assert.equal(closed, 1);
    const response = events.at(-1)!;
    assert.deepEqual([response.type, response.surveyOption, response.offeringId, response.paywallId, response.exitOffer], [
      'paywall_survey_response',
      'missing_feature',
      'promo',
      id,
      undefined,
    ]);
  });

  it('örneklemede çıkmayan ya da sıklık sınırındaki kapatmada anket sorulmaz', () => {
    random(0.99);
    let closed = 0;
    const first = setup(blocks(), { onClose: () => closed++ });
    first.draw();
    close(first.container);
    assert.equal(closed, 1);
    assert.equal(dialog(first.document), undefined);

    random(0);
    const second = setup(blocks(), { onClose: () => closed++ });
    stored.set(`monaryo.paywall.survey.${second.id}`, String(NOW - 86_400_000));
    second.draw();
    close(second.container);
    assert.equal(closed, 2);
    assert.equal(dialog(second.document), undefined);
  });

  it('sağdan sola dilde aynalanır, "Geç" SDK metnindendir; destroy anketi geri çağrısız kaldırır', () => {
    random(0);
    let closed = 0;
    const { container, document, offering } = setup(blocks(), { onClose: () => closed++ });
    const handle = renderPaywall(container as unknown as HTMLElement, offering, { locale: 'ar', onClose: () => closed++ });
    close(container);
    const panel = dialog(document)!;
    assert.equal(panel.getAttribute('dir'), 'rtl');
    assert.equal(panel.getAttribute('lang'), 'ar');
    assert.equal(skip(document).textContent, 'تخطٍّ');
    handle.destroy();
    assert.equal(dialog(document), undefined);
    assert.equal(container.byClass('monaryo-paywall').length, 0);
    assert.equal(closed, 0);
  });
});
