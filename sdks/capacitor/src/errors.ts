/**
 * Monaryo hata kodları.
 *
 * - Sunucu kodları sözleşme (contracts/sdk-v1.md, bölüm 1) tablosuyla birebir aynıdır.
 * - İstemci kodları; Swift (MonaryoSwift), Kotlin (com.monaryo), Flutter ve JS SDK'larında farklı
 *   adlarla bulunan yerel hataların tek tip karşılığıdır (bkz. `NATIVE_CODE_ALIASES`).
 */
export const MonaryoErrorCode = {
  // Sunucu kodları (sözleşme bölüm 1).
  InvalidApiKey: 'invalid_api_key',
  SecretKeyRequired: 'secret_key_required',
  PublicKeyNotAllowed: 'public_key_not_allowed',
  ValidationFailed: 'validation_failed',
  SubscriberNotFound: 'subscriber_not_found',
  StoreVerificationFailed: 'store_verification_failed',
  StoreNotConfigured: 'store_not_configured',
  StoreUnavailable: 'store_unavailable',
  ProductNotConfigured: 'product_not_configured',
  EnvironmentMismatch: 'environment_mismatch',
  RateLimited: 'rate_limited',
  TransactionNotFound: 'transaction_not_found',
  EntitlementNotFound: 'entitlement_not_found',
  StoreActionUnsupported: 'store_action_unsupported',
  SubscriptionNotActive: 'subscription_not_active',
  ApprovalRequired: 'approval_required',
  /** `X-Monaryo-Nonce` biçimi geçersiz (sözleşme 3.7). */
  InvalidNonce: 'invalid_nonce',
  /** Teklif uygulamada kayıtlı değil (sözleşme 3.8). */
  OfferNotFound: 'offer_not_found',
  /** Abone teklif için uygun değil (sözleşme 3.8); yerel SDK'lar da aynı kodu üretir. */
  OfferNotEligible: 'offer_not_eligible',
  /** Uygulamada Test Store kapalı (sözleşme 3.9). */
  TestStoreDisabled: 'test_store_disabled',
  /** Cüzdan bakiyesi yetersiz (sözleşme 3.10). */
  InsufficientBalance: 'insufficient_balance',
  /** Aynı `Idempotency-Key` farklı bir gövdeyle kullanıldı. */
  IdempotencyKeyReused: 'idempotency_key_reused',
  /** Uygulamada istemciden harcama kapalı. */
  ClientSpendDisabled: 'client_spend_disabled',
  /** Sanal para birimi tanımlı değil ya da arşivlenmiş. */
  CurrencyNotFound: 'currency_not_found',
  /** İşlem bakiyeyi izin verilen üst sınırın üzerine çıkarırdı. */
  BalanceLimitExceeded: 'balance_limit_exceeded',
  /** Web ödemesinin dönüş adresi konsoldaki izinli listede değil (sözleşme 3.11). */
  ReturnUrlNotAllowed: 'return_url_not_allowed',
  /** Ödeme sağlayıcısı alıcı bilgisi istiyor; eksikler `fields` içindedir. */
  BuyerRequired: 'buyer_required',
  /** Aynı abonelik ürünü zaten etkin. */
  AlreadySubscribed: 'already_subscribed',
  /** Uygulamaya web ödeme sağlayıcısı bağlı değil. */
  WebPaymentsNotConfigured: 'web_payments_not_configured',
  /** Ödeme oturumu yok ya da başka bir aboneye ait. */
  CheckoutNotFound: 'checkout_not_found',
  /** Aynı ödeme isteği sunucuda sürüyor; birkaç saniye sonra yeniden deneyin. */
  CheckoutInProgress: 'checkout_in_progress',
  /** Ödeme sağlayıcısı oturumu açmayı reddetti. */
  CheckoutRejected: 'checkout_rejected',
  /** Karşılama akışı yok ya da yayında değil (sözleşme 3.13.1). */
  FlowNotFound: 'flow_not_found',
  /** Kullanma kodu yanlış ya da bilinmiyor (sözleşme 3.16). */
  RedemptionCodeInvalid: 'redemption_code_invalid',
  /** Kullanma kodunun süresi doldu; alıcı ödeme sonuç sayfasını yenileyince yeni kod alır. */
  RedemptionCodeExpired: 'redemption_code_expired',
  /** Web satın alması başka bir kullanıcıya bağlanmış. */
  RedemptionCodeUsed: 'redemption_code_used',
  /** Uygulamadan web ödemesi bu uygulamada kapalı (sözleşme 3.11.7). */
  WebCheckoutNotAllowed: 'web_checkout_not_allowed',
  /** Uygulamadan web ödemesi bu mağaza ülkesinde kapalı (sözleşme 3.11.7). */
  WebCheckoutCountryNotAllowed: 'web_checkout_country_not_allowed',
  /** Web ödemesi sağlayıcıda tamamlanmadı (sözleşme 3.11.5). */
  CheckoutFailed: 'checkout_failed',
  /** Kupon yok ya da kapalı (sözleşme 3.11.2, 1.5.0). */
  CouponInvalid: 'coupon_invalid',
  /** Kupon geçerlilik aralığı dışında. */
  CouponExpired: 'coupon_expired',
  /** Kuponun toplam kullanım sınırı doldu. */
  CouponLimitReached: 'coupon_limit_reached',
  /** Kuponun kişi başı kullanım sınırı doldu. */
  CouponCustomerLimit: 'coupon_customer_limit',
  /** Kupon bu ürüne uygulanamaz. */
  CouponNotApplicable: 'coupon_not_applicable',
  /** Kuponun para birimi ürünün fiyatıyla eşleşmiyor. */
  CouponCurrencyMismatch: 'coupon_currency_mismatch',
  /** Kupon indirimi fiyattan büyük. */
  CouponAmountTooHigh: 'coupon_amount_too_high',
  /** Ödeme sağlayıcısı bu kuponu desteklemiyor (ör. iyzico aboneliği). */
  CouponProviderUnsupported: 'coupon_provider_unsupported',
  /** Çok dönemli indirim bu planda uygulanamaz. */
  CouponDurationUnsupported: 'coupon_duration_unsupported',
  /** Denemeli planda yalnız sürekli indirim uygulanır. */
  CouponTrialUnsupported: 'coupon_trial_unsupported',
  /** Sağlayıcı anahtarının kupon yazma izni yok. */
  CouponProviderPermission: 'coupon_provider_permission',

  // İstemci kodları.
  ConfigurationError: 'configuration_error',
  SecretKeyNotAllowed: 'secret_key_not_allowed',
  InvalidAppUserId: 'invalid_app_user_id',
  NotConfigured: 'not_configured',
  NativeModuleUnavailable: 'native_module_unavailable',
  NetworkError: 'network_error',
  UnexpectedResponse: 'unexpected_response',
  PurchaseCancelled: 'purchase_cancelled',
  PaymentPending: 'payment_pending',
  PurchaseInProgress: 'purchase_in_progress',
  ProductNotAvailable: 'product_not_available',
  ProductAlreadyOwned: 'product_already_owned',
  StoreError: 'store_error',
  StoreNotAvailable: 'store_not_available',
  UnsupportedPlatform: 'unsupported_platform',
  /** SDK gözlemci kipinde; satın alma uygulamanın kendi koduyla yapılıp `recordPurchase` (Amazon'da `recordAmazonPurchase`) ile bildirilir. */
  ObserverModeEnabled: 'observer_mode_enabled',
  /** `recordPurchase` yalnız `configure({ observerMode: true })` ile kullanılabilir. */
  ObserverModeRequired: 'observer_mode_required',
  /** Değiştirilecek etkin Play aboneliği yok; `purchasePackage` kullanın. */
  NoActiveSubscription: 'no_active_subscription',
  /** AdServices ilişkilendirme jetonu bu cihazda ya da şu anda alınamadı (`collectAppleAdsAttribution`). */
  AppleAdsUnavailable: 'apple_ads_unavailable',
  /** Yanıt imzası doğrulanamadı (`entitlementVerification: 'enforced'`, sözleşme 3.7.3). */
  SignatureVerificationFailed: 'signature_verification_failed',
  /** Teklif bu platformda ya da bu yolla kullanılamıyor (ör. iOS'ta Google teklifi, Test Store'da teklif). */
  OfferNotSupported: 'offer_not_supported',
  /** Sistem ekranı ya da modal sunum gösterilemedi (etkin pencere/Activity yok, işletim sistemi desteklemiyor). */
  PresentationUnavailable: 'presentation_unavailable',
  /** Teklifte gösterilebilecek paywall yok (yayınlanmamış ya da mağazada paket bulunamadı). */
  PaywallNotAvailable: 'paywall_not_available',
  /** Paywall belgesinin şema sürümü bu SDK'nın desteklediğinden büyük. */
  UnsupportedPaywallSchema: 'unsupported_paywall_schema',
  /** Paywall belgesi bozuk. */
  InvalidPaywall: 'invalid_paywall',
  UnknownError: 'unknown_error',
} as const;

