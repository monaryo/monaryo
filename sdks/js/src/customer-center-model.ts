// Customer Center'ın DOM'dan bağımsız görüntü modeli: durum, abonelik satırları, görünür eylemler, yerleşik metinler
// ve açık/koyu palet. Çizici (customer-center-render.ts) bu modeli kullanır; özel arayüzler doğrudan kullanabilir.
import { CUSTOMER_CENTER_TRANSLATIONS } from './customer-center-translations.js';
import type { CustomerCenterTranslatedLocale } from './customer-center-translations.js';
import { isRtlLocale, normalizeLocaleTag } from './paywall-model.js';
import type { CustomerCenterConfig, CustomerCenterTarget, CustomerInfo, Store, SubscriptionStatus } from './types.js';
import { isWebStore } from './web-product.js';

/** SDK'nın içinde metni bulunan diller. Listede olmayan dilde `en` kullanılır. */
export type CustomerCenterLocale = 'tr' | 'en' | CustomerCenterTranslatedLocale;

export type CustomerCenterColorScheme = 'light' | 'dark';

/** Customer Center metinleri. `{date}` ve `{appUserId}` yer tutucuları doldurulur. */
export interface CustomerCenterStrings {
  title: string;
  close: string;
  loading: string;
  errorTitle: string;
  errorMessage: string;
  retry: string;
  emptyTitle: string;
  emptyMessage: string;
  subscriptionsHeading: string;
  entitlementsHeading: string;
  statusActive: string;
  statusInGracePeriod: string;
  statusInBillingRetry: string;
  statusPaused: string;
  statusExpired: string;
  statusRevoked: string;
  /** Ör. `Yenilenme: {date}`. */
  renewsOn: string;
  /** Ör. `Bitiş: {date}`. */
  expiresOn: string;
  noExpiration: string;
  badgeSandbox: string;
  badgeTest: string;
  storeApple: string;
  storeGoogle: string;
  storeAmazon: string;
  storeStripe: string;
  /** Stripe dışındaki web ödeme sağlayıcıları (Paddle, iyzico). */
  storeWeb: string;
  storeTest: string;
  manageSubscription: string;
  /** Web aboneliğinin yönetim düğmesi (`getWebManagementUrl` verilince). */
  manageWebSubscription: string;
  /** Web aboneliği var, ama yönetim bağlantısı yok. */
  webManagementNotice: string;
  manageFailed: string;
  restorePurchases: string;
  restoring: string;
  restoreSucceeded: string;
  restoreFailed: string;
  contactSupport: string;
  /** Destek e-postasının konu satırı; ör. `Destek talebi ({appUserId})`. */
  supportEmailSubject: string;
  /** İptal akışını başlatan düğme; yalnız konsolda akış açıksa gösterilir (sözleşme 3.14). */
  cancelSubscription: string;
  requestRefund: string;
  cancelFlowTitle: string;
  refundFlowTitle: string;
  continueToCancel: string;
  continueToRefund: string;
  flowBack: string;
  flowNext: string;
  flowComment: string;
  flowOfferFailed: string;
  flowAccessGranted: string;
  /** Anket nedenlerinin hazır metinleri: `<akış>.<neden>` (ör. `cancel.too_expensive`). Konsoldaki metin önce gelir. */
  flowReasons: Readonly<Record<string, string>>;
  /** Teklif türlerinin hazır metinleri. Konsoldaki metin önce gelir. */
  flowOffers: Readonly<Record<string, { title: string; message: string; button: string }>>;
}

/** Dilin metinleri ve uygulamanın geçersiz kıldıkları; iç içe tablolar anahtar bazında birleşir. */
export function resolveCustomerCenterStrings(
  locale: CustomerCenterLocale,
  overrides: Partial<CustomerCenterStrings> = {},
): CustomerCenterStrings {
  const base = CUSTOMER_CENTER_STRINGS[locale];
  return {
    ...base,
    ...overrides,
    flowReasons: { ...base.flowReasons, ...overrides.flowReasons },
    flowOffers: { ...base.flowOffers, ...overrides.flowOffers },
  };
}

