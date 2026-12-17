import { MemoryStorage, presentFlow as presentJsFlow, MonaryoError as JsSdkError } from '@monaryo/sdk';

import { MonaryoError } from '../errors';
import { MonaryoClient } from '../MonaryoClient';
import { parseFlowResult } from '../parse';
import { RESERVED_ATTRIBUTE_KEYS } from '../validation';
import { MonaryoWeb } from '../web';
import { createFakePlugin, flushPromises, nativeError } from './fakePlugin';

// Akışın DOM çizimi @monaryo/sdk'nın kendi testlerinde doğrulanır; burada köprü ve sonuç eşlemesi sınanır.
jest.mock('@monaryo/sdk', () => ({
  ...jest.requireActual<object>('@monaryo/sdk'),
  presentFlow: jest.fn(),
}));

const mockedPresentFlow = presentJsFlow as jest.MockedFunction<typeof presentJsFlow>;

const API_KEY = 'mpk_ornek_test_anahtari'; // örnek anahtar; gerçek değil

async function configured(platform: 'ios' | 'android' = 'ios') {
  const native = createFakePlugin();
  const client = new MonaryoClient(native, platform);
  await client.configure({ apiKey: API_KEY });
  return { client, native };
}

async function expectCode(promise: Promise<unknown>, code: string, fields?: Record<string, string>) {
  const error = await promise.then(
    () => null,
    (reason: unknown) => reason,
  );
  expect(error).toBeInstanceOf(MonaryoError);
  expect((error as MonaryoError).code).toBe(code);
  if (fields) expect((error as MonaryoError).fields).toEqual(fields);
}

const completed = { value: JSON.stringify({ status: 'completed', answers: { goal: ['work'], topics: ['notes', 'habits'] }, lastScreenId: 'offer' }) };