export type MonaryoErrorCode = (typeof MonaryoErrorCode)[keyof typeof MonaryoErrorCode];

const KNOWN_CODES = new Set<string>(Object.values(MonaryoErrorCode));

/**
 * Yerel SDK'ların farklı adlandırdığı kodların tek tip karşılıkları.
 * Solda yerel kod (Swift `MonaryoError.code`, Kotlin `MonaryoException.code` ya da köprünün ürettiği kod),
 * sağda bu paketin kodu.
 */
export const NATIVE_CODE_ALIASES: Readonly<Record<string, MonaryoErrorCode>> = {
  // Swift (MonaryoSwift)
  invalid_configuration: MonaryoErrorCode.ConfigurationError,
  decoding_failed: MonaryoErrorCode.UnexpectedResponse,
  paywall_unavailable: MonaryoErrorCode.PaywallNotAvailable,
  // Kotlin (com.monaryo)
  purchase_pending: MonaryoErrorCode.PaymentPending,
  invalid_response: MonaryoErrorCode.UnexpectedResponse,
  store_problem: MonaryoErrorCode.StoreError,
  billing_unavailable: MonaryoErrorCode.StoreNotAvailable,
  paywall_no_packages: MonaryoErrorCode.PaywallNotAvailable,
  // JS SDK / genel
  timeout: MonaryoErrorCode.NetworkError,
  http_error: MonaryoErrorCode.UnexpectedResponse,
  paywall_not_found: MonaryoErrorCode.PaywallNotAvailable,
  invalid_paywall_document: MonaryoErrorCode.InvalidPaywall,
  unsupported_flow_schema: MonaryoErrorCode.UnexpectedResponse,
  invalid_flow_document: MonaryoErrorCode.UnexpectedResponse,
  signature_verification_unavailable: MonaryoErrorCode.SignatureVerificationFailed,
  // Capacitor çekirdeği: eklenti bu platformda kayıtlı/uygulanmış değil.
  UNIMPLEMENTED: MonaryoErrorCode.NativeModuleUnavailable,
  UNAVAILABLE: MonaryoErrorCode.NativeModuleUnavailable,
};

