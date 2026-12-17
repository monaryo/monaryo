import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { FlowSession, MemoryStorage, Monaryo, isMonaryoError, parseFlowDocument, presentFlow, renderFlow } from '@monaryo/sdk';
import type { FlowEvent, FlowEventInput, FlowResult, MonaryoFlow, PresentFlowOptions, RenderFlowOptions } from '@monaryo/sdk';
import { createContainer, type FakeElement } from './dom.ts';
import { flowExample, json, mockFetch, offeringsWithPaywall, offline, type RecordedCall } from './helpers.ts';

const BASE = 'http://localhost:8080';
const UUID_V4 = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;

const tick = () => new Promise<void>((resolve) => setTimeout(resolve, 5));
const next = { type: 'next' } as const;
const button = (action: unknown, textKey = 'start') => ({ type: 'button', textKey, action });
const choice = (type: string, id: string, extra: Record<string, unknown> = {}) => ({
  type,
  id,
  options: ['a', 'b', 'c'].map((option) => ({ id: option, textKey: 'goalWork' })),
  ...extra,
});

function flowOf(screens?: unknown[], extra: Record<string, unknown> = {}): MonaryoFlow {
  const document = { ...flowExample(), ...extra };
  if (screens) document.screens = screens;
  return { id: 'onboarding', version: 3, document: parseFlowDocument(document) };
}

function sessionOf(flow: MonaryoFlow) {
  const events: FlowEventInput[] = [];
  const session = new FlowSession(flow, { locale: 'tr', onEvent: (event) => events.push(event) });
  session.start();
  return { session, events, types: () => events.map((event) => event.type) };
}

const answers = (events: FlowEventInput[]) =>
  events.filter((event) => event.type === 'flow_answer').map((event) => [event.questionId, event.optionIds]);

function isCode(code: string) {
  return (error: unknown) => isMonaryoError(error) && error.code === code;
}

describe('akış belgesi', () => {
  it('sözleşme örneğini varsayılanlarla çözer', () => {
    const document = parseFlowDocument(flowExample());
    assert.deepEqual(document.screens.map((screen) => screen.id), ['welcome', 'goal', 'topics', 'notifications', 'offer']);
    assert.equal(document.closeButton, false);
    assert.equal(document.theme.cornerRadius, 12);
    assert.deepEqual(document.screens[0]!.components.at(-2), { type: 'button', textKey: 'start', style: 'primary', action: next });
    const goal = document.screens[1]!.components[2]!;
    assert.ok(goal.type === 'singleChoice');
    assert.equal(goal.required, true);
    assert.equal(goal.attributeKey, 'onboarding_goal');
    assert.deepEqual(goal.options[1], { id: 'home', textKey: 'goalHome', icon: 'heart', action: { type: 'goTo', screenId: 'notifications' } });
    assert.deepEqual(document.screens[4]!.components[3], {
      type: 'button',
      textKey: 'offerSee',
      style: 'primary',
      action: { type: 'showPaywall', placement: 'onboarding', then: 'complete' },
    });
  });

  it('tanınmayan bileşen, eylem, simge ve alanlar hata vermez', () => {
    const { document } = flowOf([
      {
        id: 'one',
        yeni: 1,
        components: [
          { type: 'video', url: 'x' },
          { type: 'icon', icon: 'rocket' },
          { type: 'title', textKey: 'start', renk: 'x' },
          { type: 'features', items: [{ icon: 'rocket', titleKey: 'start' }] },
          choice('singleChoice', 'q', {
            options: [
              { id: 'a', textKey: 'start', icon: 'rocket', action: { type: 'teleport' } },
              { id: 'b', textKey: 'start', action: next },
            ],
          }),
          button({ type: 'teleport' }),
          button({ type: 'goTo', screenId: 'yok' }),
        ],
      },
    ]);
    assert.deepEqual(document.screens[0]!.components, [
      { type: 'title', textKey: 'start' },
      { type: 'features', items: [{ icon: null, titleKey: 'start' }] },
      {
        type: 'singleChoice',
        id: 'q',
        required: true,
        options: [
          { id: 'a', textKey: 'start' },
          { id: 'b', textKey: 'start', action: next },
        ],
      },
    ]);
  });

  it('ilerleme yolu kalmayan ekrana flow.skip metinli next düğmesi ekler', () => {
    const fallback = { type: 'button', textKey: 'flow.skip', style: 'primary', action: next };
    const { document } = flowOf([
      { id: 'one', components: [{ type: 'video' }, button({ type: 'teleport' })] },
      { id: 'two', components: [button({ type: 'back' }), button({ type: 'showPaywall', placement: 'p', then: 'stay' })] },
      { id: 'three', skip: { action: next }, components: [{ type: 'title', textKey: 'start' }] },
      { id: 'four', components: [button({ type: 'requestNotifications' })] },
    ]);
    assert.deepEqual(document.screens[0]!.components, [fallback]);
    assert.deepEqual(document.screens[1]!.components.at(-1), fallback);
    assert.equal(document.screens[2]!.components.length, 1);
    assert.deepEqual(document.screens[3]!.components.map((c) => c.type === 'button' && c.action), [{ type: 'requestNotifications', then: 'next' }]);
  });

  it('başka şema sürümü ve kullanılabilir ekranı olmayan belge hatadır', () => {
    for (const schemaVersion of [0, 2, '1', undefined]) {
      assert.throws(() => parseFlowDocument({ ...flowExample(), schemaVersion }), isCode('unsupported_flow_schema'));
    }
    for (const screens of [[], undefined, [{ id: 'a', components: [] }], ['x', { components: [next] }]]) {
      assert.throws(() => parseFlowDocument({ ...flowExample(), screens }), isCode('invalid_flow_document'));
    }
    assert.throws(() => parseFlowDocument(null), isCode('invalid_flow_document'));
    assert.throws(() => parseFlowDocument({ ...flowExample(), strings: { en: {} } }), isCode('invalid_flow_document'));
  });
});

