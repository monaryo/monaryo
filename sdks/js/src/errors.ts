/**
 * Bilinen hata kodları. Sunucunun döndürdüğü kodlar sözleşme bölüm 1'deki tablodan gelir;
 * `network_error`, `timeout`, `unexpected_response`, `http_error`, `configuration_error`,
 * `secret_key_not_allowed`, `invalid_app_user_id`, paywall kodları (`unsupported_paywall_schema`,
 * `invalid_paywall_document`, `paywall_not_found`, `paywall_no_packages`), akış kodları
 * (`unsupported_flow_schema`, `invalid_flow_document`), imza kodları
 * (`signature_verification_failed`, `signature_verification_unavailable`) ve satın alma kodları
 * (`store_not_available`, `product_not_available`, `purchase_cancelled`, `purchase_in_progress`, `payment_pending`,
 * `store_error`) SDK'nın kendi ürettiği kodlardır.
 * İleride eklenecek sunucu kodları için tip açık bırakılmıştır.
 */
export type MonaryoErrorCode =
  | 'invalid_api_key'
  | 'secret_key_required'
  | 'public_key_not_allowed'
  | 'validation_failed'
  | 'subscriber_not_found'
  | 'store_verification_failed'
  | 'store_not_configured'
  | 'store_unavailable'
  | 'product_not_configured'
  | 'environment_mismatch'
  | 'rate_limited'
  | 'transaction_not_found'
  | 'entitlement_not_found'
  | 'invalid_nonce'
  | 'offer_not_found'
  | 'offer_not_eligible'
  | 'test_store_disabled'
  | 'currency_not_found'
  | 'insufficient_balance'
  | 'client_spend_disabled'
  | 'idempotency_key_reused'
  | 'balance_limit_exceeded'
  | 'return_url_not_allowed'
  | 'buyer_required'
  | 'already_subscribed'
  | 'web_payments_not_configured'
  | 'checkout_not_found'
  | 'checkout_in_progress'
  | 'checkout_rejected'
  | 'secret_key_only'
  | 'flow_not_found'
  | 'no_web_subscription'
  | 'redemption_code_invalid'
  | 'redemption_code_expired'
  | 'redemption_code_used'
  | 'checkout_not_completed'
  | 'web_link_not_found'
  | 'coupon_invalid'
  | 'coupon_expired'
  | 'coupon_limit_reached'
  | 'coupon_customer_limit'
  | 'coupon_not_applicable'
  | 'coupon_currency_mismatch'
  | 'coupon_amount_too_high'
  | 'coupon_provider_unsupported'
  | 'coupon_duration_unsupported'
  | 'coupon_trial_unsupported'
  | 'coupon_provider_permission'
  | 'network_error'
  | 'timeout'
  | 'unexpected_response'
  | 'http_error'
  | 'configuration_error'
  | 'secret_key_not_allowed'
  | 'invalid_app_user_id'
  | 'unsupported_paywall_schema'
  | 'invalid_paywall_document'
  | 'paywall_not_found'
  | 'paywall_no_packages'
  | 'unsupported_flow_schema'
  | 'invalid_flow_document'
  | 'signature_verification_failed'
  | 'signature_verification_unavailable'
  | 'store_not_available'
  | 'product_not_available'
  | 'purchase_cancelled'
  | 'purchase_in_progress'
  | 'payment_pending'
  | 'store_error'
  | (string & {});

/**
 * Satın alma hatasının mağazadan bağımsız nedeni (sözleşme 7.5). Web ödemesinde `cancelled`, `pending`,
 * `product_not_available` ve `store_problem` üretilir; ötekiler yerel mağazalarla ortak tablodandır.
 * İleride eklenecek nedenler için tip açık bırakılmıştır.
 */
export type PurchaseFailureReason =
  | 'cancelled'
  | 'pending'
  | 'network_error'
  | 'store_unavailable'
  | 'billing_unavailable'
  | 'insufficient_funds'
  | 'feature_not_supported'
  | 'product_not_available'
  | 'product_already_owned'
  | 'product_not_owned'
  | 'offer_not_eligible'
  | 'offer_invalid'
  | 'not_entitled'
  | 'developer_error'
  | 'store_problem'
  | (string & {});