/**
 * Mağaza kaynaklı satın alma hatalarının platformdan bağımsız nedenleri (sözleşme 7.5); `MonaryoError.failureReason`.
 * iOS (StoreKit 2), Android (Play Billing, Amazon) ve web'de aynı değerlerdir. Minor sürümlerde yeni nedenler eklenebilir;
 * tanımadığınız değeri `store_problem` gibi ele alın.
 */
export const PurchaseFailureReason = {
  /** Kullanıcı mağaza ekranını satın almadan kapattı; hata gösterilmez. */
  Cancelled: 'cancelled',
  /** Ödeme onay bekliyor (Ask to Buy, SCA, bekleyen Play satın alması); hak sonra açılır. */
  Pending: 'pending',
  /** Mağazaya ulaşılamadı; bağlantı denetlenip yeniden denenir. */
  NetworkError: 'network_error',
  /** Mağaza geçici olarak yanıt vermiyor (yalnız Google Play); sonra yeniden denenir. */
  StoreUnavailable: 'store_unavailable',
  /** Cihazda ödeme kapalı ya da kısıtlı. */
  BillingUnavailable: 'billing_unavailable',
  /** Ödeme yöntemindeki bakiye yetersiz (yalnız Google Play); başka bir ödeme yöntemi önerilir. */
  InsufficientFunds: 'insufficient_funds',
  /** İşlem bu işletim sistemi ya da mağaza uygulaması sürümünde desteklenmiyor. */
  FeatureNotSupported: 'feature_not_supported',
  /** Ürün mağazada ya da bölgede satışta değil. */
  ProductNotAvailable: 'product_not_available',
  /** Ürün zaten kullanıcıda (yalnız Google Play); `restorePurchases()` çağrılır. */
  ProductAlreadyOwned: 'product_already_owned',
  /** Ürün kullanıcıda değil (yalnız Google Play). */
  ProductNotOwned: 'product_not_owned',
  /** Kullanıcı teklif için uygun değil; teklifsiz satın alma önerilir. */
  OfferNotEligible: 'offer_not_eligible',
  /** Teklif kimliği, fiyatı, imzası ya da parametreleri geçersiz (geliştirici hatası). */
  OfferInvalid: 'offer_invalid',
  /** Uygulamanın gereken yetkisi yok (yalnız StoreKit). */
  NotEntitled: 'not_entitled',
  /** Satın alma isteği geçersiz (geliştirici hatası). */
  DeveloperError: 'developer_error',
  /** Mağaza beklenmeyen bir hata verdi; `storeCode` destek için saklanır. */
  StoreProblem: 'store_problem',
} as const;

