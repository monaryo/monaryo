/**
 * Satın almanın geldiği mağaza. `amazon`: Amazon Appstore (yalnız Android, web'den satın alınmaz); `stripe`, `paddle`, `iyzico`: web ödemesi (sözleşme 3.11); `test`: Test Store (3.9).
 * Sunucunun ileride ekleyeceği değerler çalışma zamanında ham metin olarak gelir.
 */
export type Store = 'apple' | 'google' | 'amazon' | 'stripe' | 'paddle' | 'iyzico' | 'test';

/** Web ödeme sağlayıcısı (sözleşme 3.11). İleriye uyum için bilinmeyen değer metin olarak gelir. */
export type WebPaymentProvider = 'stripe' | 'paddle' | 'iyzico' | (string & {});

/** İmzalı yanıt doğrulama kipi (sözleşme 3.7.3). */
export type EntitlementVerificationMode = 'disabled' | 'informational' | 'enforced';

/**
 * Yanıt imzası doğrulamasının sonucu (sözleşme 3.7.3).
 * - `verified`: imza, nonce ve zaman geçerli.
 * - `failed`: başlık yok, imza geçersiz, saat kayması 5 dakikadan büyük ya da anahtar bulunamadı.
 * - `notRequested`: doğrulama kapalı, ortam Ed25519 desteklemiyor ya da veri doğrulama öncesi bir önbellekten geldi.
 */
export type VerificationResult = 'notRequested' | 'verified' | 'failed';

/** Abonelik döneminin türü. */
export type PeriodType = 'normal' | 'trial' | 'intro';

/** Bir aboneliğin mağazadaki durumu. */
export type SubscriptionStatus =
  | 'active'
  | 'in_grace_period'
  | 'in_billing_retry'
  | 'paused'
  | 'expired'
  | 'revoked';

/** API anahtarının belirlediği ortam. */
export type Environment = 'sandbox' | 'production';

/** Bir hakkın (entitlement) abone için güncel durumu. Zamanlar ISO 8601 UTC metnidir. */
export interface EntitlementInfo {
  identifier: string;
  isActive: boolean;
  productId: string;
  store: Store;
  periodType: PeriodType;
  purchasedAt: string;
  /** Tek seferlik (ömür boyu) ürünlerde `null`. */
  expiresAt: string | null;
  willRenew: boolean;
  isSandbox: boolean;
  billingIssueDetectedAt: string | null;
  unsubscribeDetectedAt: string | null;
}

/** Abonenin bir abonelik ürünü için son işlemi. */
export interface SubscriptionInfo {
  productId: string;
  store: Store;
  status: SubscriptionStatus;
  periodType: PeriodType;
  purchasedAt: string;
  originalPurchasedAt: string;
  expiresAt: string | null;
  willRenew: boolean;
  isSandbox: boolean;
  /** Birim fiyat × 1.000.000. Bilinmiyorsa `null`. */
  priceMicros: number | null;
  /** ISO 4217 para birimi. Bilinmiyorsa `null`. */
  currency: string | null;
}

/** Abonelik olmayan (tüketilebilir ya da tek seferlik) satın alma. */
export interface NonSubscriptionTransaction {
  productId: string;
  store: Store;
  purchasedAt: string;
  transactionId: string;
  isSandbox: boolean;
}

/** Abonenin hakları ve satın almaları (`GET /sdk/v1/subscribers/{appUserId}` yanıtı). */
export interface CustomerInfo {
  appUserId: string;
  originalAppUserId: string;
  firstSeenAt: string;
  requestedAt: string;
  managementUrl: string | null;
  /** Uygulamada tanımlı, en az bir satın alması olan bütün haklar (etkin ve etkin olmayan). */
  entitlements: Record<string, EntitlementInfo>;
  /** Yalnız `isActive === true` olan haklar; `entitlements` içinden türetilir. */
  activeEntitlements: Record<string, EntitlementInfo>;
  subscriptions: SubscriptionInfo[];
  nonSubscriptions: NonSubscriptionTransaction[];
  /**
   * Bu verinin geldiği yanıtın imza doğrulama sonucu. Önbellekten dönen değer kaydedildiği andaki sonucu taşır;
   * sunucu SDK'sında (imzasız `msk_` yanıtları) her zaman `notRequested`.
   */
  verification: VerificationResult;
}

/** `logIn` sonucu. */
export interface LogInResult {
  customerInfo: CustomerInfo;
  /** `true` ise yeni kimlikle yeni bir abone oluşturuldu. */
  created: boolean;
}

/** Hazır paket kimliklerinden türetilen paket türü; serbest kimlikler `custom` olur. */
export type PackageType =
  | 'annual'
  | 'six_month'
  | 'three_month'
  | 'two_month'
  | 'monthly'
  | 'weekly'
  | 'lifetime'
  | 'custom';

/**
 * Paketin mağaza bazında ürün kimlikleri.
 * Google kimliği abonelikte `productId:basePlanId`, tek seferlik üründe yalnız `productId` biçimindedir.
 */
export interface PlatformProductIds {
  apple?: string;
  google?: string;
  stripe?: string;
  [store: string]: string | undefined;
}

/**
 * Paketin web fiyatı (`products.web`, sözleşme 3.11.1). Fiyat, konsolda bağlanan ödeme sağlayıcısından sunucunun
 * okuduğu değerdir.
 */
export interface WebProduct {
  productId: string;
  provider: WebPaymentProvider;
  /** Birim fiyat × 1.000.000. */
  priceMicros: number;
  /** ISO 4217. */
  currency: string;
  /** ISO 8601 abonelik dönemi; tek seferlik üründe `null`. */
  period: string | null;
  /** ISO 8601 deneme süresi; denemesi yoksa `null`. */
  trialPeriod: string | null;
}

/**
 * Paketin satın alınabilir ürünü. Web fiyatı olan pakette gerçek fiyatla gelir. Test Store açıkken (`useTestStore: true`)
 * fiyatsızdır: fiyat alanları açıkça `null`'dır. Başlık her iki durumda da ürün kimliğidir.
 */
export interface StoreProduct {
  /** Web ürün kimliği; Test Store'da Apple kimliği, yoksa Google kimliğinin `:` öncesi. */
  identifier: string;
  title: string;
  description: string;
  /** Test Store ürünlerinde fiyat yoktur. */
  price: number | null;
  priceMicros: number | null;
  currency: string | null;
  /** Yerelleştirilmiş fiyat metni; Test Store ürünlerinde `null`. */
  displayPrice: string | null;
  /** ISO 8601 abonelik dönemi (`P1Y`, `P1M` …); hazır olmayan paketlerde `null` (sunucu varsayılanı `P1M`). */
  subscriptionPeriod: string | null;
  isTestStoreProduct: boolean;
}