export const CUSTOMER_CENTER_STRINGS: Readonly<Record<CustomerCenterLocale, Readonly<CustomerCenterStrings>>> = {
  tr: {
    title: 'Aboneliğim',
    close: 'Kapat',
    loading: 'Abonelik bilgileri yükleniyor…',
    errorTitle: 'Abonelik bilgileri alınamadı',
    errorMessage: 'Bağlantınızı kontrol edip yeniden deneyin.',
    retry: 'Yeniden dene',
    emptyTitle: 'Etkin aboneliğiniz yok',
    emptyMessage: 'Satın aldığınız bir abonelik görünmüyorsa satın alımlarınızı geri yükleyin.',
    subscriptionsHeading: 'Abonelikler',
    entitlementsHeading: 'Etkin haklar',
    statusActive: 'Etkin',
    statusInGracePeriod: 'Ödeme bekleniyor (ek süre)',
    statusInBillingRetry: 'Ödeme sorunu',
    statusPaused: 'Duraklatıldı',
    statusExpired: 'Süresi doldu',
    statusRevoked: 'İptal edildi',
    renewsOn: 'Yenilenme: {date}',
    expiresOn: 'Bitiş: {date}',
    noExpiration: 'Süresiz',
    badgeSandbox: 'Sandbox',
    badgeTest: 'Test',
    storeApple: 'App Store',
    storeGoogle: 'Google Play',
    storeAmazon: 'Amazon Appstore',
    storeStripe: 'Web',
    storeWeb: 'Web',
    storeTest: 'Test Store',
    manageSubscription: 'Aboneliği yönet',
    manageWebSubscription: 'Web aboneliğini yönet',
    webManagementNotice: 'Bu abonelik web üzerinden satın alındı. İptal etmek ya da kartınızı değiştirmek için web sitesindeki hesabınızı kullanın veya destekle iletişime geçin.',
    manageFailed: 'Yönetim sayfası açılamadı. Lütfen yeniden deneyin.',
    restorePurchases: 'Satın alımları geri yükle',
    restoring: 'Satın alımlar geri yükleniyor…',
    restoreSucceeded: 'Satın alımlarınız güncellendi.',
    restoreFailed: 'Satın alımlar geri yüklenemedi. Lütfen yeniden deneyin.',
    contactSupport: 'Destekle iletişime geç',
    supportEmailSubject: 'Destek talebi ({appUserId})',
    cancelSubscription: 'Aboneliği iptal et',
    requestRefund: 'İade iste',
    cancelFlowTitle: 'Neden iptal etmek istiyorsunuz?',
    refundFlowTitle: 'Neden iade istiyorsunuz?',
    continueToCancel: 'İptal etmeye devam et',
    continueToRefund: 'İade istemeye devam et',
    flowBack: 'Geri',
    flowNext: 'İleri',
    flowComment: 'Eklemek istediğiniz bir şey var mı? (isteğe bağlı)',
    flowOfferFailed: 'Teklif uygulanamadı. Yeniden deneyebilir ya da devam edebilirsiniz.',
    flowAccessGranted: 'Hesabınıza ek süre tanımlandı.',
    flowReasons: {
      'cancel.too_expensive': 'Çok pahalı',
      'cancel.not_using': 'Yeterince kullanmıyorum',
      'cancel.missing_features': 'Aradığım özellik yok',
      'cancel.technical_issues': 'Teknik sorun yaşıyorum',
      'cancel.found_alternative': 'Başka bir uygulama buldum',
      'cancel.temporary': 'Yalnız kısa süre lazımdı',
      'cancel.other': 'Başka bir neden',
      'refund.accidental_purchase': 'Yanlışlıkla satın aldım',
      'refund.not_as_expected': 'Beklediğim gibi değil',
      'refund.technical_issues': 'Teknik sorun yaşıyorum',
      'refund.forgot_to_cancel': 'İptal etmeyi unuttum',
      'refund.other': 'Başka bir neden',
    },
    flowOffers: {
      pause: {
        title: 'Ara vermek ister misiniz?',
        message: 'Aboneliğinizi iptal etmek yerine bir süre duraklatabilirsiniz.',
        button: 'Duraklatmayı aç',
      },
      support: {
        title: 'Yardımcı olabiliriz',
        message: 'Yaşadığınız sorunu bize yazın, çözmek için elimizden geleni yapalım.',
        button: 'Desteğe yaz',
      },
      message: {
        title: 'Bilmenizi isteriz',
        message: '',
        button: '',
      },
      promotional_access: {
        title: 'Size ek süre verelim',
        message: 'İade yerine ücretsiz ek erişim alabilirsiniz.',
        button: 'Ek süreyi al',
      },
    },
  },
  en: {
    title: 'My subscription',
    close: 'Close',
    loading: 'Loading subscription details…',
    errorTitle: 'Couldn’t load your subscription',
    errorMessage: 'Check your connection and try again.',
    retry: 'Try again',
    emptyTitle: 'No active subscription',
    emptyMessage: 'If a subscription you purchased is missing, restore your purchases.',
    subscriptionsHeading: 'Subscriptions',
    entitlementsHeading: 'Active entitlements',
    statusActive: 'Active',
    statusInGracePeriod: 'Payment pending (grace period)',
    statusInBillingRetry: 'Billing issue',
    statusPaused: 'Paused',
    statusExpired: 'Expired',
    statusRevoked: 'Revoked',
    renewsOn: 'Renews on {date}',
    expiresOn: 'Expires on {date}',
    noExpiration: 'No expiration',
    badgeSandbox: 'Sandbox',
    badgeTest: 'Test',
    storeApple: 'App Store',
    storeGoogle: 'Google Play',
    storeAmazon: 'Amazon Appstore',
    storeStripe: 'Web',
    storeWeb: 'Web',
    storeTest: 'Test Store',
    manageSubscription: 'Manage subscription',
    manageWebSubscription: 'Manage web subscription',
    webManagementNotice: 'This subscription was purchased on the web. To cancel it or change your card, use your account on the website or contact support.',
    manageFailed: 'Couldn’t open the management page. Please try again.',
    restorePurchases: 'Restore purchases',
    restoring: 'Restoring purchases…',
    restoreSucceeded: 'Your purchases are up to date.',
    restoreFailed: 'Couldn’t restore purchases. Please try again.',
    contactSupport: 'Contact support',
    supportEmailSubject: 'Support request ({appUserId})',
    cancelSubscription: 'Cancel subscription',
    requestRefund: 'Request a refund',
    cancelFlowTitle: 'Why do you want to cancel?',
    refundFlowTitle: 'Why do you want a refund?',
    continueToCancel: 'Continue to cancel',
    continueToRefund: 'Continue to refund',
    flowBack: 'Back',
    flowNext: 'Next',
    flowComment: 'Anything to add? (optional)',
    flowOfferFailed: 'The offer couldn’t be applied. You can try again or continue.',
    flowAccessGranted: 'Extra access has been added to your account.',
    flowReasons: {
      'cancel.too_expensive': 'Too expensive',
      'cancel.not_using': 'I don’t use it enough',
      'cancel.missing_features': 'Missing a feature I need',
      'cancel.technical_issues': 'Technical issues',
      'cancel.found_alternative': 'Found another app',
      'cancel.temporary': 'I only needed it for a while',
      'cancel.other': 'Another reason',
      'refund.accidental_purchase': 'I bought it by accident',
      'refund.not_as_expected': 'Not what I expected',
      'refund.technical_issues': 'Technical issues',
      'refund.forgot_to_cancel': 'I forgot to cancel',
      'refund.other': 'Another reason',
    },
    flowOffers: {
      pause: {
        title: 'Want to take a break?',
        message: 'You can pause your subscription for a while instead of cancelling.',
        button: 'Pause subscription',
      },
      support: {
        title: 'We can help',
        message: 'Tell us what went wrong and we will do our best to fix it.',
        button: 'Contact support',
      },
      message: {
        title: 'Good to know',
        message: '',
        button: '',
      },
      promotional_access: {
        title: 'Let us give you extra time',
        message: 'You can get free extra access instead of a refund.',
        button: 'Get extra time',
      },
    },
  },
  ...CUSTOMER_CENTER_TRANSLATIONS,
};