export type PurchaseFailureReason = (typeof PurchaseFailureReason)[keyof typeof PurchaseFailureReason];

export interface MonaryoErrorOptions {
  code: MonaryoErrorCode;
  message: string;
  /** HTTP durum kodu; yalnız sunucu hatalarında doludur. */
  status?: number | null;
  /** Sunucunun `trace_id` değeri; destek taleplerinde paylaşılabilir. */
  traceId?: string | null;
  /** Sunucu hata gövdesindeki `detail`. */
  detail?: string | null;
  /** `validation_failed` hatasında alan bazlı açıklamalar. */
  fields?: Record<string, string>;
  /** Yerel katmanın ham kodu (eşlemeden önceki); hata ayıklama içindir. */
  nativeCode?: string | null;
  /** Mağaza kaynaklı hatanın nedeni (`PurchaseFailureReason`, sözleşme 7.5). */
  failureReason?: string | null;
  /** Mağazanın ham hata kodu (ör. `SERVICE_UNAVAILABLE(2)`, `StoreKitError.networkError`). */
  storeCode?: string | null;
  cause?: unknown;
}

/** SDK'nın fırlattığı tek hata tipi. */
export class MonaryoError extends Error {
  override readonly name = 'MonaryoError';
  readonly code: MonaryoErrorCode;
  readonly status: number | null;
  readonly traceId: string | null;
  readonly detail: string | null;
  readonly fields: Readonly<Record<string, string>>;
  readonly nativeCode: string | null;
  /**
   * Mağaza kaynaklı satın alma hatasının platformdan bağımsız nedeni (`PurchaseFailureReason`, sözleşme 7.5); mağaza
   * dışı hatalarda `null`. `code` değişmez: aynı `code` birden fazla nedeni kapsayabilir (ör. `store_error`). Alttaki SDK
   * sonradan yeni nedenler ekleyebildiği için tip `string`'dir.
   */
  readonly failureReason: string | null;
  /**
   * Mağazanın ham hata kodu (ör. `SERVICE_UNAVAILABLE(2)`, `StoreKitError.networkError`); bilinmiyorsa `null`. Destek
   * taleplerinde paylaşılabilir; kişisel veri ve hata iletisi içermez.
   */
  readonly storeCode: string | null;
  /**
   * Başarısız `spendCurrency` çağrısının `Idempotency-Key` değeri; diğer hatalarda `null`. Sonuç belirsizse
   * (`isRetryable` ya da `unexpected_response`) harcamayı aynı girdi ve bu anahtarla yineleyin; sunucu en çok bir kez uygular.
   */
  idempotencyKey: string | null = null;

  constructor(options: MonaryoErrorOptions) {
    super(options.message, options.cause === undefined ? undefined : { cause: options.cause });
    this.code = options.code;
    this.status = options.status ?? null;
    this.traceId = options.traceId ?? null;
    this.detail = options.detail ?? null;
    this.fields = Object.freeze({ ...(options.fields ?? {}) });
    this.nativeCode = options.nativeCode ?? null;
    this.failureReason = options.failureReason ?? null;
    this.storeCode = options.storeCode ?? null;
  }