/** Satış ekranında gösterilecek paket. */
export interface Package {
  identifier: string;
  packageType: PackageType;
  offeringIdentifier: string;
  platformProductIds: PlatformProductIds;
  /** Web ödemesi fiyatı; ödeme sağlayıcısı bağlı değilse ya da ürünün web fiyatı yoksa alan bulunmaz. */
  webProduct?: WebProduct;
  /** Web fiyatı varken ya da Test Store açıkken bulunur (bkz. `StoreProduct`). */
  product?: StoreProduct;
}

/** Teklif türü (sözleşme 3.8). İleriye uyum için bilinmeyen türler metin olarak gelir. */
export type OfferKind = 'promotional' | 'win_back' | 'offer_code' | 'developer_offer' | (string & {});

/** Mağaza teklifi ve abonenin uygunluğu (`GET /sdk/v1/offers`). */
export interface StoreOffer {
  store: Store;
  kind: OfferKind;
  productId: string;
  offerIdentifier: string;
  displayName: string;
  /** JSON `eligible`. Win-back teklifinde bilgilendiricidir; nihai kararı mağaza verir. */
  isEligible: boolean;
  /** Apple promosyon teklifinde `true` (imzayı mobil SDK alır; web'de gerekmez). */
  requiresSignature: boolean;
  /** Yalnız uygun aboneye ve `offer_code` türünde. */
  code: string | null;
  /** Kod kullanım adresi; yalnız uygun aboneye ve `offer_code` türünde. */
  redemptionUrl: string | null;
}

/** Satın alma işlemi: Test Store yanıtındaki `transaction` ya da tamamlanan web ödemesi. */
export interface StoreTransaction {
  store: Store;
  environment: Environment;
  productId: string;
  productType: string;
  transactionId: string;
  originalTransactionId: string;
  status: SubscriptionStatus;
  purchasedAt: string;
  expiresAt: string | null;
  revokedAt: string | null;
  willRenew: boolean;
  priceMicros: number | null;
  currency: string | null;
}

/** `purchase` sonucu. */
export interface PurchaseResult {
  customerInfo: CustomerInfo;
  productIdentifier: string;
  transaction: StoreTransaction;
}

/** Ödeme oturumunun durumu (sözleşme 3.11.3). İleriye uyum için bilinmeyen değer metin olarak gelir. */
export type CheckoutStatus = 'open' | 'processing' | 'completed' | 'expired' | 'failed' | (string & {});

/** Web ödeme oturumu (sözleşme 3.11.2). */
export interface Checkout {
  id: string;
  provider: WebPaymentProvider;
  status: CheckoutStatus;
  /** Sağlayıcının ödeme sayfası. */
  url: string | null;
  expiresAt: string | null;
  productId: string;
  /** Ödeme tamamlanınca dolar. */
  transactionId: string | null;
}

/**
 * Alıcı bilgisi; saklanmaz, yalnız ödeme sağlayıcısına iletilir. iyzico bu alanları ister: eksikse `buyer_required`
 * hatasının `fields` alanı eksikleri sayar.
 */
export interface CheckoutBuyer {
  name?: string;
  surname?: string;
  email?: string;
  phone?: string;
  identityNumber?: string;
  address?: string;
  city?: string;
  country?: string;
}

/** Web ödemesinin açılış biçimi: aynı sekme ya da yeni pencere. */
export type CheckoutMode = 'redirect' | 'popup';

/** `purchase` seçenekleri; yalnız web ödemesinde kullanılır (Test Store yok sayar). */
export interface PurchaseOptions {
  /** Varsayılan: yapılandırmadaki `checkout`, o da yoksa `redirect`. */
  checkout?: CheckoutMode;
  /** Ödeme sonrası dönüş adresi; kökeni konsoldaki izinli listede olmalı. Varsayılan: bulunulan sayfa. */
  successUrl?: string;
  /** Vazgeçince dönüş adresi. Varsayılan: `successUrl`, o da yoksa bulunulan sayfa. */
  cancelUrl?: string;
  /** Ödeme sayfasının dili. Varsayılan: tarayıcı dili. */
  locale?: string;
  buyer?: CheckoutBuyer;
  /**
   * Konsolda tanımlı kupon kodu (1.5.0, sözleşme 3.11.2). Boşluklar kırpılır, büyük harfe çevrilmez; boşsa gönderilmez.
   * Uygulanamayan kupon oturum açmaz ve `coupon_…` kodlu `MonaryoError` (ör. `coupon_invalid`, `coupon_expired`) fırlatılır.
   */
  couponCode?: string;
  /** İptal edilince bekleme biter, ödeme penceresi kapanır ve `purchase_cancelled` fırlatılır. */
  signal?: AbortSignal;
}

/**
 * `resumeCheckout` sonucu. `pending`: ödeme henüz sonuçlanmadı; `cancelled`: kullanıcı ödemeden vazgeçti.
 */
export type ResumeCheckoutResult =
  | { status: 'completed'; checkout: Checkout; customerInfo: CustomerInfo; purchase: PurchaseResult }
  | { status: 'pending' | 'cancelled' | 'expired' | 'failed'; checkout: Checkout; customerInfo: null; purchase: null };

/** Web aboneliği yönetim oturumu (sözleşme 3.11.4); yalnız sunucu SDK'sı oluşturur. */
export interface ManagementSession {
  /** Kısa ömürlü, kişiye özel adres; yalnız oturumu doğrulanmış kullanıcıya verin. */
  url: string;
  expiresAt: string;
}

/** Kimlikli satın alma bağlantısının kullanıcıya özel adresi (sözleşme 4.7); yalnız sunucu SDK'sı oluşturur. */
export interface WebLinkUrl {
  /** İmzalı, süreli adres; yalnız oturumu doğrulanmış kullanıcıya verin. */
  url: string;
  expiresAt: string;
}

/** Bir teklif (offering) ve paketleri. */
export interface Offering {
  identifier: string;
  description: string;
  metadata: Record<string, unknown>;
  packages: Package[];
  /** Teklife bağlı yayınlanmış paywall (sözleşme 3.4.1). Paywall yoksa alan bulunmaz. */
  paywall?: OfferingPaywall;
}