/** Customer Center paleti; değerler `#RRGGBB`. */
export interface CustomerCenterPalette {
  background: string;
  surface: string;
  text: string;
  secondaryText: string;
  accent: string;
  onAccent: string;
  border: string;
  success: string;
  danger: string;
}

export const CUSTOMER_CENTER_PALETTES: Readonly<Record<CustomerCenterColorScheme, Readonly<CustomerCenterPalette>>> = {
  light: {
    background: '#FFFFFF',
    surface: '#F4F5F7',
    text: '#14151A',
    secondaryText: '#55586A',
    accent: '#3448C5',
    onAccent: '#FFFFFF',
    border: '#D9DBE3',
    success: '#1F7A35',
    danger: '#B42318',
  },
  dark: {
    background: '#121318',
    surface: '#1D1F26',
    text: '#F3F4F7',
    secondaryText: '#A9ACBA',
    accent: '#8C9EFF',
    onAccent: '#0D0E12',
    border: '#30333D',
    success: '#6FCF86',
    danger: '#FF8A80',
  },
};

/** Çizicinin içinde bulunduğu durum. */
export type CustomerCenterState =
  | { status: 'loading' }
  | { status: 'error'; error?: unknown }
  | { status: 'loaded'; customerInfo: CustomerInfo };

export type CustomerCenterRestoreState = 'idle' | 'inProgress' | 'succeeded' | 'failed';