export interface MonaryoErrorOptions {
  code: MonaryoErrorCode;
  /** HTTP durum kodu; istek sunucuya ulaşmadıysa ya da hata yerelse `0`. */
  status: number;
  message?: string;
  traceId?: string | null;
  title?: string | null;
  detail?: string | null;
  fields?: Record<string, string> | null;
  /** Satın alma hatasının nedeni (sözleşme 7.5). */
  failureReason?: PurchaseFailureReason | null;
  /** Mağazanın ham hata kodu; en çok 80 yazdırılabilir ASCII karakter, kişisel veri ve ileti içermez. */
  storeCode?: string | null;
  cause?: unknown;
}

/** SDK'nın fırlattığı tip güvenli hata. */
export class MonaryoError extends Error {
  override readonly name: string = 'MonaryoError';
  readonly code: MonaryoErrorCode;
  readonly status: number;
  readonly traceId: string | null;
  readonly title: string | null;
  readonly detail: string | null;
  readonly fields: Record<string, string> | null;
  /**
   * Satın alma hatasının nedeni (sözleşme 7.5); `code` değişmeden kalır. Satın alma dışındaki hatalarda `null`.
   * `cancelled` ise hata gösterilmez, `pending` ise hak sonra açılır.
   */
  readonly failureReason: PurchaseFailureReason | null;
  /** Mağazanın ham hata kodu (destek ve tanı için); mağaza kod vermediyse `null`. Web ödemesinde sağlayıcı kod iletmez. */
  readonly storeCode: string | null;
  /**
   * Bakiyeyi değiştiren cüzdan isteklerinde (`spendCurrency` ve sunucu SDK'sının yazma yöntemleri) ve web ödeme
   * oturumu açılırken gönderilen
   * `Idempotency-Key`; diğer hatalarda `null`. Sonuç belirsizse (`network_error`, `timeout`, 5xx) aynı istek bu
   * anahtarla yinelenir ve sunucu işlemi en çok bir kez uygular.
   */
  idempotencyKey: string | null = null;

  constructor(options: MonaryoErrorOptions) {
    super(options.message ?? defaultMessage(options), options.cause === undefined ? undefined : { cause: options.cause });
    this.code = options.code;
    this.status = options.status;
    this.traceId = options.traceId ?? null;
    this.title = options.title ?? null;
    this.detail = options.detail ?? null;
    this.fields = options.fields ?? null;
    this.failureReason = options.failureReason ?? null;
    this.storeCode = options.storeCode ?? null;
  }
}

function defaultMessage(options: MonaryoErrorOptions): string {
  const parts = [`Monaryo: ${options.code}`];
  if (options.status) parts.push(`(HTTP ${options.status})`);
  if (options.detail) parts.push(`- ${options.detail}`);
  else if (options.title) parts.push(`- ${options.title}`);
  return parts.join(' ');
}

/**
 * `instanceof` yerine kullanılabilecek tip koruması. ESM ve CJS kopyaları aynı uygulamada
 * yüklendiğinde `instanceof` yanlış sonuç verebileceği için ada göre de kontrol eder.
 */
export function isMonaryoError(value: unknown): value is MonaryoError {
  return (
    value instanceof MonaryoError ||
    (value instanceof Error && value.name === 'MonaryoError' && typeof (value as MonaryoError).code === 'string')
  );
}

/** Webhook doğrulama hatası kodları. */
export type MonaryoWebhookErrorCode =
  | 'invalid_secret'
  | 'missing_header'
  | 'invalid_header'
  | 'invalid_signature'
  | 'timestamp_out_of_tolerance'
  | 'invalid_payload';

/** Webhook isteği doğrulanamadığında fırlatılır. Bu durumda istek reddedilmelidir (ör. HTTP 400). */
export class MonaryoWebhookError extends Error {
  override readonly name: string = 'MonaryoWebhookError';
  readonly code: MonaryoWebhookErrorCode;

  constructor(code: MonaryoWebhookErrorCode, message: string, options?: { cause?: unknown }) {
    super(message, options?.cause === undefined ? undefined : { cause: options.cause });
    this.code = code;
  }
}

/** `MonaryoWebhookError` için ESM/CJS güvenli tip koruması. */
export function isMonaryoWebhookError(value: unknown): value is MonaryoWebhookError {
  return (
    value instanceof MonaryoWebhookError ||
    (value instanceof Error && value.name === 'MonaryoWebhookError' && typeof (value as MonaryoWebhookError).code === 'string')
  );
}