/** Abonenin atandığı deney (sözleşme 3.4.1). */
export interface ExperimentAssignment {
  id: string;
  variant: string;
}

/** `getOfferings` sonucu. */
export interface Offerings {
  currentOfferingId: string | null;
  /** `currentOfferingId` ile eşleşen teklif; yoksa `null`. */
  current: Offering | null;
  /** Kimliğe göre bütün teklifler. */
  all: Record<string, Offering>;
  /** Abone bir deneye atanmışsa bulunur; aksi halde alan yoktur. */
  experiment?: ExperimentAssignment;
}

/** Paywall belgesinin çözülememe nedeni (bkz. `OfferingPaywall.documentError`). */
export interface PaywallDocumentError {
  /** `unsupported_paywall_schema` (schemaVersion SDK'nın tanıdığından büyük) ya da `invalid_paywall_document`. */
  code: 'unsupported_paywall_schema' | 'invalid_paywall_document';
  message: string;
}

/** Teklife bağlı paywall (sözleşme 3.4.1 `offerings[].paywall`). */
export interface OfferingPaywall {
  id: string;
  version: number;
  /** Yalnız abone bir deneye atanmışsa bulunur. */
  experimentId?: string;
  /** Yalnız abone bir deneye atanmışsa bulunur. */
  variant?: string;
  /** Paywall'un geldiği yerleşim; yalnız `getOfferings({ placement })` yanıtında ve sunucu destekliyorsa bulunur. */
  placement?: string;
  /**
   * Çözülmüş paywall belgesi. Belge desteklenmeyen bir şema sürümündeyse ya da şemaya uymuyorsa `null` olur;
   * neden `documentError` alanındadır ve paywall çizilmez. Teklif ve paketler yine kullanılabilir.
   */
  document: PaywallDocument | null;
  /** `document` `null` ise bulunur. */
  documentError?: PaywallDocumentError;
  /** Kullanıcı satın almadan kapatınca gösterilecek ikinci ekran (sözleşme 3.4.1). Yoksa alan bulunmaz. */
  exitOffer?: PaywallExitOffer;
  /** Belgenin geçebileceği teklifler (ör. geri sayım bitince), kimliğe göre. SDK `getOfferings` yanıtından doldurur. */
  linkedOfferings?: Record<string, Offering>;
}

/** Çıkış teklifinin gösterim sıklığı: sayfa açıldığından beri bir kez ya da bu tarayıcıda `days` günde bir kez. */
export type PaywallExitOfferFrequency = { type: 'session' } | { type: 'days'; days: number };

export interface PaywallExitOffer {
  /** Gösterilecek teklif; `paywall` alanı ikinci ekranın belgesini taşır. */
  offering: Offering;
  frequency: PaywallExitOfferFrequency;
}

// ---------------------------------------------------------------------------
// Paywall belgesi v1 (contracts/paywall-v1.json)
// ---------------------------------------------------------------------------

/** Renk paleti; değerler `#RRGGBB` ya da `#RRGGBBAA`. */
export interface PaywallPalette {
  background: string;
  surface: string;
  text: string;
  secondaryText: string;
  accent: string;
  onAccent: string;
  border: string;
}

export interface PaywallTheme {
  light: PaywallPalette;
  dark: PaywallPalette;
  /** 0–32; belgede yoksa 12. */
  cornerRadius: number;
}

export type PaywallFeatureIcon =
  | 'check'
  | 'star'
  | 'sparkle'
  | 'lock'
  | 'bolt'
  | 'heart'
  | 'gift'
  | 'shield'
  | 'cloud'
  | 'infinity';

export type PaywallConditionField = 'trial' | 'package' | 'tab' | 'platform' | 'language' | 'country' | 'countdown' | 'variable';

export interface PaywallCondition {
  /** SDK'nın tanımadığı bir alan hiçbir işleçle sağlanmaz. */
  field: PaywallConditionField | (string & {});
  operator: 'in' | 'not_in' | (string & {});
  values: string[];
  /** Yalnız `field` `variable` iken: özel değişkenin adı. */
  name?: string;
}

/** Bileşenin görünme koşulu. */
export interface PaywallVisibility {
  match: 'all' | 'any';
  conditions: PaywallCondition[];
}

interface ConditionalComponent {
  /** Yoksa bileşen her zaman görünür. */
  visibleWhen?: PaywallVisibility;
}

export interface PaywallImageComponent extends ConditionalComponent {
  type: 'image';
  /** Yalnız `https://`. */
  url: string;
  /** genişlik / yükseklik, 0.25–4. */
  aspectRatio: number;
  fit: 'cover' | 'contain';
  /** Erişilebilirlik etiketi anahtarı. Yoksa görsel dekoratiftir. */
  altKey?: string;
}

export interface PaywallTitleComponent extends ConditionalComponent {
  type: 'title';
  textKey: string;
}

export interface PaywallSubtitleComponent extends ConditionalComponent {
  type: 'subtitle';
  textKey: string;
}

export interface PaywallTextComponent extends ConditionalComponent {
  type: 'text';
  textKey: string;
}

export interface PaywallFeatureItem {
  icon: PaywallFeatureIcon;
  titleKey: string;
  bodyKey?: string;
}

export interface PaywallFeaturesComponent extends ConditionalComponent {
  type: 'features';
  items: PaywallFeatureItem[];
}

export interface PaywallPackagesComponent {
  type: 'packages';
  packageIds: string[];
  defaultPackageId: string;
  style: 'list' | 'cards';
  showPricePerMonth: boolean;
  /** Paket kimliği → rozet metninin anahtarı. */
  badges: Record<string, string>;
}

export interface PaywallCtaComponent {
  type: 'cta';
  textKey: string;
  /** Seçili pakette ücretsiz deneme varsa kullanılır. */
  trialTextKey?: string;
}

export interface PaywallLegalComponent {
  type: 'legal';
  termsUrl: string;
  privacyUrl: string;
  restore: true;
  footnoteKey?: string;
}

export interface PaywallSpacerComponent extends ConditionalComponent {
  type: 'spacer';
  /** 4–64 piksel. */
  size: number;
}