export interface CustomerCenterModelOptions {
  /** İstenen yerel ayar(lar); ilk etiketin dili kullanılır, SDK'da yoksa İngilizce. Varsayılan `en`. */
  locale?: string | readonly string[] | undefined;
  /** Seçilen dilin metinlerini geçersiz kılar. */
  strings?: Partial<CustomerCenterStrings> | undefined;
  /** Destek e-postası; verilirse `mailto:` bağlantısı (konu satırında `appUserId`). */
  supportEmail?: string | null | undefined;
  /** Destek adresi (yalnız `https`); e-posta yoksa kullanılır. */
  supportUrl?: string | null | undefined;
  /** E-posta konusu için kimlik; verilmezse `customerInfo.appUserId`. */
  appUserId?: string | null | undefined;
  restoreState?: CustomerCenterRestoreState | undefined;
  /** Uygulama web aboneliği için yönetim adresi verebiliyor mu? Varsayılan `false`. */
  canManageWebSubscription?: boolean | undefined;
  /** Yönetim adresinin durumu (`getWebManagementUrl` çağrısı). */
  manageState?: 'idle' | 'inProgress' | 'failed' | undefined;
  /** Konsoldaki iptal ve iade akışı; verilirse ve akış açıksa `cancel` ve `refund` eylemleri gösterilir (sözleşme 3.14). */
  centerConfig?: CustomerCenterConfig | null | undefined;
  /** Varsayılan `light`. */
  colorScheme?: CustomerCenterColorScheme | undefined;
  /** Tarih biçimlendirme saat dilimi (IANA). Varsayılan: cihazın saat dilimi. */
  timeZone?: string | undefined;
  /** Kapatma düğmesi gösterilsin mi? Varsayılan `false`. */
  closeButton?: boolean | undefined;
}

export interface CustomerCenterSubscriptionRow {
  productId: string;
  title: string;
  status: SubscriptionStatus;
  statusLabel: string;
  /** Yenilenme ya da bitiş tarihi metni; tarih yoksa `null`. */
  dateLabel: string | null;
  store: Store;
  storeLabel: string;
  /** `Test` (Test Store) ya da `Sandbox`; üretim işleminde `null`. */
  badge: string | null;
}

export interface CustomerCenterEntitlementRow {
  identifier: string;
  productId: string;
  dateLabel: string;
  storeLabel: string;
  badge: string | null;
}

export type CustomerCenterActionId = 'manage' | 'manageWeb' | 'cancel' | 'restore' | 'refund' | 'support' | 'retry';

export interface CustomerCenterAction {
  id: CustomerCenterActionId;
  label: string;
  /** `manage` için `managementUrl`, `support` için `mailto:` ya da `https` adresi; düğme eylemlerinde `null`. */
  url: string | null;
  disabled: boolean;
  /** Yalnız `cancel` ve `refund`: akışın konusu olan satın alım. */
  target?: CustomerCenterTarget;
}

export interface CustomerCenterModel {
  locale: CustomerCenterLocale;
  /** Biçimlendirmede kullanılan BCP 47 etiketi (ör. `tr-TR`, `en-GB`). */
  formattingLocale: string;
  dir: 'ltr' | 'rtl';
  colorScheme: CustomerCenterColorScheme;
  palette: CustomerCenterPalette;
  /** Kök öğeye uygulanacak CSS değişkenleri (`--monaryo-cc-*`). */
  cssVariables: Record<string, string>;
  title: string;
  /** Kapatma düğmesinin etiketi; düğme yoksa `null`. */
  closeLabel: string | null;
  status: 'loading' | 'error' | 'empty' | 'loaded';
  /** Yükleniyor, hata ve boş durumlarının metni; listede `null`. */
  message: { title: string; body: string | null } | null;
  subscriptionsHeading: string;
  entitlementsHeading: string;
  subscriptions: CustomerCenterSubscriptionRow[];
  entitlements: CustomerCenterEntitlementRow[];
  actions: CustomerCenterAction[];
  /** Web aboneliği olup yönetim bağlantısı olmadığında gösterilen açıklama; diğer durumlarda `null`. */
  webManagementNotice: string | null;
  /** Geri yükleme ve yönetim adresi sonucunun canlı bölge metni. */
  restoreMessage: { text: string; tone: 'info' | 'success' | 'error' } | null;
}