describe('akış oturumu', () => {
  it('olayları oturum kimliği ve 0dan başlayan sırayla üretir; son ekranda next tamamlar', () => {
    const { session, events, types } = sessionOf(flowOf());
    session.perform(next);
    session.select('goal', 'work');
    session.select('topics', 'habits');
    session.select('topics', 'notes');
    session.perform(next);
    session.skip();
    session.perform({ type: 'complete' });
    assert.deepEqual(types(), [
      'flow_viewed',
      'flow_screen_viewed',
      'flow_screen_viewed',
      'flow_answer',
      'flow_screen_viewed',
      'flow_answer',
      'flow_screen_viewed',
      'flow_screen_viewed',
      'flow_completed',
    ]);
    assert.deepEqual(events.map((event) => event.sequence), [0, 1, 2, 3, 4, 5, 6, 7, 8]);
    assert.match(session.sessionId, UUID_V4);
    assert.ok(events.every((event) => event.sessionId === session.sessionId && event.flowId === 'onboarding' && event.flowVersion === 3));
    assert.equal('screenId' in events[0]!, false);
    assert.deepEqual(answers(events), [
      ['goal', ['work']],
      ['topics', ['notes', 'habits']],
    ]);
    assert.deepEqual(session.result, { status: 'completed', answers: { goal: ['work'], topics: ['notes', 'habits'] }, lastScreenId: 'offer' });

    const last = sessionOf(flowOf([{ id: 'only', components: [button(next)] }]));
    last.session.perform(next);
    assert.equal(last.session.result?.status, 'completed');
  });

  it('zorunlu soru yanıtlanmadan ilerletmez; back, close ve openUrl etkindir', () => {
    const { session, events } = sessionOf(flowOf([{ id: 'one', components: [choice('multiChoice', 'q'), button(next)] }, { id: 'two', components: [button(next)] }]));
    for (const action of [next, { type: 'complete' }, { type: 'requestNotifications', then: 'stay' }] as const) {
      assert.equal(session.isEnabled(action), false);
      assert.equal(session.perform(action), null);
    }
    assert.equal(session.screen.id, 'one');
    assert.equal(session.isBusy, false);
    for (const action of [{ type: 'back' }, { type: 'close' }, { type: 'openUrl', url: 'https://a.b' }] as const) assert.equal(session.isEnabled(action), true);
    session.select('q', 'a');
    session.select('q', 'a');
    assert.equal(session.isEnabled(next), false, 'kaldırılan seçim yanıt sayılmaz');
    session.select('q', 'b');
    session.perform(next);
    assert.deepEqual(answers(events), [['q', ['b']]]);
  });

  it('yanıtı yalnız değişince yeniden, temizlenen isteğe bağlı yanıtı [] olarak gönderir', () => {
    const { session, events } = sessionOf(
      flowOf([{ id: 'one', components: [choice('multiChoice', 'q', { required: false }), button(next)] }, { id: 'two', components: [button(next)] }]),
    );
    session.perform(next);
    assert.deepEqual(answers(events), [], 'hiç yanıtlanmayan soru bildirilmez');
    session.back();
    session.select('q', 'a');
    session.perform(next);
    session.back();
    session.perform(next);
    assert.deepEqual(answers(events), [['q', ['a']]]);
    session.back();
    session.select('q', 'a');
    session.perform(next);
    assert.deepEqual(answers(events), [
      ['q', ['a']],
      ['q', []],
    ]);
    session.perform(next);
    assert.deepEqual(session.result?.answers, {});
  });

  it('atlama, geri ve kapatma yanıt göndermez; goTo geçmişe yazılır', () => {
    const screens = [
      { id: 'one', skip: { action: { type: 'goTo', screenId: 'three' } }, components: [choice('singleChoice', 'q'), button(next)] },
      { id: 'two', components: [button(next)] },
      { id: 'three', components: [choice('singleChoice', 'r'), button(next)] },
    ];
    const { session, events, types } = sessionOf(flowOf(screens));
    assert.equal(session.back(), false);
    session.select('q', 'a');
    session.skip();
    assert.equal(session.screen.id, 'three');
    session.select('r', 'b');
    assert.equal(session.back(), true);
    assert.equal(session.screen.id, 'one');
    assert.equal(session.isSelected('q', 'a'), true);
    session.close();
    session.close();
    session.dismiss();
    session.perform(next);
    assert.deepEqual(answers(events), []);
    assert.deepEqual(types().slice(-2), ['flow_screen_viewed', 'flow_dismissed']);
    assert.deepEqual(session.result, { status: 'dismissed', answers: {}, lastScreenId: 'one' });
  });

  it('paywall ve izin sürerken diğer eylemleri yok sayar, then değerini uygular', () => {
    const make = (then?: string) =>
      sessionOf(
        flowOf([
          { id: 'one', skip: { action: next }, components: [choice('singleChoice', 'q'), button({ type: 'showPaywall', placement: 'p', then })] },
          { id: 'two', components: [button(next)] },
        ]),
      );
    for (const [then, expected] of [
      [undefined, 'two'],
      ['stay', 'one'],
      ['complete', 'one'],
    ] as const) {
      const { session, events } = make(then);
      session.select('q', 'a');
      const component = session.screen.components[1]!;
      assert.ok(component.type === 'button');
      assert.deepEqual(session.perform(component.action), { type: 'showPaywall', placement: 'p' });
      const count = events.length;
      assert.equal(session.perform(component.action), null);
      assert.equal(session.select('q', 'b'), null);
      session.skip();
      session.close();
      assert.equal(session.back(), false);
      assert.equal(events.length, count);
      session.resume();
      session.resume();
      assert.equal(session.screen.id, expected);
      assert.equal(session.result?.status, then === 'complete' ? 'completed' : undefined);
      assert.deepEqual(answers(events), then === 'stay' ? [] : [['q', ['a']]]);
    }
    const busy = make();
    busy.session.select('q', 'a');
    busy.session.perform({ type: 'requestNotifications', then: 'next' });
    busy.session.dismiss();
    busy.session.resume();
    assert.equal(busy.types().filter((type) => type === 'flow_dismissed').length, 1);
  });
});

