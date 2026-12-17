// Web satın almasının kullanma kodu (sözleşme 3.16). Biçimi sunucu doğrular.
import { MonaryoError } from './errors.js';

const CODE_PARAM = /[?&#]monaryo_code=([^&#]*)/;

/** Elle yazılan kodu olduğu gibi, uygulamayı açan adresten `monaryo_code` değerini alır. */
export function webRedemptionCode(codeOrUrl: unknown): string {
  const text = typeof codeOrUrl === 'string' ? codeOrUrl.trim() : '';
  const code = CODE_PARAM.exec(text)?.[1] ?? (text.includes('://') ? '' : text);
  if (code === '') {
    throw new MonaryoError({ code: 'validation_failed', status: 0, message: 'Monaryo: kullanma kodu bulunamadı', fields: { code: 'required' } });
  }
  return code;
}