describe('presentFlow (iOS / Android)', () => {
  it('akış kimliğini iletir ve kapanış sonucunu döndürür', async () => {
    const { client, native } = await configured();
    native.presentFlow.mockResolvedValueOnce(completed);
    const result = await client.presentFlow('onboarding');
    expect(native.presentFlow).toHaveBeenCalledWith({ flowId: 'onboarding', handlesNotifications: false });
    expect(result).toEqual({ status: 'completed', answers: { goal: ['work'], topics: ['notes', 'habits'] }, lastScreenId: 'offer' });
    // Geri çağrı verilmediyse olay dinlenmez; akış izni beklemeden sürer.
    expect(native.flowListenerCount()).toBe(0);
    expect(native.addListener).not.toHaveBeenCalledWith('flowNotificationsRequested', expect.anything());
  });

  it('tamamlanmadan kapatılan akışı dismissed olarak döndürür', async () => {
    const { client } = await configured('android');
    await expect(client.presentFlow('onboarding')).resolves.toEqual({ status: 'dismissed', answers: {}, lastScreenId: 'welcome' });
  });

  it('indirme ya da çizim hatasını error sonucu ve tek tip kodla döndürür', async () => {
    const { client, native } = await configured();
    native.presentFlow.mockResolvedValueOnce({
      value: JSON.stringify({ status: 'error', answers: {}, error: { code: 'flow_not_found', message: 'Akış yayında değil.', status: 404, traceId: 't1' } }),
    });
    const missing = await client.presentFlow('onboarding');
    expect(missing.status).toBe('error');
    expect(missing.answers).toEqual({});
    expect(missing.lastScreenId).toBeUndefined();
    expect(missing.error).toBeInstanceOf(MonaryoError);
    expect(missing.error?.code).toBe('flow_not_found');
    expect(missing.error?.status).toBe(404);
    expect(missing.error?.traceId).toBe('t1');

    // Swift `decoding_failed`, Kotlin `invalid_response`, JS `invalid_flow_document`: belge çizilemiyor.
    for (const nativeCode of ['decoding_failed', 'invalid_response', 'invalid_flow_document', 'unsupported_flow_schema']) {
      native.presentFlow.mockResolvedValueOnce({ value: JSON.stringify({ status: 'error', error: { code: nativeCode, message: 'bozuk belge' } }) });
      const invalid = await client.presentFlow('onboarding');
      expect(invalid.error?.code).toBe('unexpected_response');
      expect(invalid.error?.nativeCode).toBe(nativeCode);
    }
  });

  it('bildirim iznini uygulamanın geri çağrısına bırakır ve sonucu akışa iletir', async () => {
    const { client, native } = await configured('android');
    let close: (result: { value: string }) => void = () => undefined;
    native.presentFlow.mockImplementationOnce(() => new Promise((resolve) => (close = resolve)));
    const onRequestNotifications = jest.fn<Promise<boolean>, []>(async () => true);
    const pending = client.presentFlow('onboarding', { onRequestNotifications });
    await flushPromises();
    // Geri çağrı köprüden geçmez; yalnız varlığı bildirilir.
    expect(native.presentFlow).toHaveBeenCalledWith({ flowId: 'onboarding', handlesNotifications: true });
    expect(native.flowListenerCount()).toBe(1);

    native.requestFlowNotifications('req_1');
    await flushPromises();
    expect(onRequestNotifications).toHaveBeenCalledTimes(1);
    expect(native.resolveFlowNotifications).toHaveBeenCalledWith({ requestId: 'req_1', granted: true });

    close(completed);
    await expect(pending).resolves.toMatchObject({ status: 'completed' });
    await flushPromises();
    // Akış kapanınca dinleyici bırakılır; CustomerInfo dinleyicisi yerinde kalır.
    expect(native.flowListenerCount()).toBe(0);
    expect(native.listenerCount()).toBe(1);
  });

  it('izin reddi, eşzamanlı sonuç ve geri çağrı hatası akışı durdurmaz', async () => {
    const { client, native } = await configured();
    const errorSpy = jest.spyOn(console, 'error').mockImplementation(() => undefined);
    const answers: Array<() => boolean | Promise<boolean>> = [
      () => false,
      async () => false,
      () => {
        throw new Error('izin penceresi açılamadı');
      },
      () => 'evet' as unknown as boolean,
    ];
    try {
      for (const [index, onRequestNotifications] of answers.entries()) {
        let close: (result: { value: string }) => void = () => undefined;
        native.presentFlow.mockImplementationOnce(() => new Promise((resolve) => (close = resolve)));
        const pending = client.presentFlow('onboarding', { onRequestNotifications });
        await flushPromises();
        native.requestFlowNotifications(`req_${index}`);
        await flushPromises();
        expect(native.resolveFlowNotifications).toHaveBeenLastCalledWith({ requestId: `req_${index}`, granted: false });
        close(completed);
        await pending;
      }
      expect(errorSpy).toHaveBeenCalledTimes(1);
    } finally {
      errorSpy.mockRestore();
    }
  });

  it('geçersiz kimliği ve seçeneği köprüye göndermez', async () => {
    const { client, native } = await configured();
    for (const flowId of ['', 'a', 'Onboarding', '1flow', 'a_b', 'a/b', 'a'.repeat(64), null, 42]) {
      await expectCode(client.presentFlow(flowId as never), 'validation_failed', { flowId: 'invalid' });
    }
    await expectCode(client.presentFlow('onboarding', { onRequestNotifications: 'evet' as never }), 'validation_failed', {
      onRequestNotifications: 'invalid_value',
    });
    expect(native.presentFlow).not.toHaveBeenCalled();
  });

  it('yerel hatayı ve beklenmeyen yanıtı taşır; yapılandırılmadan çağrılamaz', async () => {
    const { client, native } = await configured();
    native.presentFlow.mockRejectedValueOnce(nativeError('not_configured', 'yapılandırılmadı'));
    await expectCode(client.presentFlow('onboarding'), 'not_configured');
    native.presentFlow.mockResolvedValueOnce({ value: JSON.stringify({ status: 'opened' }) });
    await expectCode(client.presentFlow('onboarding'), 'unexpected_response');
    native.presentFlow.mockResolvedValueOnce({ value: JSON.stringify({ status: 'completed', answers: { goal: 'work' } }) });
    await expectCode(client.presentFlow('onboarding'), 'unexpected_response');
    // Eklenti bu platformda kayıtlı değilse (eski yerel derleme) anlaşılır bir hata verilir.
    native.presentFlow.mockRejectedValueOnce(nativeError('UNIMPLEMENTED', 'not implemented'));
    await expectCode(client.presentFlow('onboarding'), 'native_module_unavailable');

    await expectCode(new MonaryoClient(createFakePlugin(), 'ios').presentFlow('onboarding'), 'not_configured');
  });
});

