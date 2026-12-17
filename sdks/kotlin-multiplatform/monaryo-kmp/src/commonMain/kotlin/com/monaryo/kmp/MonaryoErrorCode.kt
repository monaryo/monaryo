package com.monaryo.kmp

/**
 * Monaryo hata kodları. Sunucu kodları sözleşme (contracts/sdk-v1.md, bölüm 1) tablosuyla birebir aynıdır;
 * istemci kodları React Native, Capacitor ve Unity sarmalayıcılarıyla ortaktır.
 */
public object MonaryoErrorCode {
    // Sunucu kodları (sözleşme bölüm 1).
    public const val INVALID_API_KEY: String = "invalid_api_key"
    public const val SECRET_KEY_REQUIRED: String = "secret_key_required"
    public const val PUBLIC_KEY_NOT_ALLOWED: String = "public_key_not_allowed"
    public const val VALIDATION_FAILED: String = "validation_failed"
    public const val SUBSCRIBER_NOT_FOUND: String = "subscriber_not_found"
    public const val STORE_VERIFICATION_FAILED: String = "store_verification_failed"
    public const val STORE_NOT_CONFIGURED: String = "store_not_configured"
    public const val STORE_UNAVAILABLE: String = "store_unavailable"
    public const val PRODUCT_NOT_CONFIGURED: String = "product_not_configured"
    public const val ENVIRONMENT_MISMATCH: String = "environment_mismatch"
    public const val RATE_LIMITED: String = "rate_limited"
    public const val TRANSACTION_NOT_FOUND: String = "transaction_not_found"
    public const val ENTITLEMENT_NOT_FOUND: String = "entitlement_not_found"
    public const val STORE_ACTION_UNSUPPORTED: String = "store_action_unsupported"
    public const val SUBSCRIPTION_NOT_ACTIVE: String = "subscription_not_active"
    public const val APPROVAL_REQUIRED: String = "approval_required"

    /** Test Store bu uygulamada kapalı (409); konsoldan açılır. */
    public const val TEST_STORE_DISABLED: String = "test_store_disabled"

    /** `X-Monaryo-Nonce` biçimi geçersiz (400, sözleşme 3.7). */
    public const val INVALID_NONCE: String = "invalid_nonce"

    /** Teklif uygulamada kayıtlı değil (404, sözleşme 3.8). */
    public const val OFFER_NOT_FOUND: String = "offer_not_found"

    /** Abone teklif için uygun değil ya da teklif pasif/süresi dışında (403). */
    public const val OFFER_NOT_ELIGIBLE: String = "offer_not_eligible"

    /** Cüzdan bakiyesi yetersiz (409, sözleşme 3.10). */
    public const val INSUFFICIENT_BALANCE: String = "insufficient_balance"

    /** Aynı `Idempotency-Key` farklı bir gövdeyle kullanıldı (409). */
    public const val IDEMPOTENCY_KEY_REUSED: String = "idempotency_key_reused"

    /** Uygulamada istemciden harcama kapalı (403). */
    public const val CLIENT_SPEND_DISABLED: String = "client_spend_disabled"

    /** Sanal para birimi tanımlı değil ya da arşivlenmiş (404). */
    public const val CURRENCY_NOT_FOUND: String = "currency_not_found"

    /** İşlem bakiyeyi izin verilen üst sınırın üzerine çıkarırdı (409). */
    public const val BALANCE_LIMIT_EXCEEDED: String = "balance_limit_exceeded"

    /** Akış bulunamadı ya da yayında değil (404, sözleşme 3.13). */
    public const val FLOW_NOT_FOUND: String = "flow_not_found"

    /** Kullanma kodu yanlış ya da bilinmiyor (404, sözleşme 3.16). */
    public const val REDEMPTION_CODE_INVALID: String = "redemption_code_invalid"

    /** Kullanma kodunun süresi doldu; alıcı ödeme sonuç sayfasını yenileyince yeni kod alır (409). */
    public const val REDEMPTION_CODE_EXPIRED: String = "redemption_code_expired"

    /** Web satın alması başka bir kullanıcıya bağlanmış (409). */
    public const val REDEMPTION_CODE_USED: String = "redemption_code_used"

    // İstemci kodları.
    public const val CONFIGURATION_ERROR: String = "configuration_error"
    public const val SECRET_KEY_NOT_ALLOWED: String = "secret_key_not_allowed"
    public const val INVALID_APP_USER_ID: String = "invalid_app_user_id"
    public const val NOT_CONFIGURED: String = "not_configured"
    public const val NATIVE_MODULE_UNAVAILABLE: String = "native_module_unavailable"
    public const val NETWORK_ERROR: String = "network_error"
    public const val UNEXPECTED_RESPONSE: String = "unexpected_response"
    public const val PURCHASE_CANCELLED: String = "purchase_cancelled"
    public const val PAYMENT_PENDING: String = "payment_pending"
    public const val PURCHASE_IN_PROGRESS: String = "purchase_in_progress"
    public const val PRODUCT_NOT_AVAILABLE: String = "product_not_available"
    public const val PRODUCT_ALREADY_OWNED: String = "product_already_owned"
    public const val STORE_ERROR: String = "store_error"
    public const val STORE_NOT_AVAILABLE: String = "store_not_available"
    public const val UNSUPPORTED_PLATFORM: String = "unsupported_platform"

    /** SDK gözlemci kipinde; satın alma uygulamanın kendi koduyla yapılıp `recordPurchase` ile bildirilir. */
    public const val OBSERVER_MODE_ENABLED: String = "observer_mode_enabled"

    /** `recordPurchase` yalnız `configure(observerMode = true)` ile kullanılabilir. */
    public const val OBSERVER_MODE_REQUIRED: String = "observer_mode_required"