const ACTIVE_STATUSES: readonly SubscriptionStatus[] = ['active', 'in_grace_period', 'in_billing_retry', 'paused'];
const RENEWING_STATUSES: readonly SubscriptionStatus[] = ['active', 'in_grace_period', 'in_billing_retry'];
const EMAIL_PATTERN = /^[^\s@<>()"',;:]+@[^\s@<>()"',;:]+\.[^\s@<>()"',;:]+$/;

function tagsOf(requested: string | readonly string[] | undefined): string[] {
  const tags = typeof requested === 'string' ? [requested] : [...(requested ?? [])];
  return tags.filter((tag) => typeof tag === 'string' && tag.trim() !== '').map(normalizeLocaleTag);
}

/** Eski ya da yakın dil kodları. */
const LOCALE_ALIASES = new Map<string, CustomerCenterLocale>([['iw', 'he'], ['in', 'id'], ['no', 'nb'], ['nn', 'nb'], ['mo', 'ro']]);

/** Normalleştirilmiş etiketin SDK'daki dili (ör. `pt-BR` → `pt`, `iw` → `he`). */
function supportedLanguageOf(tag: string): CustomerCenterLocale | undefined {
  const language = tag.split('-')[0]!;
  const alias = LOCALE_ALIASES.get(language);
  if (alias !== undefined) return alias;
  return Object.prototype.hasOwnProperty.call(CUSTOMER_CENTER_STRINGS, language) ? (language as CustomerCenterLocale) : undefined;
}

/** İlk istenen etiketin dili; SDK'da metni yoksa `en`. */
export function selectCustomerCenterLocale(requested?: string | readonly string[]): CustomerCenterLocale {
  const first = tagsOf(requested)[0];
  return first === undefined ? 'en' : (supportedLanguageOf(first) ?? 'en');
}

/** Abonelik durumunun yerelleştirilmiş etiketi. Bilinmeyen durumlar olduğu gibi döner. */
export function subscriptionStatusLabel(status: SubscriptionStatus, strings: CustomerCenterStrings): string {
  switch (status) {
    case 'active':
      return strings.statusActive;
    case 'in_grace_period':
      return strings.statusInGracePeriod;
    case 'in_billing_retry':
      return strings.statusInBillingRetry;
    case 'paused':
      return strings.statusPaused;
    case 'expired':
      return strings.statusExpired;
    case 'revoked':
      return strings.statusRevoked;
    default:
      return String(status);
  }
}

function storeLabel(store: Store, strings: CustomerCenterStrings): string {
  switch (store) {
    case 'apple':
      return strings.storeApple;
    case 'google':
      return strings.storeGoogle;
    case 'amazon':
      return strings.storeAmazon;
    case 'stripe':
      return strings.storeStripe;
    case 'paddle':
    case 'iyzico':
      return strings.storeWeb;
    case 'test':
      return strings.storeTest;
    default:
      return String(store);
  }
}

const REFUND_URLS: Readonly<Partial<Record<string, string>>> = {
  // Apple'ın ve Google'ın iade isteği sayfaları.
  apple: 'https://reportaproblem.apple.com/',
  google: 'https://support.google.com/googleplay/answer/15574897',
};

/** Mağazanın iade isteği sayfası; iadesi mağazada yapılmayan satın almada `null`. */
export function customerCenterRefundUrl(store: Store): string | null {
  return REFUND_URLS[store] ?? null;
}

/** Akış ayarının okunacağı satın alım: yenilenen abonelik, yoksa iadesi istenebilecek mağaza satın alımı. Yoksa `null`. */
export function customerCenterTarget(info: CustomerInfo): CustomerCenterTarget | null {
  const listed = info.subscriptions.filter((sub) => ACTIVE_STATUSES.includes(sub.status) && sub.store !== 'test');
  const sub = listed.find((item) => item.willRenew) ?? listed.find((item) => customerCenterRefundUrl(item.store) !== null);
  return sub ? { productId: sub.productId, store: sub.store } : null;
}