/** Akış, teklif ve olay uçlarını yanıtlayan istemci. */
function clientWith(options: { document?: unknown; offerings?: unknown; respond?: (call: RecordedCall) => Response | undefined; useTestStore?: boolean } = {}) {
  const { fetch, calls } = mockFetch((call) => {
    const custom = options.respond?.(call);
    if (custom) return custom;
    if (call.url.includes('/sdk/v1/flows/')) return json(200, { flow: { id: 'onboarding', version: 3, document: options.document ?? flowExample() } });
    if (call.url.includes('/sdk/v1/offerings')) return json(200, options.offerings ?? offeringsWithPaywall());
    if (call.url.endsWith('/sdk/v1/events')) return json(200, { accepted: (call.body as { events: unknown[] }).events.length, duplicates: 0 });
    return json(404, { status: 404, code: 'not_found' });
  });
  const monaryo = Monaryo.configure({
    apiKey: 'mpk_test',
    appUserId: 'user_42',
    baseUrl: BASE,
    fetch,
    storage: new MemoryStorage(),
    retryBaseDelayMs: 1,
    useTestStore: options.useTestStore ?? false,
  });
  const events = () => calls.filter((call) => call.url.endsWith('/sdk/v1/events')).flatMap((call) => (call.body as { events: FlowEvent[] }).events);
  return { monaryo, calls, events };
}

