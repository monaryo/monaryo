package com.monaryo

import java.util.Date

/** Abonenin güncel hak ve satın alma durumu (`GET /sdk/v1/subscribers/{appUserId}`). */
public data class CustomerInfo(
    val appUserId: String,
    val originalAppUserId: String?,
    val firstSeenAt: Date?,
    val requestedAt: Date?,
    val managementUrl: String?,
    /** Uygulamada tanımlı, en az bir kez satın alınmış her hak; etkin olmayanlar da dahil. */
    val entitlements: Map<String, EntitlementInfo>,
    val subscriptions: List<SubscriptionInfo>,
    val nonSubscriptions: List<NonSubscriptionTransaction>,
    /**
     * Yalnız satın alma yanıtlarında dolu olabilir. `false` ise işlem başka bir
     * `appUserId`'ye aittir ve hak bu kullanıcıda görünmez.
     */
    val transferred: Boolean? = null,
    /**
     * Yanıt imzasının doğrulama sonucu (sözleşme 3.7). Önbellekten dönen değer, kaydedildiği andaki sonucu taşır;
     * `disabled` kipinde ve eski önbellek kayıtlarında [VerificationResult.NOT_REQUESTED].
     */
    val verification: VerificationResult = VerificationResult.NOT_REQUESTED,
) {
    /** Yalnız etkin haklar. */
    val activeEntitlements: Map<String, EntitlementInfo>
        get() = entitlements.filterValues { it.isActive }

    /** Etkin haklardan en az biri geçici mi: mağaza cihazda doğruladı, sunucu henüz onaylamadı (sözleşme 7.7)? */
    val hasProvisionalEntitlements: Boolean
        get() = entitlements.values.any { it.isActive && it.isProvisional }

    /** Verilen hakkın etkin olup olmadığı. */
    public fun isEntitlementActive(identifier: String): Boolean =
        entitlements[identifier]?.isActive == true
}

/** Tek bir hakkın (entitlement) durumu. */
public data class EntitlementInfo(
    val identifier: String,
    val isActive: Boolean,
    val productId: String,
    val store: Store,
    val periodType: PeriodType,
    val purchasedAt: Date?,
    val expiresAt: Date?,
    val willRenew: Boolean,
    val isSandbox: Boolean,
    val billingIssueDetectedAt: Date?,
    val unsubscribeDetectedAt: Date?,
    /**
     * `true` ise satın almayı yalnız cihazdaki mağaza doğruladı, Monaryo sunucusu henüz onaylamadı (sözleşme 7.7). Erişim
     * geçicidir ve en geç [expiresAt] anında biter; sunucuya ulaşılınca yerini sunucunun yanıtı alır.
     */
    val isProvisional: Boolean = false,
)

/** Abonelik kaydı. */
public data class SubscriptionInfo(
    val productId: String,
    val store: Store,
    val status: SubscriptionStatus,
    val periodType: PeriodType,
    val purchasedAt: Date?,
    val originalPurchasedAt: Date?,
    val expiresAt: Date?,
    val willRenew: Boolean,
    val isSandbox: Boolean,
    /** Birim × 1.000.000; bilinmiyorsa `null`. */
    val priceMicros: Long?,
    /** ISO 4217 para birimi. */
    val currency: String?,
)

/** Abonelik dışı (tek seferlik) satın alma kaydı. */
public data class NonSubscriptionTransaction(
    val productId: String,
    val store: Store,
    val purchasedAt: Date?,
    val transactionId: String?,
    val isSandbox: Boolean,
)

/** Satın almanın yapıldığı mağaza. */
public enum class Store(public val value: String) {
    APPLE("apple"),
    GOOGLE("google"),

    /** Amazon Appstore (sözleşme 3.12). */
    AMAZON("amazon"),

    /** Web ödemesi: Stripe (sözleşme 3.11). */
    STRIPE("stripe"),

    /** Web ödemesi: Paddle (sözleşme 3.11). */
    PADDLE("paddle"),

    /** Web ödemesi: iyzico (sözleşme 3.11). */
    IYZICO("iyzico"),

    /** Monaryo Test Store (sözleşme 3.9); her zaman sandbox. */
    TEST("test"),
    UNKNOWN("unknown");

    /** Satın alma web ödeme sağlayıcısında mı yapıldı (sözleşme 3.11)? */
    public val isWeb: Boolean get() = this == STRIPE || this == PADDLE || this == IYZICO

    public companion object {
        public fun fromValue(value: String?): Store = entries.firstOrNull { it.value == value } ?: UNKNOWN
    }
}

/** Dönem tipi. */
public enum class PeriodType(public val value: String) {
    NORMAL("normal"),
    TRIAL("trial"),
    INTRO("intro"),
    UNKNOWN("unknown");

    public companion object {
        public fun fromValue(value: String?): PeriodType = entries.firstOrNull { it.value == value } ?: UNKNOWN
    }
}

/** Abonelik durumu. */
public enum class SubscriptionStatus(public val value: String) {
    ACTIVE("active"),
    IN_GRACE_PERIOD("in_grace_period"),
    IN_BILLING_RETRY("in_billing_retry"),
    PAUSED("paused"),
    EXPIRED("expired"),
    REVOKED("revoked"),
    UNKNOWN("unknown");

    public companion object {
        public fun fromValue(value: String?): SubscriptionStatus =
            entries.firstOrNull { it.value == value } ?: UNKNOWN
    }
}

/** İmzalı yanıt doğrulama kipi (sözleşme 3.7.3). */
public enum class EntitlementVerificationMode {
    /** İmza istenmez ve doğrulanmaz; sonuç her zaman [VerificationResult.NOT_REQUESTED]. */
    DISABLED,

    /** İmza doğrulanır, sonuç [CustomerInfo.verification] alanına yazılır; haklar yine döner. Varsayılan. */
    INFORMATIONAL,

    /** Güvenilmez yanıtta `signature_verification_failed` hatası fırlatılır ve önbellek güncellenmez. */
    ENFORCED,
}

/** Yanıt imzasının doğrulama sonucu. */
public enum class VerificationResult(public val value: String) {
    /** Doğrulama yapılmadı (kip `disabled` ya da eski önbellek kaydı). */
    NOT_REQUESTED("notRequested"),

    /** İmza geçerli; yanıt Monaryo'dan değiştirilmeden geldi. */
    VERIFIED("verified"),

    /** İmza yok, geçersiz, süresi geçmiş ya da anahtar bulunamadı. */
    FAILED("failed");

    public companion object {
        public fun fromValue(value: String?): VerificationResult =
            entries.firstOrNull { it.value == value } ?: NOT_REQUESTED
    }
}

/** [Monaryo.logIn] sonucu. */
public data class LogInResult(
    val customerInfo: CustomerInfo,
    /** `newAppUserId` ile yeni bir abone oluşturulduysa `true`. */
    val created: Boolean,
)