/** Aboneliğin iptal edileceği yer: sunucunun yönetim adresi ya da uygulamanın web yönetim sayfası. */
function canCancel(info: CustomerInfo, target: CustomerCenterTarget, canManageWeb: boolean): boolean {
  const sub = info.subscriptions.find((item) => item.productId === target.productId && item.store === target.store);
  if (!sub?.willRenew) return false;
  return isWebStore(target.store) ? canManageWeb || isHttpsUrl(info.managementUrl) : isHttpsUrl(info.managementUrl);
}

function isHttpsUrl(value: string | null | undefined): value is string {
  if (typeof value !== 'string') return false;
  try {
    return new URL(value).protocol === 'https:';
  } catch {
    return false;
  }
}

function fill(template: string, values: Record<string, string>): string {
  return template.replace(/\{(\w+)\}/g, (match, name: string) => values[name] ?? match);
}

function formatDate(iso: string, locale: string, timeZone: string | undefined): string | null {
  const time = Date.parse(iso);
  if (!Number.isFinite(time)) return null;
  const options: Intl.DateTimeFormatOptions = { dateStyle: 'medium' };
  if (timeZone) options.timeZone = timeZone;
  try {
    return new Intl.DateTimeFormat(locale, options).format(new Date(time));
  } catch {
    return new Date(time).toISOString().slice(0, 10);
  }
}

/** Customer Center paletini `--monaryo-cc-*` CSS değişkenlerine çevirir. */
export function customerCenterCssVariables(palette: CustomerCenterPalette): Record<string, string> {
  return {
    '--monaryo-cc-background': palette.background,
    '--monaryo-cc-surface': palette.surface,
    '--monaryo-cc-text': palette.text,
    '--monaryo-cc-secondary-text': palette.secondaryText,
    '--monaryo-cc-accent': palette.accent,
    '--monaryo-cc-on-accent': palette.onAccent,
    '--monaryo-cc-border': palette.border,
    '--monaryo-cc-success': palette.success,
    '--monaryo-cc-danger': palette.danger,
  };
}

/**
 * Durumdan çizime hazır modeli üretir. Satırlar: etkin, ek sürede, ödeme sorunlu ve duraklatılmış abonelikler;
 * ayrıca bir abonelikle gösterilmeyen etkin haklar (ör. ömür boyu, promosyon). İptal ve iade eylemleri yalnız konsolda ilgili
 * akış açıksa gösterilir.
 */