/** Geri sayım. Biten sayaç yeniden başlamaz. */
export interface PaywallCountdownComponent extends ConditionalComponent {
  type: 'countdown';
  /** `until`: herkes için aynı an. `duration`: süre bu tarayıcıdaki ilk gösterimde başlar ve saklanır. */
  mode: 'until' | 'duration';
  /** `until` için RFC 3339 UTC. */
  endsAt?: string;
  /** `duration` için saniye. */
  durationSeconds?: number;
  /** `duration` için sayacın kimliği. */
  id?: string;
  labelKey?: string;
  onEnd: 'hide' | 'text' | 'offering';
  endedTextKey?: string;
  /** `onEnd` `offering` iken geçilecek teklif. */
  offeringId?: string;
}

export interface PaywallVideoComponent extends ConditionalComponent {
  type: 'video';
  url: string;
  /** Video başlamadan ya da oynatılamadığında gösterilen görsel. */
  posterUrl: string;
  aspectRatio: number;
  fit: 'cover' | 'contain';
  /** Sessiz video kendiliğinden başlar; sesli video kullanıcı başlatınca oynar. */
  muted: boolean;
  loop: boolean;
  altKey?: string;
}

export interface PaywallCarouselPage {
  url?: string;
  altKey?: string;
  titleKey?: string;
  textKey?: string;
}

export interface PaywallCarouselComponent extends ConditionalComponent {
  type: 'carousel';
  aspectRatio: number;
  fit: 'cover' | 'contain';
  /** Yoksa sayfalar kendiliğinden ilerlemez. */
  autoAdvanceSeconds?: number;
  pages: PaywallCarouselPage[];
}

export interface PaywallTab {
  id: string;
  labelKey: string;
  packageIds: string[];
  /** Sekme açılınca seçilen paket; yoksa ilk paket. */
  defaultPackageId?: string;
}

/** Plan anahtarı; `packages` yalnız seçili sekmenin paketlerini gösterir. */
export interface PaywallTabsComponent {
  type: 'tabs';
  tabs: PaywallTab[];
  defaultTabId: string;
}

export type PaywallComponent =
  | PaywallImageComponent
  | PaywallTitleComponent
  | PaywallSubtitleComponent
  | PaywallTextComponent
  | PaywallFeaturesComponent
  | PaywallPackagesComponent
  | PaywallCtaComponent
  | PaywallLegalComponent
  | PaywallSpacerComponent
  | PaywallCountdownComponent
  | PaywallVideoComponent
  | PaywallCarouselComponent
  | PaywallTabsComponent;

export type PaywallComponentType = PaywallComponent['type'];

/** Bileşen tabanlı, sürümlü paywall belgesi (contracts/paywall-v1.json). */
export interface PaywallDocument {
  schemaVersion: 1;
  /** BCP 47 etiketi (ör. `tr`, `pt-BR`). */
  defaultLocale: string;
  /** Belgede yoksa `true`. */
  closeButton: boolean;
  /** Yerel ayar → (anahtar → metin). */
  strings: Record<string, Record<string, string>>;
  theme: PaywallTheme;
  components: PaywallComponent[];
  /** Özel değişkenler: ad → varsayılan metnin anahtarı. Metinlerde `{{custom.ad}}` olarak kullanılır. */
  variables?: Record<string, { defaultKey: string }>;
  /** Satın almadan kapatınca sorulan "neden?" sorusu (1.5.0). Yoksa alan bulunmaz. */
  exitSurvey?: PaywallExitSurvey;
}

/** Çıkış anketinin bir seçeneği. */
export interface PaywallExitSurveyOption {
  /** Belgede tekil; olayda `surveyOption` olarak gönderilir (`^[a-z][a-z0-9_]{0,31}$`). */
  id: string;
  labelKey: string;
}

/** Çıkış anketi (sözleşme 7.1, 1.5.0). */
export interface PaywallExitSurvey {
  questionKey: string;
  /** 2–6 seçenek. */
  options: PaywallExitSurveyOption[];
  /** Uygun kapatmaların yüzde kaçında sorulacağı (1–100); belgede yoksa 100. */
  sampleRate: number;
  /** Gösterim sıklığı; yoksa her uygun kapatmada sorulur. */
  frequency?: PaywallExitOfferFrequency;
}

/** `setPaywallVariables` değerleri; sayı metne çevrilir. */
export type PaywallVariables = Readonly<Record<string, string | number>>;

// ---------------------------------------------------------------------------
// Paywall olayları (sözleşme 3.6)
// ---------------------------------------------------------------------------

export type PaywallEventType = 'paywall_impression' | 'paywall_close' | 'purchase_started' | 'paywall_survey_response';

/** `trackPaywallEvent` girdisi. `id`, `appUserId` ve (verilmezse) `occurredAt` SDK tarafından doldurulur. */
export interface PaywallEventInput {
  type: PaywallEventType;
  offeringId: string;
  paywallId: string;
  paywallVersion?: number;
  experimentId?: string;
  variant?: string;
  /** `purchase_started` için zorunlu. */
  packageId?: string;
  locale?: string;
  /** Paywall'un yerleşimi (`OfferingPaywall.placement`); sunucu döndürmediyse göndermeyin. */
  placement?: string;
  /** Olay çıkış teklifi ekranından geliyorsa `true`. */
  exitOffer?: boolean;
  /** `paywall_survey_response` için zorunlu, öteki türlerde gönderilmez: seçilen `exitSurvey.options[].id` (1.5.0). */
  surveyOption?: string;
  /** Varsayılan: şimdi. */
  occurredAt?: Date | string;
}

/** `POST /sdk/v1/events` ile gönderilen olay. */
export interface PaywallEvent {
  /** İstemcinin ürettiği UUID v4; yeniden denemelerde aynı kalır. */
  id: string;
  type: PaywallEventType;
  appUserId: string;
  occurredAt: string;
  offeringId: string;
  paywallId: string;
  paywallVersion?: number;
  experimentId?: string;
  variant?: string;
  packageId?: string;
  locale?: string;
  placement?: string;
  exitOffer?: boolean;
  surveyOption?: string;
}

// ---------------------------------------------------------------------------
// Satın alma denemesi olayları (sözleşme 3.6.1)
// ---------------------------------------------------------------------------

/** Satın alma ya da geri yükleme denemesinin sonucu. Bir denemede tam bir sonuç olayı vardır. */
export type PurchaseEventType =
  | 'purchase_completed'
  | 'purchase_cancelled'
  | 'purchase_pending'
  | 'purchase_failed'
  | 'restore_completed'
  | 'restore_failed';

/** Satın alma denemesi olayının mağazası. */
export type PurchaseEventStore = 'apple' | 'google' | 'amazon' | 'stripe' | 'paddle' | 'iyzico' | 'test';