  /** Kullanıcı satın alma akışını iptal etti mi? Genellikle kullanıcıya hata gösterilmez. */
  get userCancelled(): boolean {
    return this.code === MonaryoErrorCode.PurchaseCancelled;
  }

  /** Aynı işlem daha sonra yeniden denenebilir mi (ağ, hız sınırı, geçici mağaza sorunu)? */
  get isRetryable(): boolean {
    return (
      this.code === MonaryoErrorCode.NetworkError ||
      this.code === MonaryoErrorCode.RateLimited ||
      this.code === MonaryoErrorCode.StoreUnavailable ||
      (this.status !== null && this.status >= 500)
    );
  }
}

/** ESM/CJS kopyaları aynı uygulamada yüklendiğinde de çalışan tip koruması. */
export function isMonaryoError(value: unknown): value is MonaryoError {
  return (
    value instanceof MonaryoError ||
    (value instanceof Error && value.name === 'MonaryoError' && typeof (value as { code?: unknown }).code === 'string')
  );
}

/** Ham kodu (sunucu, yerel ya da köprü) bu paketin koduna çevirir. */
export function normalizeErrorCode(rawCode: string | null | undefined, status?: number | null): MonaryoErrorCode {
  if (rawCode) {
    if (KNOWN_CODES.has(rawCode)) return rawCode as MonaryoErrorCode;
    const alias = NATIVE_CODE_ALIASES[rawCode];
    if (alias) return alias;
  }
  if (typeof status === 'number' && status > 0) {
    // Sözleşmede olmayan yeni bir sunucu kodu: sunucu hatası olarak korunur ama tip güvenliği için genelleştirilir.
    if (status === 429) return MonaryoErrorCode.RateLimited;
    return MonaryoErrorCode.UnexpectedResponse;
  }
  return MonaryoErrorCode.UnknownError;
}

function asString(value: unknown): string | null {
  return typeof value === 'string' && value.length > 0 ? value : null;
}

function asStatus(value: unknown): number | null {
  if (typeof value === 'number' && Number.isInteger(value) && value > 0) return value;
  if (typeof value === 'string' && /^\d+$/.test(value)) return Number(value);
  return null;
}

function asFields(value: unknown): Record<string, string> {
  if (typeof value !== 'object' || value === null || Array.isArray(value)) return {};
  const result: Record<string, string> = {};
  for (const [key, item] of Object.entries(value)) {
    if (typeof item === 'string') result[key] = item;
  }
  return result;
}

/**
 * Yerel eklentinin reddettiği promise hatasını `MonaryoError`'a çevirir.
 *
 * iOS ve Android köprüleri `call.reject(message, code, error, data)` biçiminde reddeder; `data`
 * `{ code, status, traceId, detail, fields, failureReason, storeCode }` alanlarını taşır. Capacitor bunları JS tarafında
 * `CapacitorException` nesnesine `code` ve `data` olarak koyar. Web uygulaması doğrudan
 * `MonaryoError` fırlatır.
 */
export function fromNativeError(error: unknown): MonaryoError {
  if (isMonaryoError(error)) return error;
  const candidate = (typeof error === 'object' && error !== null ? error : {}) as {
    code?: unknown;
    message?: unknown;
    data?: unknown;
  };
  const userInfo = (typeof candidate.data === 'object' && candidate.data !== null ? candidate.data : {}) as Record<string, unknown>;
  const nativeCode = asString(userInfo.code) ?? asString(candidate.code);
  const status = asStatus(userInfo.status);
  const code = normalizeErrorCode(nativeCode, status);
  const message = asString(candidate.message) ?? `Monaryo: ${code}`;
  return new MonaryoError({
    code,
    message,
    status,
    traceId: asString(userInfo.traceId),
    detail: asString(userInfo.detail),
    fields: asFields(userInfo.fields),
    nativeCode,
    failureReason: asString(userInfo.failureReason),
    storeCode: asString(userInfo.storeCode),
    cause: error,
  });
}