describe('presentFlow (web)', () => {
  const body = { nodeName: 'BODY' };

  async function setup() {
    const web = new MonaryoWeb({ fetch: async () => new Response('{}', { status: 404 }), storage: new MemoryStorage() });
    const client = new MonaryoClient(web, 'web');
    await client.configure({ apiKey: API_KEY, appUserId: 'user_42', baseUrl: 'http://localhost:8080', entitlementVerification: 'disabled' });
    return client;
  }

  beforeEach(() => {
    (globalThis as { document?: unknown }).document = { body, createElement: () => ({}) };
    mockedPresentFlow.mockReset();
  });

  afterEach(() => {
    delete (globalThis as { document?: unknown }).document;
  });

  it('@monaryo/sdk presentFlow ile açar; geri çağrıyı doğrudan verir', async () => {
    mockedPresentFlow.mockResolvedValueOnce({ status: 'completed', answers: { goal: ['home'] }, lastScreenId: 'offer' });
    const client = await setup();
    const onRequestNotifications = jest.fn(async () => true);
    const result = await client.presentFlow('onboarding', { onRequestNotifications });
    expect(result).toEqual({ status: 'completed', answers: { goal: ['home'] }, lastScreenId: 'offer' });
    const [flowId, options] = mockedPresentFlow.mock.calls[0]!;
    expect(flowId).toBe('onboarding');
    expect(options?.container).toBe(body);
    expect(options?.onRequestNotifications).toBe(onRequestNotifications);
    expect(typeof options?.monaryo?.getFlow).toBe('function');
  });

  it('geri çağrı verilmezse seçenek gönderilmez', async () => {
    mockedPresentFlow.mockResolvedValueOnce({ status: 'dismissed', answers: {}, lastScreenId: 'welcome' });
    const client = await setup();
    await expect(client.presentFlow('onboarding')).resolves.toEqual({ status: 'dismissed', answers: {}, lastScreenId: 'welcome' });
    expect(mockedPresentFlow.mock.calls[0]![1]).not.toHaveProperty('onRequestNotifications');
  });

  it('indirme hatasını ve belge yokluğunu error sonucu olarak döndürür', async () => {
    const client = await setup();
    mockedPresentFlow.mockRejectedValueOnce(new JsSdkError({ code: 'flow_not_found', status: 404, message: 'Akış yayında değil.', traceId: 't1' }));
    const missing = await client.presentFlow('onboarding');
    expect(missing.status).toBe('error');
    expect(missing.error?.code).toBe('flow_not_found');
    expect(missing.error?.status).toBe(404);

    mockedPresentFlow.mockRejectedValueOnce(new JsSdkError({ code: 'invalid_flow_document', status: 0, message: 'bozuk belge' }));
    expect((await client.presentFlow('onboarding')).error?.code).toBe('unexpected_response');

    delete (globalThis as { document?: unknown }).document;
    const unavailable = await client.presentFlow('onboarding');
    expect(unavailable.status).toBe('error');
    expect(unavailable.error?.code).toBe('presentation_unavailable');
    expect(mockedPresentFlow).toHaveBeenCalledTimes(2);
  });
});

describe('parseFlowResult', () => {
  it('eksik alanları boş kabul eder', () => {
    expect(parseFlowResult(JSON.stringify({ status: 'dismissed' }))).toEqual({ status: 'dismissed', answers: {} });
    expect(parseFlowResult(JSON.stringify({ status: 'error' })).error?.code).toBe('unknown_error');
  });
});

describe('ayrılmış öznitelikler', () => {
  it('$refundDataConsent ayrılmış anahtarlar arasındadır ve köprüye iletilir', async () => {
    expect(RESERVED_ATTRIBUTE_KEYS).toContain('$refundDataConsent');
    const { client, native } = await configured();
    await client.setAttributes({ $refundDataConsent: 'true' });
    expect(JSON.parse(native.setAttributes.mock.calls[0]?.[0].attributesJson ?? '{}')).toEqual({ $refundDataConsent: 'true' });
  });
});