/**
 * `trackPaywallEvent` ile gönderilen satın alma denemesi olayının girdisi. Web ödemesi ve Test Store için SDK bu olayları
 * kendisi gönderir; yalnız satın almayı kendiniz yürütüyorsanız (ör. `onPurchase` ile) kullanın.
 */
export interface PurchaseEventInput {
  type: PurchaseEventType;
  store: PurchaseEventStore;
  /** Mağaza ürün kimliği (1–255 karakter). `purchase_*` için zorunlu; `restore_*` için verilmez. */
  productId?: string;
  /**
   * `purchase_failed` ve `restore_failed` için zorunlu; öteki türlerde verilmez. Biçim `^[a-z][a-z0-9_]{1,47}$`:
   * mağaza hatasında sözleşme 7.5'teki neden, Monaryo'nun reddinde sunucunun hata kodu, ağ hatasında `network_error`.
   */
  errorCode?: string;
  /** Mağazanın ham hata kodu; en çok 80 yazdırılabilir ASCII karakter. Kişisel veri ve hata iletisi yazmayın. */
  storeCode?: string;
  offeringId?: string;
  packageId?: string;
  paywallId?: string;
  paywallVersion?: number;
  experimentId?: string;
  variant?: string;
  placement?: string;
  locale?: string;
  /** Varsayılan: şimdi. */
  occurredAt?: Date | string;
}

/** `POST /sdk/v1/events` ile gönderilen satın alma denemesi olayı. */
export interface PurchaseEvent {
  /** İstemcinin ürettiği UUID v4; yeniden denemelerde aynı kalır. */
  id: string;
  type: PurchaseEventType;
  appUserId: string;
  occurredAt: string;
  store: PurchaseEventStore;
  productId?: string;
  errorCode?: string;
  storeCode?: string;
  offeringId?: string;
  packageId?: string;
  paywallId?: string;
  paywallVersion?: number;
  experimentId?: string;
  variant?: string;
  placement?: string;
  locale?: string;
}

// ---------------------------------------------------------------------------
// Karşılama akışı belgesi v1 (contracts/flow-v1.json)
// ---------------------------------------------------------------------------

export type FlowIcon = PaywallFeatureIcon;

/** Paywall ya da izin penceresi kapandıktan sonra yapılacak iş. */
export type FlowThen = 'next' | 'complete' | 'stay';

export type FlowAction =
  | { type: 'next' }
  | { type: 'goTo'; screenId: string }
  | { type: 'back' }
  | { type: 'complete' }
  | { type: 'close' }
  | { type: 'showPaywall'; placement: string; then: FlowThen }
  | { type: 'openUrl'; url: string }
  | { type: 'requestNotifications'; then: FlowThen };

export type FlowActionType = FlowAction['type'];

export interface FlowIconComponent {
  type: 'icon';
  icon: FlowIcon;
}

export interface FlowImageComponent {
  type: 'image';
  url: string;
  /** genişlik / yükseklik */
  aspectRatio: number;
  /** Belgede yoksa `cover`. */
  fit: 'cover' | 'contain';
  /** Yoksa görsel dekoratif sayılır. */
  altKey?: string;
}

export interface FlowTextComponent {
  type: 'title' | 'subtitle' | 'text';
  textKey: string;
}

export interface FlowFeatureItem {
  /** SDK'nın tanımadığı simge `null` olur. */
  icon: FlowIcon | null;
  titleKey: string;
  bodyKey?: string;
}

export interface FlowFeaturesComponent {
  type: 'features';
  items: FlowFeatureItem[];
}

export interface FlowSpacerComponent {
  type: 'spacer';
  size: number;
}

export interface FlowOption {
  id: string;
  textKey: string;
  icon?: FlowIcon;
  /** Yalnız tek seçimli soruda: seçenek yanıtı kaydeder ve eylemi hemen çalıştırır. */
  action?: FlowAction;
}

export interface FlowChoiceComponent {
  type: 'singleChoice' | 'multiChoice';
  id: string;
  titleKey?: string;
  /** Belgede yoksa `true`. */
  required: boolean;
  /** Yanıtı bu abone özniteliğine sunucu yazar; SDK ayrıca göndermez. */
  attributeKey?: string;
  options: FlowOption[];
}

export interface FlowButtonComponent {
  type: 'button';
  textKey: string;
  /** Belgede yoksa `primary`. */
  style: 'primary' | 'secondary' | 'link';
  action: FlowAction;
}

export type FlowComponent =
  | FlowIconComponent
  | FlowImageComponent
  | FlowTextComponent
  | FlowFeaturesComponent
  | FlowSpacerComponent
  | FlowChoiceComponent
  | FlowButtonComponent;

export type FlowComponentType = FlowComponent['type'];

export interface FlowScreen {
  id: string;
  skip?: {
    action: FlowAction;
    /** Yoksa `flow.skip` metni kullanılır. */
    textKey?: string;
  };
  components: FlowComponent[];
}

/** Çok ekranlı, sürümlü karşılama akışı belgesi (contracts/flow-v1.json). */
export interface FlowDocument {
  schemaVersion: 1;
  defaultLocale: string;
  /** Belgede yoksa `true`. */
  progressBar: boolean;
  /** Belgede yoksa `true`. */
  backButton: boolean;
  /** Belgede yoksa `true`. */
  closeButton: boolean;
  strings: Record<string, Record<string, string>>;
  theme: PaywallTheme;
  screens: FlowScreen[];
}

/** `getFlow` sonucu: yayındaki karşılama akışı (sözleşme 3.13.1). */
export interface MonaryoFlow {
  id: string;
  version: number;
  document: FlowDocument;
}

/** Akış kapanınca bir kez bildirilen sonuç (sözleşme 7.4). */
export interface FlowResult {
  status: 'completed' | 'dismissed';
  /** Soru kimliği → sunucuya bildirilen seçenek kimlikleri (belge sırasıyla). Atlanan ve boşaltılan sorular bulunmaz. */
  answers: Record<string, string[]>;
  lastScreenId: string;
}

export type FlowEventType = 'flow_viewed' | 'flow_screen_viewed' | 'flow_answer' | 'flow_completed' | 'flow_dismissed';

