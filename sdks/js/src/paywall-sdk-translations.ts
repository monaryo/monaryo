// sdks/i18n/generate.mjs üretti; elle düzenlemeyin. Kaynak: sdks/i18n/messages/<dil>.json.
import type { PaywallSdkStrings } from './paywall-sdk-strings.js';

export type PaywallSdkLocale =
  | 'tr'
  | 'en'
  | 'de'
  | 'fr'
  | 'es'
  | 'pt'
  | 'it'
  | 'ar'
  | 'ru'
  | 'ja'
  | 'he'
  | 'nl'
  | 'pl'
  | 'uk'
  | 'ro'
  | 'cs'
  | 'hu'
  | 'el'
  | 'bg'
  | 'sv'
  | 'da'
  | 'nb'
  | 'fi'
  | 'zh'
  | 'ko'
  | 'hi'
  | 'id'
  | 'vi'
  | 'th'
  | 'az';

export const PAYWALL_SDK_STRINGS: Readonly<Record<PaywallSdkLocale, Readonly<PaywallSdkStrings>>> = {
  tr: { surveySkip: 'Geç' },
  en: { surveySkip: 'Skip' },
  de: { surveySkip: 'Überspringen' },
  fr: { surveySkip: 'Passer' },
  es: { surveySkip: 'Omitir' },
  pt: { surveySkip: 'Pular' },
  it: { surveySkip: 'Salta' },
  ar: { surveySkip: 'تخطٍّ' },
  ru: { surveySkip: 'Пропустить' },
  ja: { surveySkip: 'スキップ' },
  he: { surveySkip: 'דילוג' },
  nl: { surveySkip: 'Overslaan' },
  pl: { surveySkip: 'Pomiń' },
  uk: { surveySkip: 'Пропустити' },
  ro: { surveySkip: 'Omite' },
  cs: { surveySkip: 'Přeskočit' },
  hu: { surveySkip: 'Kihagyás' },
  el: { surveySkip: 'Παράλειψη' },
  bg: { surveySkip: 'Пропусни' },
  sv: { surveySkip: 'Hoppa över' },
  da: { surveySkip: 'Spring over' },
  nb: { surveySkip: 'Hopp over' },
  fi: { surveySkip: 'Ohita' },
  zh: { surveySkip: '跳过' },
  ko: { surveySkip: '건너뛰기' },
  hi: { surveySkip: 'छोड़ें' },
  id: { surveySkip: 'Lewati' },
  vi: { surveySkip: 'Bỏ qua' },
  th: { surveySkip: 'ข้าม' },
  az: { surveySkip: 'Keç' },
};