describe('akış istemcisi', () => {
  it('getFlow yayındaki akışı indirir ve önbelleğe almaz', async () => {
    const { monaryo, calls } = clientWith();
    const flow = await monaryo.getFlow('onboarding');
    assert.equal(calls[0]!.method, 'GET');
    assert.equal(calls[0]!.url, `${BASE}/sdk/v1/flows/onboarding`);
    assert.ok(calls[0]!.headers['x-monaryo-nonce']);
    assert.equal(flow.id, 'onboarding');
    assert.equal(flow.version, 3);
    assert.equal(flow.document.screens.length, 5);
    await monaryo.getFlow('onboarding');
    assert.equal(calls.length, 2);
  });

  it('geçersiz kimliği göndermeden reddeder; sunucu ve belge hatalarını taşır', async () => {
    const { monaryo, calls } = clientWith({ respond: () => json(404, { status: 404, code: 'flow_not_found' }) });
    for (const id of ['', 'A', 'x', '1a', 'a_b', '../x', undefined as unknown as string]) await assert.rejects(monaryo.getFlow(id), isCode('validation_failed'));
    assert.equal(calls.length, 0);
    await assert.rejects(monaryo.getFlow('onboarding'), (error: unknown) => isCode('flow_not_found')(error) && (error as { status: number }).status === 404);
    await assert.rejects(clientWith({ document: { schemaVersion: 2 } }).monaryo.getFlow('onboarding'), isCode('unsupported_flow_schema'));
    await assert.rejects(clientWith({ respond: () => json(200, { flow: {} }) }).monaryo.getFlow('onboarding'), isCode('unexpected_response'));
    await assert.rejects(clientWith({ respond: (call) => offline(call) as Response }).monaryo.getFlow('onboarding'), isCode('network_error'));
  });

  it('akış olayını paywall kuyruğuyla gönderir; çevrimdışıyken aynı id ile saklar', async () => {
    let online = false;
    const { monaryo, events } = clientWith({ respond: (call) => (online ? undefined : (offline(call) as Response)) });
    const input: FlowEventInput = {
      type: 'flow_answer',
      flowId: 'onboarding',
      flowVersion: 3,
      sessionId: '5a0d2c1e-7b3f-4c1a-8e2d-0c9b8a7f6e5d',
      sequence: 3,
      screenId: 'goal',
      questionId: 'goal',
      optionIds: ['work'],
      locale: 'tr',
      occurredAt: '2026-12-14T09:30:00Z',
    };
    const sent = await monaryo.trackFlowEvent(input);
    assert.equal(await monaryo.pendingPaywallEventCount(), 1);
    online = true;
    assert.deepEqual(await monaryo.flushPaywallEvents(), { sent: 1, dropped: 0, pending: 0 });
    assert.match(sent.id, UUID_V4);
    const delivered = events();
    assert.deepEqual(delivered[delivered.length - 1], { ...input, id: sent.id, appUserId: 'user_42', occurredAt: '2026-12-14T09:30:00.000Z' });
    await assert.rejects(monaryo.trackFlowEvent({ ...input, optionIds: undefined }), isCode('validation_failed'));
    await assert.rejects(monaryo.trackFlowEvent({ ...input, screenId: undefined }), isCode('validation_failed'));
    await assert.rejects(monaryo.trackFlowEvent({ ...input, sequence: -1 }), isCode('validation_failed'));
  });
});