/** `trackFlowEvent` girdisi (sözleşme 3.13.2). `id` ve `appUserId` SDK tarafından doldurulur. */
export interface FlowEventInput {
  type: FlowEventType;
  flowId: string;
  flowVersion: number;
  /** Gösterim başına UUID v4. */
  sessionId: string;
  /** Gösterim içinde 0'dan başlayan sıra. */
  sequence: number;
  /** `flow_viewed` dışında zorunlu. */
  screenId?: string;
  /** `flow_answer` için zorunlu. */
  questionId?: string;
  /** `flow_answer` için zorunlu; boş dizi yanıtı siler. */
  optionIds?: string[];
  locale?: string;
  /** Varsayılan: şimdi. */
  occurredAt?: Date | string;
}

/** `POST /sdk/v1/events` ile gönderilen akış olayı. */
export interface FlowEvent extends Omit<FlowEventInput, 'occurredAt'> {
  /** İstemcinin ürettiği UUID v4; yeniden denemelerde aynı kalır. */
  id: string;
  appUserId: string;
  occurredAt: string;
}

/** Customer Center akışının amacı: abonelik iptali ya da iade isteği (sözleşme 3.14). */
export type CustomerCenterFlowKind = 'cancel' | 'refund';

/** Akışın başladığı satın alım. */
export interface CustomerCenterTarget {
  productId: string;
  store: Store;
}

/** Anketteki neden. `title` `null` ise SDK'nın hazır metni gösterilir. */
export interface CustomerCenterReason {
  id: string;
  title: string | null;
  /** Seçilince isteğe bağlı açıklama alanı gösterilsin mi? */
  freeText: boolean;
  offerId: string | null;
}

export interface CustomerCenterFlow {
  survey: boolean;
  title: string | null;
  reasons: CustomerCenterReason[];
  /** Anket kapalıyken gösterilen teklif. */
  defaultOfferId: string | null;
}

/** Abonenin dilinde ve uygunluğuna göre çözülmüş teklif. Metni `null` ise SDK'nın hazır metni gösterilir. */
export interface CustomerCenterOffer {
  id: string;
  /** Sunucu yeni tür ekleyebilir; tanınmayan tür gösterilmez. */
  type: 'promotional' | 'win_back' | 'google_offer' | 'pause' | 'switch_plan' | 'support' | 'message' | 'promotional_access' | (string & {});
  title: string | null;
  message: string | null;
  buttonTitle: string | null;
  productId: string | null;
  offerIdentifier: string | null;
  entitlementId: string | null;
  duration: string | null;
  url: string | null;
}

/** `getCustomerCenterConfig` sonucu (sözleşme 3.14.1). Kapalı akış `null`'dır. */
export interface CustomerCenterConfig {
  cancel: CustomerCenterFlow | null;
  refund: CustomerCenterFlow | null;
  offers: CustomerCenterOffer[];
  support: { email: string | null; url: string | null };
}

export type CustomerCenterEventType =
  `${CustomerCenterFlowKind}_${'flow_started' | 'survey_answered' | 'offer_shown' | 'offer_accepted' | 'offer_declined' | 'flow_continued'}`;

/** `trackCustomerCenterEvent` girdisi (sözleşme 3.14.3). `id` ve `appUserId` SDK tarafından doldurulur. */
export interface CustomerCenterEventInput {
  type: CustomerCenterEventType;
  /** Akış gösterimi başına UUID v4; ayarın okunduğu oturumla aynı olmalıdır. */
  sessionId: string;
  store: Store;
  productId: string;
  /** `*_survey_answered` için zorunlu. */
  reasonId?: string;
  /** Yalnız `*_survey_answered`; en çok 500 karakter. */
  comment?: string;
  /** Teklif olaylarında zorunlu, ötekilerde gönderilmez. */
  offerId?: string;
  locale?: string;
  /** Varsayılan: şimdi. */
  occurredAt?: Date | string;
}

/** `POST /sdk/v1/events` ile gönderilen Customer Center olayı. */
export interface CustomerCenterEvent extends Omit<CustomerCenterEventInput, 'occurredAt'> {
  /** İstemcinin ürettiği UUID v4; yeniden denemelerde aynı kalır. */
  id: string;
  appUserId: string;
  occurredAt: string;
}

/** `flushPaywallEvents` sonucu. */
export interface FlushPaywallEventsResult {
  /** Sunucunun kabul ettiği (yinelenenler dahil) olay sayısı. */
  sent: number;
  /** Kalıcı 4xx yanıtı ya da yaş sınırı nedeniyle düşürülen olay sayısı. */
  dropped: number;
  /** Kuyrukta kalan (sonra yeniden denenecek) olay sayısı. */
  pending: number;
}

/** Abone öznitelikleri (sözleşme bölüm 3.5). `null` değer özniteliği siler. */
export type SubscriberAttributes = Record<string, string | null>;

/** `setAttributes` sonucu (`POST /sdk/v1/subscribers/{appUserId}/attributes` yanıtı). */
export interface SetAttributesResult {
  /** Yazılan (eklenen ya da değiştirilen) öznitelik sayısı. */
  updated: number;
  /** Silinen öznitelik sayısı. */
  deleted: number;
  /** Sunucunun saklamadığı anahtarlar (ör. `$ip`). */
  ignored: string[];
}

/** Cüzdan hareketinin nedeni (sözleşme 3.10.3). Sunucu yeni değerler ekleyebilir; bilinmeyen değer ham metin olarak gelir. */
export type WalletTransactionReason = 'purchase' | 'grant' | 'spend' | 'refund' | 'adjustment' | 'expire' | (string & {});

/** Bir sanal para birimindeki bakiye. Tutarlar tamsayıdır ve gerçek para değildir. */
export interface WalletBalance {
  /** Para biriminin konsoldaki anahtarı (ör. `gems`). */
  currency: string;
  name: string;
  balance: number;
  /** Son hareketin zamanı; bu birimde henüz hareket yoksa `null`. */
  updatedAt: string | null;
}

/** Abonenin cüzdanı. */
export interface Wallet {
  appUserId: string;
  balances: WalletBalance[];
  /** Yanıt imzası doğrulamasının sonucu. */
  verification: VerificationResult;
}

/** Cüzdan defterindeki tek hareket. */
export interface WalletTransaction {
  id: string;
  currency: string;
  /** İşaretli tutar; harcamada eksi. */
  amount: number;
  reason: WalletTransactionReason;
  /** Bu hareketten sonraki bakiye. */
  balanceAfter: number;
  reference: string | null;
  store: Store | null;
  storeTransactionId: string | null;
  createdAt: string;
}

