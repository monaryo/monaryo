import { MonaryoError } from '../errors';
import { MonaryoClient } from '../MonaryoClient';
import { parseFlowResult } from '../parse';
import { RESERVED_ATTRIBUTE_KEYS } from '../validation';
import { createFakeNative, flushPromises, nativeError } from './fakeNative';

const API_KEY = 'mpk_ornek_test_anahtari'; // örnek anahtar; gerçek değil

async function configured(platform: 'ios' | 'android' = 'ios') {
  const native = createFakeNative();
  const client = new MonaryoClient(() => native, platform);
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

const completed = JSON.stringify({
  status: 'completed',
  answers: { goal: ['work'], topics: ['notes', 'habits'] },
  lastScreenId: 'offer',
});

describe('presentFlow', () => {
  it('akış kimliğini iletir ve kapanış sonucunu döndürür', async () => {
    const { client, native } = await configured();
    native.presentFlow.mockResolvedValueOnce(completed);
    const result = await client.presentFlow('onboarding');
    expect(native.presentFlow).toHaveBeenCalledWith('onboarding', false);
    expect(result).toEqual({
      status: 'completed',
      answers: { goal: ['work'], topics: ['notes', 'habits'] },
      lastScreenId: 'offer',
      error: null,
    });
    // Geri çağrı verilmediyse olay dinlenmez; akış izni beklemeden sürer.
    expect(native.onFlowNotificationsRequested).not.toHaveBeenCalled();
  });

  it('tamamlanmadan kapatılan akışı dismissed olarak döndürür', async () => {
    const { client } = await configured('android');
    await expect(client.presentFlow('onboarding')).resolves.toEqual({
      status: 'dismissed',
      answers: {},
      lastScreenId: 'welcome',
      error: null,
    });
  });

  it('indirme ya da çizim hatasını error sonucu ve tek tip kodla döndürür', async () => {
    const { client, native } = await configured();
    native.presentFlow.mockResolvedValueOnce(
      JSON.stringify({ status: 'error', answers: {}, error: { code: 'flow_not_found', message: 'Akış yayında değil.', status: 404, traceId: 't1' } }),
    );
    const missing = await client.presentFlow('onboarding');
    expect(missing.status).toBe('error');
    expect(missing.answers).toEqual({});
    expect(missing.lastScreenId).toBeNull();
    expect(missing.error).toBeInstanceOf(MonaryoError);
    expect(missing.error?.code).toBe('flow_not_found');
    expect(missing.error?.status).toBe(404);
    expect(missing.error?.traceId).toBe('t1');

    // Swift `decoding_failed`, Kotlin `invalid_response`: belge bu SDK ile çizilemiyor.
    for (const nativeCode of ['decoding_failed', 'invalid_response']) {
      native.presentFlow.mockResolvedValueOnce(JSON.stringify({ status: 'error', error: { code: nativeCode, message: 'bozuk belge' } }));
      const invalid = await client.presentFlow('onboarding');
      expect(invalid.error?.code).toBe('unexpected_response');
      expect(invalid.error?.nativeCode).toBe(nativeCode);
    }
  });

  it('bildirim iznini uygulamanın geri çağrısına bırakır ve sonucu akışa iletir', async () => {
    const { client, native } = await configured();
    let close: (json: string) => void = () => undefined;
    native.presentFlow.mockImplementationOnce(() => new Promise<string>((resolve) => (close = resolve)));
    const onRequestNotifications = jest.fn<Promise<boolean>, []>(async () => true);
    const pending = client.presentFlow('onboarding', { onRequestNotifications });
    await flushPromises();
    expect(native.presentFlow).toHaveBeenCalledWith('onboarding', true);
    expect(native.flowNotificationListenerCount()).toBe(1);

    native.requestFlowNotifications('req_1');
    await flushPromises();
    expect(onRequestNotifications).toHaveBeenCalledTimes(1);
    expect(native.resolveFlowNotifications).toHaveBeenCalledWith('req_1', true);

    close(completed);
    await expect(pending).resolves.toMatchObject({ status: 'completed' });
    // Akış kapanınca dinleyici bırakılır.
    expect(native.flowNotificationListenerCount()).toBe(0);
  });

  it('izin reddi, eşzamanlı sonuç ve geri çağrı hatası akışı durdurmaz', async () => {
    const { client, native } = await configured('android');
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
        let close: (json: string) => void = () => undefined;
        native.presentFlow.mockImplementationOnce(() => new Promise<string>((resolve) => (close = resolve)));
        const pending = client.presentFlow('onboarding', { onRequestNotifications });
        await flushPromises();
        native.requestFlowNotifications(`req_${index}`);
        await flushPromises();
        expect(native.resolveFlowNotifications).toHaveBeenLastCalledWith(`req_${index}`, false);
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

  it('aynı anda tek ekran açar; paywall ile de çakışmaz', async () => {
    const { client, native } = await configured();
    let close: (json: string) => void = () => undefined;
    native.presentFlow.mockImplementationOnce(() => new Promise<string>((resolve) => (close = resolve)));
    const first = client.presentFlow('onboarding');
    await flushPromises();
    await expectCode(client.presentFlow('onboarding'), 'presentation_unavailable');
    await expectCode(client.presentPaywall(), 'presentation_unavailable');
    close(completed);
    await first;
    await expect(client.presentFlow('onboarding')).resolves.toMatchObject({ status: 'dismissed' });
    await expect(client.presentPaywall()).resolves.toMatchObject({ result: 'cancelled' });
  });

  it('yerel hatayı ve beklenmeyen yanıtı taşır; yapılandırılmadan çağrılamaz', async () => {
    const { client, native } = await configured();
    native.presentFlow.mockRejectedValueOnce(nativeError('not_configured', 'yapılandırılmadı'));
    await expectCode(client.presentFlow('onboarding'), 'not_configured');
    native.presentFlow.mockResolvedValueOnce(JSON.stringify({ status: 'opened' }));
    await expectCode(client.presentFlow('onboarding'), 'unexpected_response');
    native.presentFlow.mockResolvedValueOnce(JSON.stringify({ status: 'completed', answers: { goal: 'work' } }));
    await expectCode(client.presentFlow('onboarding'), 'unexpected_response');
    // Hata sonrasında yeni ekran açılabilir.
    await expect(client.presentFlow('onboarding')).resolves.toMatchObject({ status: 'dismissed' });

    const fresh = new MonaryoClient(() => createFakeNative(), 'ios');
    await expectCode(fresh.presentFlow('onboarding'), 'not_configured');
    await expectCode(new MonaryoClient(() => null, 'ios').presentFlow('onboarding'), 'not_configured');
  });
});

describe('parseFlowResult', () => {
  it('yanıtları dondurur; eksik alanları boş kabul eder', () => {
    const result = parseFlowResult(JSON.stringify({ status: 'dismissed' }));
    expect(result).toEqual({ status: 'dismissed', answers: {}, lastScreenId: null, error: null });
    expect(Object.isFrozen(result.answers)).toBe(true);
    const withError = parseFlowResult(JSON.stringify({ status: 'error' }));
    expect(withError.error?.code).toBe('unknown_error');
  });
});

describe('ayrılmış öznitelikler', () => {
  it('$refundDataConsent ayrılmış anahtarlar arasındadır ve köprüye iletilir', async () => {
    expect(RESERVED_ATTRIBUTE_KEYS).toContain('$refundDataConsent');
    const { client, native } = await configured();
    await client.setAttributes({ $refundDataConsent: 'true' });
    expect(JSON.parse(native.setAttributes.mock.calls[0]?.[0] ?? '{}')).toEqual({ $refundDataConsent: 'true' });
  });
});