export function buildCustomerCenterModel(state: CustomerCenterState, options: CustomerCenterModelOptions = {}): CustomerCenterModel {
  const locale = selectCustomerCenterLocale(options.locale);
  const strings = resolveCustomerCenterStrings(locale, options.strings);
  const formattingLocale = tagsOf(options.locale).find((tag) => supportedLanguageOf(tag) === locale) ?? locale;
  const colorScheme: CustomerCenterColorScheme = options.colorScheme === 'dark' ? 'dark' : 'light';
  const palette = { ...CUSTOMER_CENTER_PALETTES[colorScheme] };
  const date = (iso: string | null) => (iso === null ? null : formatDate(iso, formattingLocale, options.timeZone));

  const subscriptions: CustomerCenterSubscriptionRow[] = [];
  const entitlements: CustomerCenterEntitlementRow[] = [];
  const info = state.status === 'loaded' ? state.customerInfo : null;
  const badgeOf = (store: Store, isSandbox: boolean) => (store === 'test' ? strings.badgeTest : isSandbox ? strings.badgeSandbox : null);

  if (info) {
    for (const sub of info.subscriptions) {
      if (!ACTIVE_STATUSES.includes(sub.status)) continue;
      const formatted = date(sub.expiresAt);
      const template = sub.willRenew && RENEWING_STATUSES.includes(sub.status) ? strings.renewsOn : strings.expiresOn;
      subscriptions.push({
        productId: sub.productId,
        title: sub.productId,
        status: sub.status,
        statusLabel: subscriptionStatusLabel(sub.status, strings),
        dateLabel: formatted === null ? null : fill(template, { date: formatted }),
        store: sub.store,
        storeLabel: storeLabel(sub.store, strings),
        badge: badgeOf(sub.store, sub.isSandbox),
      });
    }
    const shown = new Set(subscriptions.map((row) => row.productId));
    for (const entitlement of Object.values(info.activeEntitlements)) {
      if (shown.has(entitlement.productId)) continue;
      const formatted = date(entitlement.expiresAt);
      entitlements.push({
        identifier: entitlement.identifier,
        productId: entitlement.productId,
        dateLabel: formatted === null ? strings.noExpiration : fill(strings.expiresOn, { date: formatted }),
        storeLabel: storeLabel(entitlement.store, strings),
        badge: badgeOf(entitlement.store, entitlement.isSandbox),
      });
    }
  }

  const status: CustomerCenterModel['status'] =
    state.status === 'loading' ? 'loading' : state.status === 'error' ? 'error' : subscriptions.length + entitlements.length === 0 ? 'empty' : 'loaded';
  const message =
    status === 'loading'
      ? { title: strings.loading, body: null }
      : status === 'error'
        ? { title: strings.errorTitle, body: strings.errorMessage }
        : status === 'empty'
          ? { title: strings.emptyTitle, body: strings.emptyMessage }
          : null;

  const hasWebSubscription = subscriptions.some((row) => isWebStore(row.store));
  const restoring = options.restoreState === 'inProgress';
  const actions: CustomerCenterAction[] = [];
  if (status === 'error') actions.push({ id: 'retry', label: strings.retry, url: null, disabled: false });
  if (info && isHttpsUrl(info.managementUrl)) {
    actions.push({ id: 'manage', label: strings.manageSubscription, url: info.managementUrl, disabled: false });
  }
  if (hasWebSubscription && options.canManageWebSubscription) {
    actions.push({ id: 'manageWeb', label: strings.manageWebSubscription, url: null, disabled: options.manageState === 'inProgress' });
  }
  const target = info && options.centerConfig ? customerCenterTarget(info) : null;
  if (info && target && options.centerConfig?.cancel && canCancel(info, target, options.canManageWebSubscription === true)) {
    actions.push({ id: 'cancel', label: strings.cancelSubscription, url: null, disabled: false, target });
  }
  const webManagementNotice =
    hasWebSubscription && !actions.some((action) => action.id === 'manage' || action.id === 'manageWeb') ? strings.webManagementNotice : null;
  if (status === 'loaded' || status === 'empty') {
    actions.push({ id: 'restore', label: restoring ? strings.restoring : strings.restorePurchases, url: null, disabled: restoring });
  }
  if (target && options.centerConfig?.refund && customerCenterRefundUrl(target.store) !== null) {
    actions.push({ id: 'refund', label: strings.requestRefund, url: null, disabled: false, target });
  }
  const supportEmail = typeof options.supportEmail === 'string' ? options.supportEmail.trim() : '';
  if (status !== 'loading') {
    if (EMAIL_PATTERN.test(supportEmail)) {
      const appUserId = options.appUserId ?? info?.appUserId ?? '';
      const subject = fill(strings.supportEmailSubject, { appUserId }).replace(/\s*\(\s*\)\s*$/, '');
      actions.push({
        id: 'support',
        label: strings.contactSupport,
        url: `mailto:${supportEmail}?subject=${encodeURIComponent(subject)}`,
        disabled: false,
      });
    } else if (isHttpsUrl(options.supportUrl)) {
      actions.push({ id: 'support', label: strings.contactSupport, url: options.supportUrl, disabled: false });
    }
  }

  const restoreMessage =
    options.restoreState === 'inProgress'
      ? { text: strings.restoring, tone: 'info' as const }
      : options.restoreState === 'succeeded'
        ? { text: strings.restoreSucceeded, tone: 'success' as const }
        : options.restoreState === 'failed'
          ? { text: strings.restoreFailed, tone: 'error' as const }
          : options.manageState === 'failed'
            ? { text: strings.manageFailed, tone: 'error' as const }
            : null;

  return {
    locale,
    formattingLocale,
    dir: isRtlLocale(locale) ? 'rtl' : 'ltr',
    colorScheme,
    palette,
    cssVariables: customerCenterCssVariables(palette),
    title: strings.title,
    closeLabel: options.closeButton ? strings.close : null,
    status,
    message,
    subscriptionsHeading: strings.subscriptionsHeading,
    entitlementsHeading: strings.entitlementsHeading,
    subscriptions,
    entitlements,
    actions,
    webManagementNotice,
    restoreMessage,
  };
}