/** Defterin yeniden eskiye sıralı bir sayfası. */
export interface WalletTransactionPage {
  transactions: WalletTransaction[];
  /** Sonraki sayfanın imleci; son sayfada `null`. */
  nextCursor: string | null;
  verification: VerificationResult;
}

/** Bakiyeyi değiştiren bir işlemin sonucu. */
export interface WalletOperation {
  appUserId: string;
  transaction: WalletTransaction;
  /**
   * İşlemden hemen sonraki bakiye (`transaction.currency` biriminde). Aynı `idempotencyKey` ile yinelenen istekte ilk
   * işlemin bakiyesidir; güncel değer için `getWallet` kullanılır.
   */
  balance: number;
  verification: VerificationResult;
}

export interface WalletTransactionsOptions {
  /** Verilirse yalnız bu para biriminin hareketleri döner. */
  currency?: string;
  /** Sayfa boyutu, 1–200; varsayılan 50. */
  limit?: number;
  /** Önceki sayfanın `nextCursor` değeri. */
  cursor?: string | null;
}

export interface SpendCurrencyInput {
  currency: string;
  /** Pozitif tamsayı, 1–1.000.000.000. */
  amount: number;
  /** Geliştiricinin kendi referansı (ör. ürün kimliği), en çok 120 karakter. */
  reference?: string;
  /**
   * 1–200 yazdırılabilir ASCII karakter. Verilmezse SDK üretir. Sonucu belirsiz kalan bir isteği yinelerken hatadaki
   * `idempotencyKey` değerini verin.
   */
  idempotencyKey?: string;
}

/** Webhook abone olaylarının nedeni (sözleşme bölüm 5). */
export type WebhookReason =
  | 'initial_purchase'
  | 'renewed'
  | 'cancelled'
  | 'uncancelled'
  | 'billing_issue'
  | 'expired'
  | 'refunded'
  | 'refund_reversed'
  | 'revoked'
  | 'product_change'
  | 'transferred'
  | 'alias'
  | 'promotional_granted'
  | 'promotional_revoked'
  | 'extended'
  | 'paused'
  | 'price_change'
  | 'product_change_scheduled'
  | 'cancellation_scheduled'
  | 'consent_rescinded';

/** Sözleşme bölüm 5 ve 5.1'deki abone olay türleri. */
export type KnownSubscriberEventType =
  | 'subscriber.updated'
  | 'subscriber.initial_purchase'
  | 'subscriber.renewal'
  | 'subscriber.cancellation'
  | 'subscriber.uncancellation'
  | 'subscriber.billing_issue'
  | 'subscriber.expiration'
  | 'subscriber.product_change'
  | 'subscriber.refund'
  | 'subscriber.refund_reversed'
  | 'subscriber.transfer'
  | 'subscriber.alias'
  | 'subscriber.promotional_grant'
  | 'subscriber.promotional_revoke'
  | 'subscriber.subscription_extended'
  | 'subscriber.paused'
  | 'subscriber.price_change'
  | 'subscriber.product_change_scheduled'
  | 'subscriber.cancellation_scheduled'
  | 'subscriber.consent_rescinded';

/**
 * Abone olay türü. İleriye uyum için bilinmeyen `subscriber.*` türleri de bu biçimde gelir
 * ve `subscriber.updated` ile aynı şekilde ayrıştırılır.
 */
export type SubscriberEventType = KnownSubscriberEventType | (`subscriber.${string}` & {});

/** Webhook olay türleri. */
export type WebhookEventType = SubscriberEventType | WalletEventType | 'test';

/** Cüzdan olay türleri (sözleşme 5.1). Uç nokta bu türlere ayrıca abone olmalıdır. */
export type WalletEventType = 'wallet.credited' | 'wallet.debited' | 'wallet.refunded';

/** Cüzdan olaylarının verisi. */
export interface WalletEventData {
  appUserId: string;
  currency: string;
  /** İşaretli tutar; bakiyesi sıfır olan cüzdanın iadesinde `0`. */
  amount: number;
  reason: WalletTransactionReason;
  /** Bu hareketten sonraki bakiye. */
  balance: number;
  source: 'store' | 'sdk' | 'server' | 'console' | 'system' | (string & {});
  /** Defter hareketinin kimliği; hareket yazılmadıysa (bakiyesi sıfır iade) `null`. */
  transactionId: string | null;
  reference: string | null;
  store: Store | null;
  storeTransactionId: string | null;
  /** Yalnız `wallet.refunded`: bakiye yetmediği için geri alınamayan tutar. */
  shortfall?: number;
}

/** Cüzdan bakiyesi değiştiğinde gönderilen olay. */
export interface WalletWebhookEvent extends WebhookEventBase {
  type: WalletEventType;
  data: WalletEventData;
}

/**
 * Customer Center olay türleri (sözleşme 5.1). `verifyWebhook` bunları `type: 'unknown'`, `rawType: <tür>` olarak verir;
 * `event.data` bu türlerde {@link CustomerCenterEventData} biçimindedir. Uç nokta bu türlere ayrıca abone olmalıdır.
 */
export type CustomerCenterWebhookEventType =
  | 'customer_center.flow_started'
  | 'customer_center.survey_answered'
  | 'customer_center.offer_shown'
  | 'customer_center.offer_accepted'
  | 'customer_center.offer_declined'
  | 'customer_center.continued'
  | 'customer_center.offer_purchased';

/**
 * Customer Center olaylarının verisi. `offer_accepted` kullanıcının beyanıdır; gelir yalnız mağaza işlemiyle doğrulanan
 * `offer_purchased` olayından sayılmalıdır.
 */
export interface CustomerCenterEventData {
  appUserId: string;
  flow: CustomerCenterFlowKind;
  sessionId: string;
  occurredAt: string;
  reasonId?: string;
  /** Kullanıcı açıklama yazdı mı? Metin webhook ile gönderilmez. */
  hasComment?: boolean;
  offerId?: string;
  offerType?: string;
  store?: Store;
  productId?: string;
  /** Yalnız `offer_purchased`: teklifi doğrulayan mağaza işlemi. */
  transactionId?: string;
}

/**
 * Bu SDK sürümünün tanımadığı bir olay. `type` sabit `unknown` değeridir (bilinen türlerin `event.type` ile
 * daraltılması bozulmaz); sunucunun gönderdiği tür `rawType` alanındadır ve veri ham haliyle gelir.
 */
export interface UnknownWebhookEvent extends WebhookEventBase {
  type: 'unknown';
  rawType: string;
  data: Record<string, unknown>;
}

