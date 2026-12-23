// Paywall çizicisinin SDK içindeki metinleri (belgenin `strings` bölümünde bulunmayanlar). Metinler sdks/i18n/messages/<dil>.json
// karşılıklarından üretilir (paywall-sdk-translations.ts, sdks/i18n/generate.mjs); 30 dilin hepsi bulunur.
import { normalizeLocaleTag } from './paywall-model.js';

export interface PaywallSdkStrings {
  /** Çıkış anketindeki "Geç" düğmesi (1.5.0). */
  surveySkip: string;
}

export { PAYWALL_SDK_STRINGS, type PaywallSdkLocale } from './paywall-sdk-translations.js';
import { PAYWALL_SDK_STRINGS } from './paywall-sdk-translations.js';

/** Yerel ayarın dil bölümüne göre metinleri seçer (`pt-BR` → `pt`); SDK'da olmayan dil İngilizceye düşer. */
export function paywallSdkStrings(locale: string): PaywallSdkStrings {
  const language = normalizeLocaleTag(locale).split('-')[0]!.toLowerCase();
  return (PAYWALL_SDK_STRINGS as Record<string, PaywallSdkStrings>)[language] ?? PAYWALL_SDK_STRINGS.en;
}
