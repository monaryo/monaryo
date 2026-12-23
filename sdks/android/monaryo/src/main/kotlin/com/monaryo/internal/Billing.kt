package com.monaryo.internal

import android.app.Activity
import com.android.billingclient.api.BillingClient.BillingResponseCode
import com.android.billingclient.api.BillingClient.OnPurchasesUpdatedSubResponseCode
import com.android.billingclient.api.ProductDetails
import com.android.billingclient.api.Purchase
import com.monaryo.MonaryoException
import com.monaryo.PurchaseFailureReason
import com.monaryo.withStoreFailure
import kotlinx.coroutines.flow.Flow

/** Play ürün tipleri (`BillingClient.ProductType` değerleri). */
internal enum class ProductType(val value: String) {
    SUBS("subs"),
    INAPP("inapp"),
}

internal sealed class PurchaseFlowResult {
    data class Success(val purchases: List<Purchase>) : PurchaseFlowResult()
    object Cancelled : PurchaseFlowResult()
    data class Failed(
        val responseCode: Int,
        val debugMessage: String,
        /** Play'in satın alma hatasına eklediği ayrıntı (`OnPurchasesUpdatedSubResponseCode`); ayrıntı yoksa 0. */
        val subResponseCode: Int = OnPurchasesUpdatedSubResponseCode.NO_APPLICABLE_SUB_RESPONSE_CODE,
    ) : PurchaseFlowResult()
}

/** Play uygulama içi iletisinin sonucu (`InAppMessageResult`). */
internal data class InAppMessageResponse(
    /** Kullanıcı iletiden ödeme yöntemini düzeltti; abonelik durumu değişti. */
    val subscriptionStatusUpdated: Boolean,
    /** Durumu değişen aboneliğin jetonu; Play vermediyse `null`. */
    val purchaseToken: String? = null,
)

/**
 * Play Billing soyutlaması. Gerçek uygulama [PlayBillingGateway]; testlerde sahte uygulama kullanılır.
 * Hata durumunda [MonaryoException] fırlatır.
 */
internal interface BillingGateway {
    /** Satın alma akışı dışında gelen güncellemeler (örn. beklemedeki ödemenin tamamlanması). */
    val purchaseUpdates: Flow<List<Purchase>>

    suspend fun queryProductDetails(productIds: List<String>, type: ProductType): List<ProductDetails>

    suspend fun launchPurchaseFlow(
        activity: Activity,
        productDetails: ProductDetails,
        offerToken: String?,
        obfuscatedAccountId: String?,
        /** Abonelik planı değişiminde eski abonelik; olağan satın almada `null`. */
        replacement: SubscriptionReplacement? = null,
    ): PurchaseFlowResult

    suspend fun queryPurchases(type: ProductType): List<Purchase>

    suspend fun consume(purchaseToken: String)

    /** Play'in işlemle ilgili (TRANSACTIONAL) uygulama içi iletisini gösterir; ileti yoksa hemen döner. */
    suspend fun showInAppMessages(activity: Activity): InAppMessageResponse

    /** Google Play mağaza ülkesi (ISO 3166-1 alfa-2, `BillingConfig.countryCode`); okunamazsa `null`. */
    suspend fun storeCountry(): String? = null

    fun endConnection()
}

/** Play Billing yanıt kodlarını Monaryo hatalarına çevirir. */
internal object BillingErrors {
    /** `BillingResponseCode.SERVICE_TIMEOUT`; sabit kullanımdan kaldırıldı ama eski Play Store sürümleri hâlâ döndürür. */
    private const val SERVICE_TIMEOUT = -3

    /** [MonaryoException.code] geriye uyum için değişmez; ayrıntı `failureReason` ve `storeCode` alanlarındadır. */
    fun toException(
        responseCode: Int,
        debugMessage: String?,
        subResponseCode: Int = OnPurchasesUpdatedSubResponseCode.NO_APPLICABLE_SUB_RESPONSE_CODE,
    ): MonaryoException {
        val detail = debugMessage?.takeIf { it.isNotBlank() }?.let { " ($it)" }.orEmpty()
        val exception = when (responseCode) {
            BillingResponseCode.USER_CANCELED -> MonaryoException.PurchaseCancelled()
            BillingResponseCode.BILLING_UNAVAILABLE,
            BillingResponseCode.FEATURE_NOT_SUPPORTED,
            -> MonaryoException(MonaryoException.BILLING_UNAVAILABLE, "Play Billing bu cihazda kullanılamıyor$detail.")
            BillingResponseCode.ITEM_UNAVAILABLE ->
                MonaryoException(MonaryoException.PRODUCT_NOT_AVAILABLE, "Ürün Play'de satın alınamıyor$detail.")
            BillingResponseCode.ITEM_ALREADY_OWNED ->
                MonaryoException(
                    MonaryoException.PRODUCT_ALREADY_OWNED,
                    "Ürün zaten satın alınmış; restorePurchases() çağırın$detail.",
                )
            BillingResponseCode.NETWORK_ERROR,
            BillingResponseCode.SERVICE_UNAVAILABLE,
            BillingResponseCode.SERVICE_DISCONNECTED,
            -> MonaryoException(MonaryoException.STORE_PROBLEM, "Play hizmetine ulaşılamadı$detail.")
            else -> MonaryoException(
                MonaryoException.STORE_PROBLEM,
                "Play Billing hatası (kod $responseCode)$detail.",
            )
        }
        return exception.withStoreFailure(failureReason(responseCode, subResponseCode), storeCode(responseCode, subResponseCode))
    }