/** Fiyat değişikliğinin durumu (`subscriber.price_change`). */
export interface WebhookPriceChange {
  /** `pending`: kullanıcının onayı bekleniyor ya da bildirildi. */
  status?: 'pending' | 'accepted' | 'applied' | 'cancelled' | (string & {});
  priceMicros?: number;
  currency?: string;
  effectiveAt?: string;
}

/** Taahhütlü planın durumu: Apple'ın 12 aylık taahhütlü aylık ödemesi ya da Google taksit planı. */
export interface WebhookCommitment {
  plan?: 'monthly' | 'installments' | (string & {});
  /** Taahhüdün bitişi; Google bildirmez. */
  endsAt?: string;
  paymentNumber?: number;
  totalPayments?: number;
  remainingPayments?: number;
  totalPriceMicros?: number;
  currency?: string;
}

/**
 * Olaya yol açan mağaza işleminin özeti (sözleşme bölüm 5, 1.4). Bütün alanlar isteğe bağlıdır: yalnız sunucunun
 * gönderdikleri bulunur. Sunucunun ileride ekleyeceği değerler ham metin olarak gelir.
 */
export interface WebhookTransaction {
  /** Mağazanın işlem kimliği (Apple `transactionId`, Google sipariş numarası). */
  transactionId?: string;
  productId?: string;
  store?: Store | (string & {});
  productType?: 'subscription' | 'consumable' | 'non_consumable' | (string & {});
  periodType?: PeriodType | (string & {});
  purchasedAt?: string;
  expiresAt?: string;
  priceMicros?: number;
  currency?: string;
  /** Satın almanın yapıldığı mağaza ülkesi (ISO 3166-1 alpha-2). */
  country?: string;
  offerId?: string;
  /** `offer`: Google teklifleri; ötekiler Apple. */
  offerType?: 'intro' | 'promotional' | 'offer_code' | 'win_back' | 'retention' | 'offer' | (string & {});
  /** Teklif süresi (ISO 8601, ör. `P1M`; Apple). */
  offerPeriod?: string;
  basePlanId?: string;
  /** `cancelled` ve `expired` olaylarında bitiş nedeni. */
  cancelReason?:
    | 'customer'
    | 'billing_error'
    | 'price_increase'
    | 'product_unavailable'
    | 'developer'
    | 'replaced'
    | 'system'
    | 'unknown'
    | (string & {});
  /** Google'da kullanıcının iptal anketi yanıtı. */
  cancelSurveyReason?: 'too_expensive' | 'technical_issues' | 'found_better_app' | 'not_enough_usage' | 'other' | (string & {});
  /** Dönem sonunda geçilecek ürün (`product_change_scheduled`). */
  nextProductId?: string;
  priceChange?: WebhookPriceChange;
  /** Duraklatılan aboneliğin süreceği zaman (`paused`). */
  pausedUntil?: string;
  /** `renewed` olayında, yenileme bir ödeme sorunundan sonra gerçekleştiyse `true`. */
  recoveredFromBillingIssue?: boolean;
  /** İade edilen tutar; kısmi ve orantılı iadede `priceMicros` değerinden küçüktür. */
  refundedMicros?: number;
  /** Orantılı iadenin yüzdesi (Apple), ör. `43.5`. */
  refundPercentage?: number;
  /** `refunded` ve `revoked` olaylarında mağazanın bildirdiği neden. */
  refundReason?:
    | 'chargeback'
    | 'friendly_fraud'
    | 'fraud'
    | 'remorse'
    | 'not_received'
    | 'defective'
    | 'accidental_purchase'
    | 'unacknowledged'
    | 'app_issue'
    | 'other'
    | (string & {});
  /** İadeyi başlatan (Google). */
  refundSource?: 'customer' | 'developer' | 'store' | (string & {});
  /** Ödemesi olağan olmayan Google satın alması. */
  purchaseType?: 'promo_code' | 'rewarded_ad' | (string & {});
  commitment?: WebhookCommitment;
  /** Kullanıcı iptal istedi ama taahhüt sürüyor: ödemeler, yenileme ve erişim devam eder (`cancellation_scheduled`). */
  cancellationScheduled?: boolean;
  /** Çok ürünlü Google aboneliğinde ana ürünün yanındaki ürünler. */
  addOnProductIds?: string[];
}

/** Abone olaylarının verisi; bütün `subscriber.*` türlerinde aynı biçimdedir. */
export interface SubscriberUpdatedData {
  appUserId: string;
  reason: WebhookReason;
  store: Store | null;
  productId: string | null;
  entitlements: Record<string, EntitlementInfo>;
  /** Abonenin öznitelikleri; gövdede yoksa alan bulunmaz. */
  attributes?: Record<string, string>;
  /** Aktarımda işlemlerin taşındığı eski `appUserId` değerleri. */
  transferredFrom?: string[];
  /** Aktarımda işlemlerin taşındığı yeni `appUserId` değerleri. */
  transferredTo?: string[];
  /** Promosyon olaylarında ilgili hak. */
  entitlementId?: string | null;
  /** Promosyon olaylarında bitiş zamanı; ömür boyu promosyonda `null`. */
  expiresAt?: string | null;
  /** Olaya yol açan mağaza işlemi; mağaza işlemi olmayan olaylarda alan bulunmaz. */
  transaction?: WebhookTransaction;
}

/** `SubscriberUpdatedData` için genel ad. */
export type SubscriberEventData = SubscriberUpdatedData;

interface WebhookEventBase {
  id: string;
  createdAt: string;
  appId: string;
  environment: Environment;
}

/** Abone durumu değiştiğinde gönderilen olay (`subscriber.updated` ve ayrıntılı `subscriber.*` türleri). */
export interface SubscriberUpdatedEvent extends WebhookEventBase {
  type: SubscriberEventType;
  data: SubscriberUpdatedData;
}

/** `SubscriberUpdatedEvent` için genel ad. */
export type SubscriberEvent = SubscriberUpdatedEvent;

/** Panelden tetiklenen deneme olayı; veri alanı serbesttir. */
export interface TestWebhookEvent extends WebhookEventBase {
  type: 'test';
  data: Record<string, unknown>;
}

/** Doğrulanmış webhook olayı. `type` alanıyla daraltılabilir. */
export type WebhookEvent = SubscriberUpdatedEvent | WalletWebhookEvent | TestWebhookEvent | UnknownWebhookEvent;
