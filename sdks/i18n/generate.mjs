#!/usr/bin/env node
// SDK'ların yerleşik metinlerini (Customer Center, paywall hata iletileri, dönem adları) tek kaynaktan üretir.
//
// Kaynak: messages/<dil>.json. Her SDK'nın anahtar adları ve yer tutucu biçimi farklı olduğundan bu betik ortak anahtarları
// SDK'nın anahtarlarına eşler. Customer Center'ın Türkçe ve İngilizce metinleri SDK'ların kendi dosyalarındadır (aralarında
// yayımlanmış küçük farklar var); buradaki tr/en dosyaları çeviriye kaynaktır ve yalnız paywall iletilerinde kullanılır.
//
// Yeni dil: messages/ altına dosya ekleyin, LANGUAGES listesini genişletin, betiği çalıştırın. Ardından aynaları
// yenileyin: `node "unity/Tools~/sync-native-sources.mjs"`.
//
// Kullanım: node sdks/i18n/generate.mjs [--check]   (--check yazmaz; üretilen dosya eskiyse 1 ile çıkar)
import { existsSync, readFileSync, readdirSync, writeFileSync } from 'node:fs';
import { dirname, join, relative, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const sdks = resolve(here, '..');

// apps/web/src/i18n/config.ts ile aynı liste ve sıra.
const LANGUAGES = [
  'tr', 'en', 'de', 'fr', 'es', 'pt', 'it', 'ar', 'ru', 'ja', 'he', 'nl', 'pl', 'uk', 'ro',
  'cs', 'hu', 'el', 'bg', 'sv', 'da', 'nb', 'fi', 'zh', 'ko', 'hi', 'id', 'vi', 'th', 'az',
];
const TRANSLATED = LANGUAGES.filter((lang) => lang !== 'tr' && lang !== 'en');
const UNITS = ['day', 'week', 'month', 'year'];
const HEADER = 'sdks/i18n/generate.mjs üretti; elle düzenlemeyin. Kaynak: sdks/i18n/messages/<dil>.json.';

const messages = Object.fromEntries(
  LANGUAGES.map((lang) => [lang, JSON.parse(readFileSync(join(here, 'messages', `${lang}.json`), 'utf8'))]),
);

function validate() {
  const files = readdirSync(join(here, 'messages')).filter((name) => name.endsWith('.json')).map((name) => name.slice(0, -5));
  const extra = files.filter((lang) => !LANGUAGES.includes(lang));
  if (extra.length > 0) throw new Error(`Listede olmayan dil dosyası: ${extra.join(', ')}`);
  const placeholders = (text) => (text.match(/\{\w+\}/g) ?? []).sort().join();
  const reference = messages.en.strings;
  for (const lang of LANGUAGES) {
    const { strings, units, date } = messages[lang];
    if (Object.keys(strings).join() !== Object.keys(reference).join()) throw new Error(`${lang}: anahtarlar en.json ile aynı değil`);
    for (const [key, text] of Object.entries(strings)) {
      if (text.trim() === '') throw new Error(`${lang}.${key}: boş metin`);
      if (placeholders(text) !== placeholders(reference[key])) throw new Error(`${lang}.${key}: yer tutucular farklı`);
    }
    if (!units.name || !units.other) throw new Error(`${lang}: units.name ve units.other zorunlu`);
    for (const [form, values] of Object.entries(units)) {
      if (UNITS.some((unit) => !values[unit])) throw new Error(`${lang}.units.${form}: eksik birim`);
    }
    if (date.months.length !== 12 || !/\{day\}/.test(date.template) || !/\{month\}/.test(date.template) || !/\{year\}/.test(date.template)) {
      throw new Error(`${lang}: date alanı eksik`);
    }
  }
}

// Mağaza adları ve rozetler çevrilmez.
const FIXED = { apple: 'App Store', google: 'Google Play', amazon: 'Amazon Appstore', test: 'Test Store', sandbox: 'Sandbox', testBadge: 'Test' };

const REASONS = {
  'cancel.too_expensive': 'reasonTooExpensive',
  'cancel.not_using': 'reasonNotUsing',
  'cancel.missing_features': 'reasonMissingFeatures',
  'cancel.technical_issues': 'reasonTechnicalIssues',
  'cancel.found_alternative': 'reasonFoundAlternative',
  'cancel.temporary': 'reasonTemporary',
  'cancel.other': 'reasonOther',
  'refund.accidental_purchase': 'reasonAccidental',
  'refund.not_as_expected': 'reasonNotAsExpected',
  'refund.technical_issues': 'reasonTechnicalIssues',
  'refund.forgot_to_cancel': 'reasonForgotToCancel',
  'refund.other': 'reasonOther',
};
const OFFERS = {
  promotional: ['offerDiscountTitle', 'offerDiscountMessage', 'offerDiscountButton'],
  win_back: ['offerWinBackTitle', 'offerWinBackMessage', 'offerDiscountButton'],
  google_offer: ['offerDiscountTitle', 'offerDiscountMessage', 'offerDiscountButton'],
  pause: ['offerPauseTitle', 'offerPauseMessage', 'offerPauseButton'],
  switch_plan: ['offerSwitchTitle', 'offerSwitchMessage', 'offerSwitchButton'],
  support: ['offerSupportTitle', 'offerSupportMessage', 'support'],
  message: ['offerMessageTitle'],
  promotional_access: ['offerExtraTitle', 'offerExtraMessage', 'offerExtraButton'],
};

const withoutEllipsis = (text) => text.replace(/…$/, '');

/** İki cümleyi dilin noktalamasıyla birleştirir. */
function sentences(lang, first, second) {
  if (lang === 'ja' || lang === 'zh') return `${first}。${second}`;
  if (lang === 'hi') return `${first}। ${second}`;
  if (lang === 'th') return `${first} ${second}`;
  return `${first}. ${second}`;
}

/** Swift ve Android'de ortak olan akış, neden ve teklif anahtarları. */
function flowTable(s, offerTypes) {
  const table = {
    'flow.cancel.title': s.cancelFlowTitle,
    'flow.refund.title': s.refundFlowTitle,
    'flow.cancel.continue': s.continueToCancel,
    'flow.refund.continue': s.continueToRefund,
    'flow.back': s.back,
    'flow.next': s.next,
    'flow.comment': s.comment,
    'flow.offer.applied': s.offerApplied,
    'flow.offer.pending': s.offerPending,
    'flow.offer.failed': s.offerFailed,
    'flow.plan.changed': s.planChanged,
    'flow.access.granted': s.accessGranted,
  };
  for (const [id, key] of Object.entries(REASONS)) table[`reason.${id}`] = s[key];
  for (const type of offerTypes) {
    ['title', 'message', 'button'].forEach((part, index) => {
      const key = OFFERS[type][index];
      if (key) table[`offer.${type}.${part}`] = s[key];
    });
  }
  return table;
}

/** Swift ve Android'de aynı adı taşıyan durum, mağaza ve rozet anahtarları. */
function commonTable(s) {
  return {
    'status.active': s.statusActive,
    'status.in_grace_period': s.statusGracePeriod,
    'status.in_billing_retry': s.statusBillingRetry,
    'status.paused': s.statusPaused,
    'status.expired': s.statusExpired,
    'status.revoked': s.statusRevoked,
    'status.unknown': s.statusUnknown,
    'store.apple': FIXED.apple,
    'store.google': FIXED.google,
    'store.amazon': FIXED.amazon,
    'store.stripe': s.storeWeb,
    'store.paddle': s.storeWeb,
    'store.iyzico': s.storeWeb,
    'store.test': FIXED.test,
    'store.unknown': s.storeOther,
    'badge.sandbox': FIXED.sandbox,
    'badge.test': FIXED.testBadge,
    'manage.web_notice': s.webNotice,
    'action.manage': s.manage,
    'action.restore': s.restore,
    'action.refund': s.refund,
    'action.cancel': s.cancel,
    'action.support': s.support,
    'restore.success': s.restoreSucceeded,
    'restore.none': s.restoreNone,
    'restore.failed': s.restoreFailed,
    'support.subject': s.supportSubject,
  };
}

// --- Swift ---

const swiftString = (text) => JSON.stringify(text);

function swiftCustomerCenter() {
  const table = (s) => {
    const entries = {
      title: s.titleSubscriptions,
      'section.purchases': s.sectionPurchases,
      'section.actions': s.sectionActions,
      loading: s.loading,
      'empty.title': s.emptyTitle,
      'empty.message': s.emptyMessage,
      'error.title': s.errorTitle,
      'error.message': s.errorMessage,
      'error.retry': s.retry,
      ...commonTable(s),
      'status.lifetime': s.lifetime,
      'date.renews': s.renewsOn,
      'date.expires': s.expiresOn,
      'date.expired': s.expiredOn,
      'action.close': s.close,
      'action.ok': s.ok,
      'refund.success': s.refundSucceeded,
      'refund.failed': s.refundFailed,
      'refund.unavailable': s.refundUnavailable,
      'manage.failed': s.manageFailed,
      ...flowTable(s, Object.keys(OFFERS)),
    };
    return Object.entries(entries)
      .map(([key, text]) => `        ${swiftString(key)}: ${swiftString(text.replace(/\{(\w+)\}/g, '{{$1}}'))},`)
      .join('\n');
  };
  return `// ${HEADER}

extension CustomerCenterStrings {
    /// Türkçe ve İngilizce dışındaki dillerin metinleri; dil tabloda yoksa \`nil\`.
    static func translation(for language: String) -> [String: String]? {
        switch language {
${TRANSLATED.map((lang) => `        case "${lang}": return ${lang}Table`).join('\n')}
        default: return nil
        }
    }

${TRANSLATED.map((lang) => `    private static let ${lang}Table: [String: String] = [\n${table(messages[lang].strings)}\n    ]`).join('\n\n')}
}
`;
}

function swiftPaywall() {
  const fields = {
    playVideo: 'playVideo',
    pauseVideo: 'pauseVideo',
    close: 'close',
    surveySkip: 'surveySkip',
    unavailable: 'paywallUnavailable',
    purchaseFailed: 'purchaseFailed',
    restoreFailed: 'restoreFailed',
    paymentPending: 'paymentPending',
    networkError: 'networkError',
    purchasesNotAllowed: 'purchasesNotAllowed',
    productUnavailable: 'productUnavailable',
  };
  const entry = (lang) => {
    const s = messages[lang].strings;
    const args = Object.entries(fields).map(([field, key]) => `            ${field}: ${swiftString(s[key])}`);
    return `        "${lang}": PaywallStrings(\n${args.join(',\n')}\n        ),`;
  };
  return `// ${HEADER}

extension PaywallStrings {
    static let table: [String: PaywallStrings] = [
${LANGUAGES.map(entry).join('\n')}
    ]
}
`;
}

// --- Android ---

const kotlinString = (text) => JSON.stringify(text).replaceAll('$', '\\$');

function androidCustomerCenter() {
  const table = (s) => {
    const entries = {
      title: s.titleSubscription,
      loading: withoutEllipsis(s.loading),
      'error.title': s.errorTitle,
      'error.message': s.errorMessage,
      retry: s.retry,
      close: s.close,
      'section.subscriptions': s.sectionActive,
      'empty.title': s.emptyTitle,
      'empty.message': s.emptyMessage,
      ...commonTable(s),
      renews: s.renewsOn,
      expires: s.expiresOn,
      no_expiration: s.lifetime,
      'manage.amazon_notice': s.amazonNotice,
      ...flowTable(s, Object.keys(OFFERS).filter((type) => type !== 'promotional' && type !== 'win_back')),
    };
    return Object.entries(entries).map(([key, text]) => `        ${kotlinString(key)} to ${kotlinString(text)},`).join('\n');
  };
  return `// ${HEADER}
package com.monaryo.internal

/** Customer Center'ın Türkçe ve İngilizce dışındaki metinleri. Yalnız istenen dilin tablosu kurulur. */
internal object CustomerCenterTranslations {
    val LANGUAGES: Set<String> = setOf(
${TRANSLATED.map((lang) => `        "${lang}",`).join('\n')}
    )

    fun table(language: String): Map<String, String>? = when (language) {
${TRANSLATED.map((lang) => `        "${lang}" -> ${lang}()`).join('\n')}
        else -> null
    }

${TRANSLATED.map((lang) => `    private fun ${lang}(): Map<String, String> = mapOf(\n${table(messages[lang].strings)}\n    )`).join('\n\n')}
}
`;
}

// Bu dillerin paywall metinleri PaywallStrings.kt ve paywall_sdk_strings.dart içinde elle yazılmıştır.
const ANDROID_PAYWALL = ['tr', 'en', 'de', 'fr', 'es', 'it', 'pt', 'nl', 'ru', 'ja', 'zh', 'ko', 'ar'];
const FLUTTER_PAYWALL = ['tr', 'en', 'de', 'fr', 'es', 'it', 'pt', 'ar'];

function androidPaywall() {
  const languages = LANGUAGES.filter((lang) => !ANDROID_PAYWALL.includes(lang));
  const list = (values) => `listOf(${UNITS.map((unit) => kotlinString(values[unit])).join(', ')})`;
  const entry = (lang) => {
    const { strings: s, units } = messages[lang];
    const forms = ['one', 'two', 'few'].filter((form) => units[form]).map((form) => `                ${form} = ${list(units[form])},\n`).join('');
    return `        "${lang}" -> PaywallSdkStrings.translated(
            names = ${list(units.name)},
            forms = PluralForms(
                language = "${lang}",
                other = ${list(units.other)},
${forms}            ),
            purchaseFailed = ${kotlinString(s.purchaseFailed)},
            restoreFailed = ${kotlinString(s.restoreFailed)},
            processing = ${kotlinString(s.processing)},
            playVideo = ${kotlinString(s.playVideo)},
            pauseVideo = ${kotlinString(s.pauseVideo)},
            surveySkip = ${kotlinString(s.surveySkip)},
        )`;
  };
  return `// ${HEADER}
package com.monaryo.internal

/** [PaywallSdkStrings] tablosunda elle yazılmamış dillerin metinleri; dil yoksa \`null\`. */
internal object PaywallTranslations {
    fun strings(language: String): PaywallSdkStrings? = when (language) {
${languages.map(entry).join('\n')}
        else -> null
    }
}
`;
}

// --- JavaScript ---

function jsCustomerCenter() {
  const table = (s) => {
    const entries = {
      title: s.titleMySubscription,
      close: s.close,
      loading: s.loadingDetails,
      errorTitle: s.errorTitle,
      errorMessage: s.errorMessage,
      retry: s.retry,
      emptyTitle: s.emptyTitle,
      emptyMessage: s.emptyMessage,
      subscriptionsHeading: s.titleSubscriptions,
      entitlementsHeading: s.sectionEntitlements,
      statusActive: s.statusActive,
      statusInGracePeriod: s.statusGracePeriod,
      statusInBillingRetry: s.statusBillingRetry,
      statusPaused: s.statusPaused,
      statusExpired: s.statusExpired,
      statusRevoked: s.statusRevoked,
      renewsOn: s.renewsOn,
      expiresOn: s.expiresOn,
      noExpiration: s.lifetime,
      badgeSandbox: FIXED.sandbox,
      badgeTest: FIXED.testBadge,
      storeApple: FIXED.apple,
      storeGoogle: FIXED.google,
      storeAmazon: FIXED.amazon,
      storeStripe: s.storeWeb,
      storeWeb: s.storeWeb,
      storeTest: FIXED.test,
      manageSubscription: s.manage,
      manageWebSubscription: s.manageWeb,
      webManagementNotice: s.webNotice,
      manageFailed: s.manageFailed,
      restorePurchases: s.restore,
      restoring: s.restoring,
      restoreSucceeded: s.restoreUpdated,
      restoreFailed: s.restoreFailed,
      contactSupport: s.support,
      supportEmailSubject: s.supportSubject,
      cancelSubscription: s.cancel,
      requestRefund: s.refund,
      cancelFlowTitle: s.cancelFlowTitle,
      refundFlowTitle: s.refundFlowTitle,
      continueToCancel: s.continueToCancel,
      continueToRefund: s.continueToRefund,
      flowBack: s.back,
      flowNext: s.next,
      flowComment: s.comment,
      flowOfferFailed: s.offerFailed,
      flowAccessGranted: s.accessGranted,
    };
    const quote = (text) => `'${text.replaceAll('\\', '\\\\').replaceAll("'", "\\'")}'`;
    const lines = Object.entries(entries).map(([key, text]) => `    ${key}: ${quote(text)},`);
    lines.push('    flowReasons: {', ...Object.entries(REASONS).map(([id, key]) => `      '${id}': ${quote(s[key])},`), '    },');
    lines.push('    flowOffers: {');
    for (const type of ['pause', 'support', 'message', 'promotional_access']) {
      const [title, message, button] = OFFERS[type].map((key) => quote(s[key]));
      lines.push(`      ${type}: { title: ${title}, message: ${message ?? "''"}, button: ${button ?? "''"} },`);
    }
    lines.push('    },');
    return lines.join('\n');
  };
  return `// ${HEADER}
import type { CustomerCenterStrings } from './customer-center-model.js';

/** Türkçe ve İngilizce dışında metni bulunan diller. */
export type CustomerCenterTranslatedLocale =
${TRANSLATED.map((lang) => `  | '${lang}'`).join('\n')};

export const CUSTOMER_CENTER_TRANSLATIONS: Readonly<Record<CustomerCenterTranslatedLocale, Readonly<CustomerCenterStrings>>> = {
${TRANSLATED.map((lang) => `  ${lang}: {\n${table(messages[lang].strings)}\n  },`).join('\n')}
};
`;
}

// --- Flutter ---

const dartString = (text) => `'${text.replaceAll('\\', '\\\\').replaceAll("'", "\\'").replaceAll('$', '\\$')}'`;

function flutterCustomerCenter() {
  const entry = (lang) => {
    const { strings: s, date } = messages[lang];
    const fields = {
      languageCode: lang,
      title: s.titleMySubscription,
      activeHeader: s.sectionActive,
      pastHeader: s.sectionPast,
      emptyTitle: s.emptyTitle,
      emptyMessage: s.emptyMessage,
      loading: withoutEllipsis(s.loadingDetails),
      loadFailed: sentences(lang, s.errorTitle, s.errorMessage),
      retry: s.retry,
      close: s.close,
      manageSubscription: s.manage,
      restorePurchases: s.restore,
      restoreSucceeded: s.restoreSucceeded,
      restoreNothingFound: s.restoreNone,
      restoreFailed: s.restoreFailed,
      contactSupport: s.support,
      supportEmailSubject: s.supportSubject,
      statusActive: s.statusActive,
      statusInGracePeriod: s.statusGracePeriod,
      statusInBillingRetry: s.statusBillingRetry,
      statusPaused: s.statusPaused,
      statusExpired: s.statusExpired,
      statusRevoked: s.statusRevoked,
      statusUnknown: s.statusUnknown,
      renewsOn: s.renewsOn,
      expiresOn: s.expiresOn,
      expiredOn: s.expiredOn,
      lifetime: s.lifetime,
      storeApple: FIXED.apple,
      storeGoogle: FIXED.google,
      storeStripe: s.storeWeb,
      storeTest: FIXED.test,
      storeUnknown: s.storeOther,
      sandboxBadge: FIXED.sandbox,
      testBadge: FIXED.testBadge,
      storeWeb: s.storeWeb,
      manageWebSubscription: s.manageWeb,
      webManagementNotice: s.webNotice,
      manageFailed: s.manageFailed,
      amazonManagementNotice: s.amazonNotice,
      cancelSubscription: s.cancel,
      requestRefund: s.refund,
      cancelFlowTitle: s.cancelFlowTitle,
      refundFlowTitle: s.refundFlowTitle,
      continueToCancel: s.continueToCancel,
      continueToRefund: s.continueToRefund,
      flowBack: s.back,
      flowNext: s.next,
      flowComment: s.comment,
      flowOfferApplied: s.offerApplied,
      flowOfferPending: s.offerPending,
      flowOfferFailed: s.offerFailed,
      flowPlanChanged: s.planChanged,
      flowAccessGranted: s.accessGranted,
      dateTemplate: date.template,
    };
    const offers = Object.entries(OFFERS).map(([type, keys]) => {
      const args = ['title', 'message', 'button'].slice(0, keys.length).map((part, index) => `        ${part}: ${dartString(s[keys[index]])},\n`);
      return `      '${type}': CustomerCenterOfferStrings(\n${args.join('')}      ),`;
    });
    return `  '${lang}': CustomerCenterStrings(
${Object.entries(fields).map(([name, text]) => `    ${name}: ${dartString(text)},`).join('\n')}
    months: <String>[${date.months.map(dartString).join(', ')}],
    flowReasons: <String, String>{
${Object.entries(REASONS).map(([id, key]) => `      '${id}': ${dartString(s[key])},`).join('\n')}
    },
    flowOffers: <String, CustomerCenterOfferStrings>{
${offers.join('\n')}
    },
  ),`;
  };
  return `// ${HEADER}
// dart format off
import 'customer_center_strings.dart';

/// Customer Center'ın Türkçe ve İngilizce dışındaki metinleri; anahtar dil
/// kodudur.
const Map<String, CustomerCenterStrings> customerCenterTranslations = <String, CustomerCenterStrings>{
${TRANSLATED.map(entry).join('\n')}
};
`;
}

function flutterPaywall() {
  const languages = LANGUAGES.filter((lang) => !FLUTTER_PAYWALL.includes(lang));
  const entry = (lang) => {
    const { strings: s, units } = messages[lang];
    // Kayıttaki ikinci değer, çoğul biçimin sayısız yazımıdır.
    const names = UNITS.map(
      (unit) => `      PeriodUnit.${unit}: (${dartString(units.name[unit])}, ${dartString(units.other[unit].replace('{count}', '').trim())}),`,
    );
    const forms = ['one', 'two', 'few', 'other']
      .filter((form) => units[form])
      .map((form) => `      '${form}': <String>[${UNITS.map((unit) => dartString(units[form][unit])).join(', ')}],`);
    return `  '${lang}': PaywallSdkStrings._(
    languageCode: '${lang}',
    units: <PeriodUnit, (String, String)>{
${names.join('\n')}
    },
    forms: <String, List<String>>{
${forms.join('\n')}
    },
    errorGeneric: ${dartString(s.genericError)},
    paymentPending: ${dartString(s.paymentPending)},
    unavailable: ${dartString(s.paywallUnavailable)},
    close: ${dartString(s.close)},
    cancelCheckout: ${dartString(s.cancelPayment)},
    surveySkip: ${dartString(s.surveySkip)},
  ),`;
  };
  return `// ${HEADER}
// dart format off
part of 'paywall_sdk_strings.dart';

/// [PaywallSdkStrings] içinde elle yazılmamış dillerin metinleri.
const Map<String, PaywallSdkStrings> _translations = <String, PaywallSdkStrings>{
${languages.map(entry).join('\n')}
};
`;
}

// JS paywall çizicisinin SDK metinleri (belgede olmayanlar); arayüz ve seçim işlevi paywall-sdk-strings.ts içindedir.
function jsPaywall() {
  const entry = (lang) => `  ${lang}: { surveySkip: ${JSON.stringify(messages[lang].strings.surveySkip).replaceAll("'", "\\'").replace(/^"|"$/g, "'")} },`;
  return `// ${HEADER}
import type { PaywallSdkStrings } from './paywall-sdk-strings.js';

export type PaywallSdkLocale =
${LANGUAGES.map((lang) => `  | '${lang}'`).join('\n')};

export const PAYWALL_SDK_STRINGS: Readonly<Record<PaywallSdkLocale, Readonly<PaywallSdkStrings>>> = {
${LANGUAGES.map(entry).join('\n')}
};
`;
}

validate();

const android = 'android/monaryo/src/main/kotlin/com/monaryo/internal';
const outputs = {
  'swift/Sources/MonaryoSwift/CustomerCenter/CustomerCenterTranslations.swift': swiftCustomerCenter(),
  'swift/Sources/MonaryoSwift/Paywall/PaywallTranslations.swift': swiftPaywall(),
  [`${android}/CustomerCenterTranslations.kt`]: androidCustomerCenter(),
  [`${android}/PaywallTranslations.kt`]: androidPaywall(),
  'js/src/customer-center-translations.ts': jsCustomerCenter(),
  'js/src/paywall-sdk-translations.ts': jsPaywall(),
  'flutter/lib/src/customer_center/customer_center_translations.dart': flutterCustomerCenter(),
  'flutter/lib/src/paywall/paywall_sdk_translations.dart': flutterPaywall(),
};

const check = process.argv.includes('--check');
const stale = [];
for (const [path, content] of Object.entries(outputs)) {
  const target = join(sdks, path);
  if (existsSync(target) && readFileSync(target, 'utf8') === content) continue;
  stale.push(path);
  if (!check) writeFileSync(target, content);
}
if (check && stale.length > 0) {
  console.error(`[monaryo] Eski kalan dosyalar (node ${relative(process.cwd(), fileURLToPath(import.meta.url))} çalıştırın):\n${stale.join('\n')}`);
  process.exit(1);
}
console.log(`[monaryo] ${LANGUAGES.length} dil, ${Object.keys(messages.en.strings).length} metin; ${check ? 'üretilen dosyalar güncel' : `${stale.length} dosya yazıldı`}.`);