    /** Sözleşme 7.5 tablosundaki Google sütunu. Ayrıntı kodu varsa genel koddan önce gelir. */
    fun failureReason(
        responseCode: Int,
        subResponseCode: Int = OnPurchasesUpdatedSubResponseCode.NO_APPLICABLE_SUB_RESPONSE_CODE,
    ): String = when (subResponseCode) {
        OnPurchasesUpdatedSubResponseCode.PAYMENT_DECLINED_DUE_TO_INSUFFICIENT_FUNDS -> PurchaseFailureReason.INSUFFICIENT_FUNDS
        OnPurchasesUpdatedSubResponseCode.USER_INELIGIBLE -> PurchaseFailureReason.OFFER_NOT_ELIGIBLE
        else -> responseReason(responseCode)
    }

    private fun responseReason(responseCode: Int): String = when (responseCode) {
        BillingResponseCode.USER_CANCELED -> PurchaseFailureReason.CANCELLED
        BillingResponseCode.NETWORK_ERROR -> PurchaseFailureReason.NETWORK_ERROR
        BillingResponseCode.SERVICE_UNAVAILABLE,
        BillingResponseCode.SERVICE_DISCONNECTED,
        SERVICE_TIMEOUT,
        -> PurchaseFailureReason.STORE_UNAVAILABLE
        BillingResponseCode.BILLING_UNAVAILABLE -> PurchaseFailureReason.BILLING_UNAVAILABLE
        BillingResponseCode.FEATURE_NOT_SUPPORTED -> PurchaseFailureReason.FEATURE_NOT_SUPPORTED
        BillingResponseCode.ITEM_UNAVAILABLE -> PurchaseFailureReason.PRODUCT_NOT_AVAILABLE
        BillingResponseCode.ITEM_ALREADY_OWNED -> PurchaseFailureReason.PRODUCT_ALREADY_OWNED
        BillingResponseCode.ITEM_NOT_OWNED -> PurchaseFailureReason.PRODUCT_NOT_OWNED
        BillingResponseCode.DEVELOPER_ERROR -> PurchaseFailureReason.DEVELOPER_ERROR
        else -> PurchaseFailureReason.STORE_PROBLEM
    }

    /**
     * Ham Play kodu, `SERVICE_UNAVAILABLE(2)` biçiminde; tanınmayan kod `UNKNOWN(<kod>)` olur. Ayrıntı kodu varsa eğik
     * çizgiyle eklenir: `ERROR(6)/USER_INELIGIBLE(2)`.
     */
    fun storeCode(
        responseCode: Int,
        subResponseCode: Int = OnPurchasesUpdatedSubResponseCode.NO_APPLICABLE_SUB_RESPONSE_CODE,
    ): String {
        val name = when (responseCode) {
            SERVICE_TIMEOUT -> "SERVICE_TIMEOUT"
            BillingResponseCode.FEATURE_NOT_SUPPORTED -> "FEATURE_NOT_SUPPORTED"
            BillingResponseCode.SERVICE_DISCONNECTED -> "SERVICE_DISCONNECTED"
            BillingResponseCode.OK -> "OK"
            BillingResponseCode.USER_CANCELED -> "USER_CANCELED"
            BillingResponseCode.SERVICE_UNAVAILABLE -> "SERVICE_UNAVAILABLE"
            BillingResponseCode.BILLING_UNAVAILABLE -> "BILLING_UNAVAILABLE"
            BillingResponseCode.ITEM_UNAVAILABLE -> "ITEM_UNAVAILABLE"
            BillingResponseCode.DEVELOPER_ERROR -> "DEVELOPER_ERROR"
            BillingResponseCode.ERROR -> "ERROR"
            BillingResponseCode.ITEM_ALREADY_OWNED -> "ITEM_ALREADY_OWNED"
            BillingResponseCode.ITEM_NOT_OWNED -> "ITEM_NOT_OWNED"
            BillingResponseCode.NETWORK_ERROR -> "NETWORK_ERROR"
            else -> "UNKNOWN"
        }
        val detail = when (subResponseCode) {
            OnPurchasesUpdatedSubResponseCode.NO_APPLICABLE_SUB_RESPONSE_CODE -> return "$name($responseCode)"
            OnPurchasesUpdatedSubResponseCode.PAYMENT_DECLINED_DUE_TO_INSUFFICIENT_FUNDS ->
                "PAYMENT_DECLINED_DUE_TO_INSUFFICIENT_FUNDS"
            OnPurchasesUpdatedSubResponseCode.USER_INELIGIBLE -> "USER_INELIGIBLE"
            else -> "UNKNOWN"
        }
        return "$name($responseCode)/$detail($subResponseCode)"
    }
}
