package com.monaryo.amazon

import android.content.Context

/** Monaryo modülleri arasında kullanılan iç arayüz; kararlı genel API değildir. */
@RequiresOptIn(message = "Monaryo modülleri arasındaki iç arayüz; uygulamada kullanmayın.")
@Retention(AnnotationRetention.BINARY)
public annotation class InternalMonaryoApi

/** Amazon Appstore ürün tipi. */
public enum class AmazonProductType(public val value: String) {
    CONSUMABLE("consumable"),
    ENTITLED("entitled"),
    SUBSCRIPTION("subscription"),
}

/** Amazon'un giriş (promosyon) fiyatı basamağı. */
public data class AmazonIntroductoryPrice(
    /** Amazon'un biçimlendirdiği fiyat. */
    val formattedPrice: String,
    /** Her dönemin süresi (ISO 8601); Amazon'un döndürdüğü dönem tanınmıyorsa boş. */
    val billingPeriod: String,
    /** Fiyatın uygulandığı dönem sayısı. */
    val billingCycleCount: Int,
)

/** Amazon Appstore'un döndürdüğü ürün. */
public data class AmazonProduct(
    /** SKU; abonelikte dönem (term) SKU'su. */
    val sku: String,
    val type: AmazonProductType,
    val title: String,
    val description: String,
    /** Amazon'un müşterinin pazarına göre biçimlendirdiği fiyat. Amazon sayısal fiyat ve para birimi vermez. */
    val formattedPrice: String,
    /** Abonelik dönemi (ISO 8601); tek seferlik üründe ya da tanınmayan dönemde `null`. */
    val subscriptionPeriod: String?,
    /** Ücretsiz deneme süresi (ISO 8601); müşteri uygun değilse Amazon döndürmez. */
    val freeTrialPeriod: String?,
    val introductoryPrice: AmazonIntroductoryPrice?,
)

/** Amazon hesabı: makbuz doğrulaması [userId] ister. */
@InternalMonaryoApi
public data class AmazonUser(
    val userId: String,
    /** Pazarın ülke kodu (ISO 3166-1 alfa-2); bilinmiyorsa `null`. */
    val marketplace: String?,
)

@InternalMonaryoApi
public data class AmazonReceipt(
    val receiptId: String,
    val sku: String,
    /** Aboneliğin dönem SKU'su; tek seferlik üründe `null`. */
    val termSku: String?,
    val type: AmazonProductType,
    val isCanceled: Boolean,
)

@InternalMonaryoApi
public data class AmazonPurchases(val user: AmazonUser, val receipts: List<AmazonReceipt>)

/** Başarısız satın alma ya da plan değişimi sonucu. */
@InternalMonaryoApi
public enum class AmazonPurchaseFailure {
    /** Amazon, kullanıcının vazgeçmesini de bu sonuçla bildirir; ayrı bir iptal kodu yoktur. */
    FAILED,
    INVALID_SKU,
    ALREADY_PURCHASED,
    PENDING,
    NOT_SUPPORTED,
    INACTIVE_BASE_SUBSCRIPTION,
    INVALID_REQUEST,
}

@InternalMonaryoApi
public sealed class AmazonPurchaseOutcome {
    public data class Completed(val purchases: AmazonPurchases) : AmazonPurchaseOutcome()
    public data class Failed(val reason: AmazonPurchaseFailure) : AmazonPurchaseOutcome()
}

/** Ürün, kullanıcı ya da makbuz sorgusu başarısız. */
@InternalMonaryoApi
public class AmazonBillingException @JvmOverloads constructor(
    /** Amazon bu çağrıyı desteklemiyor (örn. Amazon Appstore yok). */
    public val notSupported: Boolean,
    message: String,
    /** Amazon'un döndürdüğü ham durum (örn. `FAILED`); yanıt gelmediyse `null`. */
    public val storeCode: String? = null,
) : Exception(message)

/**
 * Amazon Appstore SDK soyutlaması. Gerçek uygulama isteğe bağlı `monaryo-android-amazon` modülündedir; böylece Google
 * Play kullanan uygulamanın paketine Amazon bağımlılığı girmez.
 */
@InternalMonaryoApi
public interface AmazonBillingClient {
    /** @throws AmazonBillingException */
    public suspend fun getUser(): AmazonUser

    /** Amazon'da bulunmayan SKU'lar sonuçta yer almaz. @throws AmazonBillingException */
    public suspend fun getProducts(skus: Set<String>): List<AmazonProduct>

    /** @throws AmazonBillingException */
    public suspend fun purchase(sku: String): AmazonPurchaseOutcome

    /** @param immediate `false` ise değişim dönem sonunda uygulanır. @throws AmazonBillingException */
    public suspend fun modifySubscription(sku: String, immediate: Boolean): AmazonPurchaseOutcome

    /**
     * Amazon'un bütün sayfalarını okur.
     *
     * @param all `false` ise yalnız teslimi bildirilmemiş makbuzlar; `true` ise bütün geçmiş.
     * @throws AmazonBillingException
     */
    public suspend fun getPurchases(all: Boolean): AmazonPurchases

    /** Teslimi bildirir (`FULFILLED`). Yalnız makbuz Monaryo'da doğrulandıktan sonra çağrılır. */
    public fun notifyFulfilled(receiptId: String)
}

/** `monaryo-android-amazon` modülündeki uygulama; çekirdek SDK onu yansımayla bulur. */
@InternalMonaryoApi
public interface AmazonBillingClientFactory {
    /**
     * @param onUnclaimedPurchases Hiçbir çağrının beklemediği tamamlanmış satın alma (örn. satın alma sürerken uygulama
     * yeniden başladıysa).
     */
    public fun create(context: Context, onUnclaimedPurchases: () -> Unit): AmazonBillingClient

    public companion object {
        public const val IMPLEMENTATION: String = "com.monaryo.amazon.AppstoreBillingClientFactory"
    }
}
