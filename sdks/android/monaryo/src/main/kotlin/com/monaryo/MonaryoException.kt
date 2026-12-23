package com.monaryo

/**
 * Monaryo SDK'sının ürettiği tüm hataların tabanı.
 *
 * Sunucu hatalarında [code], [status] ve [traceId] sunucunun hata gövdesinden gelir
 * (`code`, `status`, `trace_id`). İstemci tarafı hatalarda [status] `null` olur.
 */
public open class MonaryoException(
    /** Makinece okunabilir hata kodu; örn. `invalid_api_key`, `purchase_cancelled`. */
    public val code: String,
    message: String,
    /** HTTP durum kodu; istemci tarafı hatalarda `null`. */
    public val status: Int? = null,
    /** Sunucunun `trace_id` değeri; destek taleplerinde paylaşılabilir. */
    public val traceId: String? = null,
    /** `validation_failed` hatasında alan bazlı açıklamalar. */
    public val fields: Map<String, String> = emptyMap(),
    cause: Throwable? = null,
) : Exception(message, cause) {

    /**
     * Başarısız [Monaryo.spendCurrency] çağrısının `Idempotency-Key` değeri; diğer hatalarda `null`.
     *
     * Sonuç belirsizse ([isTransient] ya da `invalid_response`) harcamayı aynı girdi ve bu anahtarla, kimlik
     * değişmeden yineleyin; sunucu en çok bir kez uygular.
     */
    public var idempotencyKey: String? = null
        internal set

    /**
     * Mağaza kaynaklı satın alma hatasının platformdan bağımsız nedeni ([PurchaseFailureReason], sözleşme 7.5); mağaza
     * dışı hatalarda `null`. [code] değişmez: aynı [code] birden fazla nedeni kapsayabilir (örn. `store_problem`).
     */
    public var failureReason: String? = null
        internal set

    /**
     * Mağazanın ham hata kodu (örn. `SERVICE_UNAVAILABLE(2)`, Amazon'da `INVALID_SKU`); bilinmiyorsa `null`. Destek
     * taleplerinde paylaşılabilir; kişisel veri ve hata iletisi içermez.
     */
    public var storeCode: String? = null
        internal set

    /** Kullanıcı satın alma ekranını kapattı ya da işlemi iptal etti. */
    public class PurchaseCancelled : MonaryoException(
        code = PURCHASE_CANCELLED,
        message = "Satın alma kullanıcı tarafından iptal edildi.",
    ) {
        init {
            failureReason = PurchaseFailureReason.CANCELLED
        }
    }

    /**
     * Satın alma beklemede (örneğin nakit ödeme ya da ebeveyn onayı bekleniyor).
     * Ödeme tamamlandığında SDK işlemi otomatik olarak Monaryo'ya bildirir ve
     * [Monaryo.customerInfoFlow] güncellenir.
     */
    public class PurchasePending : MonaryoException(
        code = PURCHASE_PENDING,
        message = "Satın alma beklemede; ödeme tamamlandığında haklar güncellenecek.",
    ) {
        init {
            failureReason = PurchaseFailureReason.PENDING
        }
    }

    /** Ağ bağlantısı kurulamadı ya da yeniden denemelerden sonra yanıt alınamadı. */
    public class NetworkError(cause: Throwable?) : MonaryoException(
        code = NETWORK_ERROR,
        message = "Monaryo sunucusuna ulaşılamadı.",
        cause = cause,
    )

    /**
     * Paywall belgesinin `schemaVersion` değeri SDK'nın tanıdığından ([PaywallDocument.SUPPORTED_SCHEMA_VERSION])
     * büyük; paywall çizilmez. SDK güncellendiğinde çizilebilir.
     */
    public class UnsupportedPaywallSchema(
        /** Belgedeki şema sürümü. */
        public val schemaVersion: Int,
    ) : MonaryoException(
        code = UNSUPPORTED_PAYWALL_SCHEMA,
        message = "Paywall şema sürümü $schemaVersion desteklenmiyor " +
            "(en çok ${PaywallDocument.SUPPORTED_SCHEMA_VERSION}).",
    )

    /** Hatanın çevrimdışı önbelleğe dönüşü haklı kılan geçici bir ağ/sunucu sorunu olup olmadığı. */
    public val isTransient: Boolean
        get() = this is NetworkError || status == 429 || (status != null && status >= 500)

    override fun toString(): String =
        "MonaryoException(code=$code, status=$status, traceId=$traceId, message=$message)"

    public companion object {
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
        public const val INVALID_NONCE: String = "invalid_nonce"
        public const val OFFER_NOT_FOUND: String = "offer_not_found"
        public const val OFFER_NOT_ELIGIBLE: String = "offer_not_eligible"
        public const val TEST_STORE_DISABLED: String = "test_store_disabled"
        public const val INSUFFICIENT_BALANCE: String = "insufficient_balance"
        public const val IDEMPOTENCY_KEY_REUSED: String = "idempotency_key_reused"
        public const val CLIENT_SPEND_DISABLED: String = "client_spend_disabled"
        public const val CURRENCY_NOT_FOUND: String = "currency_not_found"
        public const val BALANCE_LIMIT_EXCEEDED: String = "balance_limit_exceeded"

        /** Akış yok, arşivde ya da uygulamanın ortamında yayında değil ([Monaryo.getFlow]). */
        public const val FLOW_NOT_FOUND: String = "flow_not_found"

        /** Kullanma kodu yanlış ya da bilinmiyor ([Monaryo.redeemWebPurchase]). */
        public const val REDEMPTION_CODE_INVALID: String = "redemption_code_invalid"

        /** Kullanma kodunun süresi doldu; alıcı ödeme sonuç sayfasını yenileyince yeni kod alır. */
        public const val REDEMPTION_CODE_EXPIRED: String = "redemption_code_expired"

        /** Web satın alması başka bir kullanıcıya bağlanmış. */
        public const val REDEMPTION_CODE_USED: String = "redemption_code_used"

        // Web ödemesi kupon hataları (sözleşme bölüm 1 ve 3.11.2, 1.5.0); kupon uygulanamazsa ödeme oturumu açılmaz.
        /** Kupon yok ya da kapalı. */
        public const val COUPON_INVALID: String = "coupon_invalid"

        /** Kupon geçerlilik aralığının dışında. */
        public const val COUPON_EXPIRED: String = "coupon_expired"

        /** Kuponun toplam kullanım sınırı doldu. */
        public const val COUPON_LIMIT_REACHED: String = "coupon_limit_reached"

        /** Kuponun kişi başı kullanım sınırı doldu. */
        public const val COUPON_CUSTOMER_LIMIT: String = "coupon_customer_limit"

        /** Kupon bu ürüne uygulanamaz. */
        public const val COUPON_NOT_APPLICABLE: String = "coupon_not_applicable"

        /** Kuponun para birimi ürününkiyle uyuşmuyor. */
        public const val COUPON_CURRENCY_MISMATCH: String = "coupon_currency_mismatch"

        /** Kuponun indirim tutarı ürün fiyatını aşıyor. */
        public const val COUPON_AMOUNT_TOO_HIGH: String = "coupon_amount_too_high"

        /** Ödeme sağlayıcısı bu üründe indirimi desteklemiyor (ör. iyzico aboneliği). */
        public const val COUPON_PROVIDER_UNSUPPORTED: String = "coupon_provider_unsupported"

        /** Çok dönemli indirim bu planda uygulanamaz (Stripe yalnız aylık ve yıllık planda uygular). */
        public const val COUPON_DURATION_UNSUPPORTED: String = "coupon_duration_unsupported"

        /** Denemeli planda yalnız sürekli indirim kabul edilir. */
        public const val COUPON_TRIAL_UNSUPPORTED: String = "coupon_trial_unsupported"

        /** Stripe anahtarının kupon yazma izni yok (409). */
        public const val COUPON_PROVIDER_PERMISSION: String = "coupon_provider_permission"

        // İstemci kodları.
        public const val PURCHASE_CANCELLED: String = "purchase_cancelled"

        /** Paketin web ürünü yok (sözleşme 3.11.6). */
        public const val STORE_NOT_AVAILABLE: String = "store_not_available"

        /** Web ödemesi sağlayıcıda tamamlanmadı (kart reddi, 3-D Secure; sözleşme 3.11.5). */
        public const val CHECKOUT_FAILED: String = "checkout_failed"

        /** Uygulamadan web ödemesi bu uygulamada kapalı (sözleşme 3.11.7). */
        public const val WEB_CHECKOUT_NOT_ALLOWED: String = "web_checkout_not_allowed"

        /** Uygulamadan web ödemesi bu mağaza ülkesinde kapalı (sözleşme 3.11.7). */
        public const val WEB_CHECKOUT_COUNTRY_NOT_ALLOWED: String = "web_checkout_country_not_allowed"
        public const val PURCHASE_PENDING: String = "purchase_pending"
        public const val NETWORK_ERROR: String = "network_error"
        public const val INVALID_RESPONSE: String = "invalid_response"
        public const val UNKNOWN_ERROR: String = "unknown_error"
        public const val INVALID_APP_USER_ID: String = "invalid_app_user_id"
        public const val BILLING_UNAVAILABLE: String = "billing_unavailable"
        public const val PRODUCT_NOT_AVAILABLE: String = "product_not_available"
        public const val PRODUCT_ALREADY_OWNED: String = "product_already_owned"
        public const val STORE_PROBLEM: String = "store_problem"
        public const val UNSUPPORTED_PAYWALL_SCHEMA: String = "unsupported_paywall_schema"
        public const val INVALID_PAYWALL: String = "invalid_paywall"
        public const val PAYWALL_NOT_AVAILABLE: String = "paywall_not_available"
        public const val PAYWALL_NO_PACKAGES: String = "paywall_no_packages"

        /** `enforced` doğrulama kipinde yanıt imzası doğrulanamadı (sözleşme 3.7.3); önbellek güncellenmez. */
        public const val SIGNATURE_VERIFICATION_FAILED: String = "signature_verification_failed"

        /** Değiştirilecek etkin Play aboneliği yok ([Monaryo.changeSubscription]). */
        public const val NO_ACTIVE_SUBSCRIPTION: String = "no_active_subscription"

        /** Gözlemci kipinde satın almayı uygulama yapar; SDK'nın satın alma işlevleri ve hazır paywall'u kapalıdır. */
        public const val OBSERVER_MODE_ENABLED: String = "observer_mode_enabled"

        /** [Monaryo.recordPurchase] yalnız gözlemci kipinde çağrılır. */
        public const val OBSERVER_MODE_REQUIRED: String = "observer_mode_required"

        /** Teklif bu platformda ya da bu çağrıyla kullanılamaz (örn. Apple teklifi Android'de). */
        public const val OFFER_NOT_SUPPORTED: String = "offer_not_supported"
    }
}

/** Hatayı mağaza nedeni ve ham mağaza koduyla işaretler (sözleşme 7.5). */
internal fun <T : MonaryoException> T.withStoreFailure(reason: String, storeCode: String? = null): T = apply {
    failureReason = reason
    this.storeCode = storeCode
}
