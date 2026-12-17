import { MonaryoError, MonaryoErrorCode, fromNativeError, isMonaryoError, normalizeErrorCode } from '../errors';
import { nativeError } from './fakePlugin';

describe('normalizeErrorCode', () => {
  it.each([
    'invalid_api_key',
    'secret_key_required',
    'public_key_not_allowed',
    'validation_failed',
    'subscriber_not_found',
    'store_verification_failed',
    'store_not_configured',
    'store_unavailable',
    'product_not_configured',
    'environment_mismatch',
    'rate_limited',
    'transaction_not_found',
    'entitlement_not_found',
    'store_action_unsupported',
    'subscription_not_active',
  ])('sözleşmedeki sunucu kodunu olduğu gibi korur: %s', (code) => {
    expect(normalizeErrorCode(code, 422)).toBe(code);
  });

  it.each([
    // [yerel kod, beklenen tek tip kod]
    ['invalid_configuration', 'configuration_error'], // Swift
    ['decoding_failed', 'unexpected_response'], // Swift
    ['payment_pending', 'payment_pending'], // Swift / Flutter
    ['store_error', 'store_error'], // Swift / Flutter
    ['purchase_pending', 'payment_pending'], // Kotlin
    ['invalid_response', 'unexpected_response'], // Kotlin
    ['store_problem', 'store_error'], // Kotlin
    ['billing_unavailable', 'store_not_available'], // Kotlin
    ['product_already_owned', 'product_already_owned'], // Kotlin
    ['purchase_cancelled', 'purchase_cancelled'], // hepsi
    ['network_error', 'network_error'], // hepsi
    ['timeout', 'network_error'], // JS SDK
    ['UNIMPLEMENTED', 'native_module_unavailable'], // Capacitor
    ['UNAVAILABLE', 'native_module_unavailable'], // Capacitor
  ])('yerel %s kodunu %s olarak birleştirir', (nativeCode, expected) => {
    expect(normalizeErrorCode(nativeCode)).toBe(expected);
  });

  it('bilinmeyen sunucu kodunu duruma göre genelleştirir', () => {
    expect(normalizeErrorCode('brand_new_code', 409)).toBe('unexpected_response');
    expect(normalizeErrorCode('brand_new_code', 429)).toBe('rate_limited');
    expect(normalizeErrorCode('brand_new_code')).toBe('unknown_error');
    expect(normalizeErrorCode(null)).toBe('unknown_error');
  });
});

describe('fromNativeError', () => {
  it('data içindeki status, traceId, detail ve fields alanlarını taşır', () => {
    const error = fromNativeError(
      nativeError('validation_failed', 'Monaryo API hatası 422', {
        status: 422,
        traceId: '6a94',
        detail: 'appUserId eksik',
        fields: { appUserId: 'required', bad: 3 },
      }),
    );
    expect(error).toBeInstanceOf(MonaryoError);
    expect(error.code).toBe(MonaryoErrorCode.ValidationFailed);
    expect(error.status).toBe(422);
    expect(error.traceId).toBe('6a94');
    expect(error.detail).toBe('appUserId eksik');
    expect(error.fields).toEqual({ appUserId: 'required' });
    expect(error.message).toBe('Monaryo API hatası 422');
    expect(error.nativeCode).toBe('validation_failed');
  });

  it('Kotlin satın alma iptalini userCancelled olarak işaretler', () => {
    const error = fromNativeError(nativeError('purchase_cancelled', 'iptal'));
    expect(error.userCancelled).toBe(true);
    expect(error.isRetryable).toBe(false);
  });

  it('Android bekleyen ödemeyi payment_pending koduna çevirir ve ham kodu saklar', () => {
    const error = fromNativeError(nativeError('purchase_pending', 'beklemede'));
    expect(error.code).toBe('payment_pending');
    expect(error.nativeCode).toBe('purchase_pending');
  });

  it('data.code değerini Capacitor hata kodundan önce kullanır', () => {
    const error = fromNativeError(nativeError('EUNSPECIFIED', 'x', { code: 'store_unavailable', status: '503' }));
    expect(error.code).toBe('store_unavailable');
    expect(error.status).toBe(503);
    expect(error.isRetryable).toBe(true);
  });

  it('tanınmayan değerleri unknown_error yapar ve MonaryoError değerini değiştirmez', () => {
    expect(fromNativeError('beklenmedik').code).toBe('unknown_error');
    const original = new MonaryoError({ code: 'network_error', message: 'ağ yok' });
    expect(fromNativeError(original)).toBe(original);
    expect(isMonaryoError(original)).toBe(true);
    expect(isMonaryoError(new Error('x'))).toBe(false);
  });
});