    /** Değiştirilecek etkin Play aboneliği yok; `purchase` kullanın. */
    public const val NO_ACTIVE_SUBSCRIPTION: String = "no_active_subscription"
    public const val UNKNOWN_ERROR: String = "unknown_error"

    /** AdServices ilişkilendirme jetonu bu cihazda ya da şu anda alınamadı (`collectAppleAdsAttribution`). */
    public const val APPLE_ADS_UNAVAILABLE: String = "apple_ads_unavailable"

    /** Yanıt imzası doğrulanamadı (`ENFORCED` kipi, sözleşme 3.7.3). */
    public const val SIGNATURE_VERIFICATION_FAILED: String = "signature_verification_failed"

    /** Teklif bu platformda ya da bu yolla kullanılamıyor (ör. Android'de Apple teklifi, Test Store'da teklif). */
    public const val OFFER_NOT_SUPPORTED: String = "offer_not_supported"

    /** Yerel ekran gösterilemedi (etkin pencere ya da Activity yok). */
    public const val PRESENTATION_UNAVAILABLE: String = "presentation_unavailable"

    /** Teklifte yayınlanmış paywall yok ya da geçerli (current) teklif tanımlı değil. */
    public const val PAYWALL_NOT_AVAILABLE: String = "paywall_not_available"

    /** Paywall'un mağazada bulunan hiç paketi yok. */
    public const val PAYWALL_NO_PACKAGES: String = "paywall_no_packages"

    /** Paywall şema sürümü bu SDK sürümünde desteklenmiyor. */
    public const val UNSUPPORTED_PAYWALL_SCHEMA: String = "unsupported_paywall_schema"

    /** Paywall belgesi bozuk. */
    public const val INVALID_PAYWALL: String = "invalid_paywall"

    private val known: Set<String> = setOf(
        INVALID_API_KEY, SECRET_KEY_REQUIRED, PUBLIC_KEY_NOT_ALLOWED, VALIDATION_FAILED, SUBSCRIBER_NOT_FOUND,
        STORE_VERIFICATION_FAILED, STORE_NOT_CONFIGURED, STORE_UNAVAILABLE, PRODUCT_NOT_CONFIGURED, ENVIRONMENT_MISMATCH,
        RATE_LIMITED, TRANSACTION_NOT_FOUND, ENTITLEMENT_NOT_FOUND, STORE_ACTION_UNSUPPORTED, SUBSCRIPTION_NOT_ACTIVE,
        APPROVAL_REQUIRED, TEST_STORE_DISABLED, INVALID_NONCE, OFFER_NOT_FOUND, OFFER_NOT_ELIGIBLE, CONFIGURATION_ERROR,
        SECRET_KEY_NOT_ALLOWED, INVALID_APP_USER_ID, NOT_CONFIGURED, NATIVE_MODULE_UNAVAILABLE, NETWORK_ERROR,
        UNEXPECTED_RESPONSE, PURCHASE_CANCELLED, PAYMENT_PENDING, PURCHASE_IN_PROGRESS, PRODUCT_NOT_AVAILABLE,
        PRODUCT_ALREADY_OWNED, STORE_ERROR, STORE_NOT_AVAILABLE, UNSUPPORTED_PLATFORM, UNKNOWN_ERROR,
        OBSERVER_MODE_ENABLED, OBSERVER_MODE_REQUIRED, NO_ACTIVE_SUBSCRIPTION, APPLE_ADS_UNAVAILABLE,
        SIGNATURE_VERIFICATION_FAILED, OFFER_NOT_SUPPORTED, PRESENTATION_UNAVAILABLE, PAYWALL_NOT_AVAILABLE,
        PAYWALL_NO_PACKAGES, UNSUPPORTED_PAYWALL_SCHEMA, INVALID_PAYWALL, INSUFFICIENT_BALANCE, IDEMPOTENCY_KEY_REUSED,
        CLIENT_SPEND_DISABLED, CURRENCY_NOT_FOUND, BALANCE_LIMIT_EXCEEDED, FLOW_NOT_FOUND,
        REDEMPTION_CODE_INVALID, REDEMPTION_CODE_EXPIRED, REDEMPTION_CODE_USED,
    )

    /** Yerel SDK'ların farklı adlandırdığı kodların tek tip karşılıkları (solda yerel kod). */
    public val nativeAliases: Map<String, String> = mapOf(
        // Swift (MonaryoSwift)
        "invalid_configuration" to CONFIGURATION_ERROR,
        "decoding_failed" to UNEXPECTED_RESPONSE,
        "paywall_unavailable" to PAYWALL_NOT_AVAILABLE,
        // Kotlin (com.monaryo)
        "purchase_pending" to PAYMENT_PENDING,
        "invalid_response" to UNEXPECTED_RESPONSE,
        "store_problem" to STORE_ERROR,
        "billing_unavailable" to STORE_NOT_AVAILABLE,
        // Genel
        "timeout" to NETWORK_ERROR,
        "http_error" to UNEXPECTED_RESPONSE,
    )

    /** Ham kodu (sunucu, yerel ya da köprü) bu paketin koduna çevirir. */
    public fun normalize(rawCode: String?, status: Int? = null): String {
        if (!rawCode.isNullOrEmpty()) {
            if (rawCode in known) return rawCode
            nativeAliases[rawCode]?.let { return it }
        }
        if (status != null && status > 0) {
            // Sözleşmede olmayan yeni bir sunucu kodu: tip güvenliği için genelleştirilir, ham kod saklanır.
            return if (status == 429) RATE_LIMITED else UNEXPECTED_RESPONSE
        }
        return UNKNOWN_ERROR
    }
}