function render(flow: MonaryoFlow, options: RenderFlowOptions = {}, page: Parameters<typeof createContainer>[0] = {}) {
  const { container, element, document } = createContainer(page);
  const handle = renderFlow(element, flow, options);
  const root = container.children[0]!;
  const click = (action: string) => root.find((node) => node.getAttribute('data-action') === action)!.click();
  const option = (id: string) => root.find((node) => node.getAttribute('data-option-id') === id)!;
  return { container, document, handle, root, click, option };
}

describe('renderFlow', () => {
  it('ekranı çizer: başlık, ilerleme, sabit düğmeler ve https bağlantı', () => {
    const { root, handle } = render(flowOf());
    assert.equal(root.getAttribute('role'), 'region');
    assert.equal(root.getAttribute('lang'), 'tr');
    assert.equal(handle.locale, 'tr');
    assert.equal(root.byTag('h2')[0]!.textContent, "Acme'ye hoş geldiniz");
    assert.equal(root.getAttribute('aria-labelledby'), root.byTag('h2')[0]!.getAttribute('id'));
    const progress = root.byRole('progressbar')[0]!;
    assert.equal(progress.getAttribute('aria-valuenow'), '1');
    assert.equal(progress.children[0]!.style.getPropertyValue('width'), '20%');
    assert.equal(root.byClass('monaryo-flow__back').length, 0);
    assert.equal(root.byClass('monaryo-flow__close').length, 0);
    const footer = root.byClass('monaryo-flow__footer')[0]!;
    assert.deepEqual(footer.children.map((node) => node.textContent), ['Başla', 'Gizlilik politikası']);
    const link = footer.byTag('a')[0]!;
    assert.equal(link.getAttribute('href'), 'https://monaryo.com/legal/privacy');
    assert.equal(link.getAttribute('rel'), 'noopener noreferrer');
  });

  it('görsel yüklenemezse kaldırılır; altKey yoksa dekoratiftir', () => {
    const { root } = render(flowOf());
    const image = root.byTag('img')[0]!;
    assert.equal(image.getAttribute('aria-hidden'), 'true');
    image.dispatch(new (class { type = 'error'; target = null })() as never);
    assert.equal(root.byClass('monaryo-flow__image').length, 0);
  });

  it('sondaki düğmeler dışındakiler kaydırılan alanda kalır', () => {
    const { root } = render(flowOf([{ id: 'one', components: [button({ type: 'back' }), { type: 'spacer', size: 8 }, button(next)] }]));
    assert.equal(root.byClass('monaryo-flow__content')[0]!.byTag('button').length, 1);
    assert.equal(root.byClass('monaryo-flow__footer')[0]!.byTag('button').length, 1);
  });

  it('seçimi ve zorunlu soruyu ekran okuyucuya yansıtır; ekran değişince başlığa odaklanır', () => {
    const { root, click, option, document, handle } = render(flowOf());
    assert.equal(document.activeElement, null, 'gömülü çizim odağı çalmaz');
    click('next');
    assert.equal(handle.screenId, 'goal');
    assert.equal(document.activeElement, root.byTag('h2')[0]);
    assert.equal(root.byRole('radiogroup').length, 1);
    assert.equal(root.byRole('radio').length, 3);
    option('work').click();
    assert.equal(handle.screenId, 'topics');
    const proceed = () => root.byClass('monaryo-flow__footer')[0]!.byTag('button')[0]!;
    assert.equal(proceed().hasAttribute('disabled'), true);
    option('plans').click();
    assert.equal(option('plans').getAttribute('role'), 'checkbox');
    assert.equal(option('plans').getAttribute('aria-checked'), 'true');
    assert.equal(proceed().hasAttribute('disabled'), false);
    assert.equal(root.byClass('monaryo-flow__skip')[0]!.textContent, 'Atla');
    root.byClass('monaryo-flow__back')[0]!.click();
    assert.equal(option('work').getAttribute('aria-checked'), 'true');
    assert.equal(option('work').getAttribute('tabindex'), '0');
  });

  it('ok tuşları eylemsiz soruda seçer, eylemli soruda yalnız odağı taşır', () => {
    const plain = render(flowOf([{ id: 'one', components: [choice('singleChoice', 'q'), button(next)] }]));
    plain.option('a').keydown('ArrowDown');
    assert.equal(plain.option('b').getAttribute('aria-checked'), 'true');
    assert.equal(plain.document.activeElement, plain.option('b'));
    const branching = render(flowOf());
    branching.click('next');
    branching.option('work').keydown('ArrowUp');
    assert.equal(branching.handle.screenId, 'goal');
    assert.equal(branching.document.activeElement, branching.option('learn'));
    assert.equal(branching.option('learn').getAttribute('tabindex'), '0');
    assert.equal(branching.option('learn').getAttribute('aria-checked'), 'false');
  });

  it('Escape önce geri döner, sonra izin varsa kapatır, yoksa etkisizdir', () => {
    const results: FlowResult[] = [];
    const locked = render(flowOf());
    assert.equal(locked.root.keydown('Escape').defaultPrevented, false);
    assert.equal(locked.handle.result, null);
    const open = render(flowOf(undefined, { closeButton: true }), { onFinish: (result) => results.push(result) });
    open.click('next');
    open.root.keydown('Escape');
    assert.equal(open.handle.screenId, 'welcome');
    open.root.keydown('Escape');
    open.handle.close();
    assert.deepEqual(results, [{ status: 'dismissed', answers: {}, lastScreenId: 'welcome' }]);
    assert.equal(open.container.children.length, 0);
    const noBack = render(flowOf(undefined, { backButton: false }));
    noBack.click('next');
    assert.equal(noBack.root.byClass('monaryo-flow__back').length, 0);
    assert.equal(noBack.handle.goBack(), false);
  });

  it('RTL ve koyu tema uygulanır, tema değişimini izler', () => {
    const source = flowExample();
    source.strings.ar = { start: 'ابدأ' };
    const flow: MonaryoFlow = { id: 'onboarding', version: 3, document: parseFlowDocument(source) };
    const { root, document, handle } = render(flow, { locale: 'ar-SA' }, { dark: true });
    assert.equal(root.getAttribute('dir'), 'rtl');
    assert.equal(root.style.getPropertyValue('--monaryo-background'), '#0B1220');
    assert.equal(root.byClass('monaryo-flow__button')[0]!.textContent, 'ابدأ');
    document.darkQuery.set(false);
    assert.equal(root.style.getPropertyValue('--monaryo-background'), '#FFFFFF');
    handle.destroy();
    assert.equal(document.darkQuery.listenerCount, 0);
  });

  it('bildirim iznini geri çağrıya bırakır; ret, hata ya da eksik geri çağrı akışı durdurmaz', async (t) => {
    t.mock.method(console, 'error', () => undefined);
    const flow = flowOf([{ id: 'one', components: [button({ type: 'requestNotifications' })] }, { id: 'two', components: [button(next)] }]);
    let calls = 0;
    const callbacks = [
      async () => (calls++, false),
      () => {
        calls++;
        throw new Error('izin yok');
      },
      undefined,
    ];
    for (const onRequestNotifications of callbacks) {
      const { click, handle, root } = render(flow, { onRequestNotifications });
      click('requestNotifications');
      click('requestNotifications');
      assert.equal(root.getAttribute('aria-busy'), 'true');
      await tick();
      assert.equal(handle.screenId, 'two');
      assert.equal(root.getAttribute('aria-busy'), 'false');
    }
    assert.equal(calls, 2);
  });

  it('onOpenUrl verilirse bağlantıyı uygulama açar', () => {
    const urls: string[] = [];
    const { click, handle } = render(flowOf(), { onOpenUrl: (url) => urls.push(url) });
    click('openUrl');
    assert.deepEqual(urls, ['https://monaryo.com/legal/privacy']);
    assert.equal(handle.screenId, 'welcome');
  });

  it('destroy onFinish çağırmaz, flow_dismissed olayını bir kez gönderir', async () => {
    const { monaryo, events } = clientWith();
    let finished = 0;
    const { handle, container } = render(flowOf(), { monaryo, onFinish: () => finished++ });
    handle.destroy();
    handle.destroy();
    await tick();
    assert.equal(finished, 0);
    assert.equal(container.children.length, 0);
    assert.deepEqual(events().map((event) => event.type), ['flow_viewed', 'flow_screen_viewed', 'flow_dismissed']);
    assert.ok(events().every((event) => !('offeringId' in event)));
  });

  it('geçersiz kapsayıcı configuration_error verir', () => {
    assert.throws(() => renderFlow(null as never, flowOf()), isCode('configuration_error'));
    assert.throws(() => renderFlow(createContainer().element, {} as never), isCode('configuration_error'));
  });
});

async function present(setup: Parameters<typeof clientWith>[0] = {}, options: Partial<PresentFlowOptions> = {}) {
  const page = createContainer();
  const { body } = page.document;
  const opener = page.document.createElement('button');
  body.appendChild(opener);
  opener.focus();
  const client = clientWith(setup);
  const result = presentFlow('onboarding', { container: body as unknown as HTMLElement, monaryo: client.monaryo, ...options });
  await tick();
  const dialog = () => body.byRole('dialog')[0]!;
  const click = (action: string) => dialog().find((node: FakeElement) => node.getAttribute('data-action') === action)!.click();
  return { ...client, document: page.document, body, opener, result, dialog, click };
}

const offerFlow = (action: Record<string, unknown> = {}) => ({
  ...flowExample(),
  screens: [
    { id: 'offer', components: [{ type: 'title', textKey: 'offerTitle' }, button({ type: 'showPaywall', placement: 'onboarding', ...action })] },
    { id: 'end', components: [button({ type: 'complete' })] },
  ],
});

describe('presentFlow', () => {
  it('tam ekran pencere açar, odağı içeride tutar ve sonucu bir kez döndürür', async () => {
    const { document, body, opener, result, dialog, click, events } = await present();
    assert.equal(dialog().getAttribute('aria-modal'), 'true');
    assert.equal(body.style.getPropertyValue('overflow'), 'hidden');
    assert.equal(document.activeElement, dialog().byTag('h2')[0]);
    const footer = dialog().byClass('monaryo-flow__footer')[0]!;
    const [first, last] = footer.children as [FakeElement, FakeElement];
    assert.equal(last.keydown('Tab').defaultPrevented, true);
    assert.equal(document.activeElement, first);
    assert.equal(first.keydown('Tab', true).defaultPrevented, true);
    assert.equal(document.activeElement, last);
    assert.equal(first.keydown('Tab').defaultPrevented, false);
    click('next');
    dialog().find((node) => node.getAttribute('data-option-id') === 'home')!.click();
    dialog().byClass('monaryo-flow__skip')[0]!.click();
    click('complete');
    assert.deepEqual(await result, { status: 'completed', answers: { goal: ['home'] }, lastScreenId: 'offer' });
    assert.deepEqual(body.children, [opener]);
    assert.equal(body.style.getPropertyValue('overflow'), '');
    assert.equal(document.activeElement, opener);
    await tick();
    assert.deepEqual(events().map((event) => event.sequence), [0, 1, 2, 3, 4, 5, 6]);
    assert.equal(events().at(-1)!.type, 'flow_completed');
  });

  it('paywall kapanınca then uygulanır ve paywall olayları yerleşimle gider', async () => {
    const offerings = offeringsWithPaywall();
    offerings.offerings[0].paywall.placement = 'onboarding';
    const { body, click, dialog, events, document, calls } = await present({ document: offerFlow(), offerings, useTestStore: true });
    click('showPaywall');
    click('showPaywall');
    await tick();
    const dialogs = body.byRole('dialog');
    assert.equal(dialogs.length, 2);
    assert.ok(dialogs[1]!.getAttribute('aria-labelledby'));
    assert.equal(calls.filter((call) => call.url.includes('placement=onboarding')).length, 1);
    assert.equal(document.activeElement, dialogs[1]);
    dialogs[1]!.keydown('Escape');
    await tick();
    assert.equal(body.byRole('dialog').length, 1);
    assert.equal(dialog().getAttribute('data-screen-id'), 'end');
    const paywallEvents = events().filter((event) => event.type.startsWith('paywall'));
    assert.deepEqual(paywallEvents.map((event) => event.type), ['paywall_impression', 'paywall_close']);
  });

  it('satın alma paywallu kapatır ve then uygular', async () => {
    const purchases: unknown[] = [];
    const setup = await present({ document: offerFlow({ then: 'complete' }), useTestStore: true }, { paywall: { onPurchaseCompleted: (result) => purchases.push(result) } });
    const purchased = { productIdentifier: 'x' };
    setup.monaryo.purchase = (async () => purchased) as never;
    setup.click('showPaywall');
    await tick();
    setup.body.byClass('monaryo-paywall__cta')[0]!.click();
    assert.deepEqual(await setup.result, { status: 'completed', answers: {}, lastScreenId: 'offer' });
    assert.deepEqual(purchases, [purchased]);
    assert.equal(setup.body.byRole('dialog').length, 0);
  });

  it('paywall yoksa, satılacak paket yoksa ya da teklif yüklenemezse akış sürer', async (t) => {
    t.mock.method(console, 'error', () => undefined);
    const withoutPaywall = offeringsWithPaywall();
    delete withoutPaywall.offerings[0].paywall;
    const setups: Array<Parameters<typeof clientWith>[0]> = [
      { offerings: withoutPaywall, useTestStore: true },
      {},
      { respond: (call) => (call.url.includes('/offerings') ? json(400, { status: 400, code: 'x' }) : undefined) },
    ];
    for (const setup of setups) {
      const { click, dialog, body } = await present({ document: offerFlow(), ...setup });
      click('showPaywall');
      await tick();
      assert.equal(body.byRole('dialog').length, 1);
      assert.equal(dialog().getAttribute('data-screen-id'), 'end');
    }
  });

  it('signal açık akışı (üstündeki paywall ile) kapatır ve sayfayı eski haline getirir', async () => {
    const controller = new AbortController();
    const { click, body, opener, result, document } = await present({ document: offerFlow(), useTestStore: true }, { signal: controller.signal });
    click('showPaywall');
    await tick();
    assert.equal(body.byRole('dialog').length, 2);
    controller.abort();
    assert.equal((await result).status, 'dismissed');
    await tick();
    assert.deepEqual(body.children, [opener]);
    assert.equal(body.style.getPropertyValue('overflow'), '');
    assert.equal(document.activeElement, opener);
  });

  it('indirme hatasını ve belgesiz ortamı hata olarak verir, pencere açmaz', async () => {
    const { body } = createContainer().document;
    const { monaryo } = clientWith({ respond: () => json(404, { status: 404, code: 'flow_not_found' }) });
    await assert.rejects(presentFlow('onboarding', { monaryo, container: body as unknown as HTMLElement }), isCode('flow_not_found'));
    assert.equal(body.children.length, 0);
    await assert.rejects(presentFlow('onboarding', { monaryo }), isCode('configuration_error'));
  });
});
