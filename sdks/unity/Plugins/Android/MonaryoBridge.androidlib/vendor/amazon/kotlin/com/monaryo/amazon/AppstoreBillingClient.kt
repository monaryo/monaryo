@file:OptIn(InternalMonaryoApi::class)

package com.monaryo.amazon

import android.content.Context
import com.amazon.device.iap.ModifySubscriptionListener
import com.amazon.device.iap.PurchasingListener
import com.amazon.device.iap.PurchasingService
import com.amazon.device.iap.model.FulfillmentResult
import com.amazon.device.iap.model.ModifySubscriptionResponse
import com.amazon.device.iap.model.Product
import com.amazon.device.iap.model.ProductDataResponse
import com.amazon.device.iap.model.ProductType
import com.amazon.device.iap.model.ProrationMode
import com.amazon.device.iap.model.PurchaseResponse
import com.amazon.device.iap.model.PurchaseUpdatesResponse
import com.amazon.device.iap.model.Receipt
import com.amazon.device.iap.model.RequestId
import com.amazon.device.iap.model.UserData
import com.amazon.device.iap.model.UserDataResponse
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout

/** Çekirdek SDK'nın yansımayla kurduğu fabrika. */
@InternalMonaryoApi
public class AppstoreBillingClientFactory : AmazonBillingClientFactory {
    override fun create(context: Context, onUnclaimedPurchases: () -> Unit): AmazonBillingClient =
        AppstoreBillingClient(context.applicationContext, PurchasingServiceApi, Dispatchers.Main.immediate, onUnclaimedPurchases)
}

/** `PurchasingService` statik yöntemleri; testte sahte uygulama verilir. */
internal interface AppstoreApi {
    fun register(context: Context, purchasing: PurchasingListener, modification: ModifySubscriptionListener)
    fun getUserData(): RequestId
    fun getProductData(skus: Set<String>): RequestId
    fun getPurchaseUpdates(reset: Boolean): RequestId
    fun purchase(sku: String): RequestId
    fun modifySubscription(sku: String, mode: ProrationMode): RequestId
    fun notifyFulfillment(receiptId: String, result: FulfillmentResult)
}

internal object PurchasingServiceApi : AppstoreApi {
    override fun register(context: Context, purchasing: PurchasingListener, modification: ModifySubscriptionListener) {
        PurchasingService.registerListener(context, purchasing)
        PurchasingService.registerListener(context, modification)
        // Çocuk hesabında ebeveyn onayı: çağrılmazsa Amazon bekleyen satın almayı bildirmez.
        PurchasingService.enablePendingPurchases()
    }

    override fun getUserData(): RequestId = PurchasingService.getUserData()
    override fun getProductData(skus: Set<String>): RequestId = PurchasingService.getProductData(skus)
    override fun getPurchaseUpdates(reset: Boolean): RequestId = PurchasingService.getPurchaseUpdates(reset)
    override fun purchase(sku: String): RequestId = PurchasingService.purchase(sku)
    override fun modifySubscription(sku: String, mode: ProrationMode): RequestId = PurchasingService.modifySubscription(sku, mode)
    override fun notifyFulfillment(receiptId: String, result: FulfillmentResult) =
        PurchasingService.notifyFulfillment(receiptId, result)
}

/**
 * Amazon yanıtları ortak bir dinleyiciye ana iş parçacığında gelir ve [RequestId] ile eşleşir. İstekler de ana iş parçacığında
 * yapılır; böylece yanıt, istek kimliği kaydedilmeden gelemez.
 */
internal class AppstoreBillingClient(
    context: Context,
    private val api: AppstoreApi,
    private val dispatcher: CoroutineDispatcher,
    private val onUnclaimedPurchases: () -> Unit,
    private val queryTimeoutMillis: Long = QUERY_TIMEOUT_MILLIS,
) : AmazonBillingClient, PurchasingListener, ModifySubscriptionListener {
    private val pending = HashMap<RequestId, CompletableDeferred<Any>>()

    init {
        api.register(context, this, this)
    }

    override suspend fun getUser(): AmazonUser {
        val response = query<UserDataResponse> { api.getUserData() }
        check(response.requestStatus == UserDataResponse.RequestStatus.SUCCESSFUL, response.requestStatus, "Amazon kullanıcı bilgisi")
        return response.userData.toUser()
    }

    override suspend fun getProducts(skus: Set<String>): List<AmazonProduct> = skus.chunked(MAX_SKUS).flatMap { chunk ->
        val response = query<ProductDataResponse> { api.getProductData(chunk.toSet()) }
        check(response.requestStatus == ProductDataResponse.RequestStatus.SUCCESSFUL, response.requestStatus, "Amazon ürün bilgisi")
        // Aboneliğin üst (parent) SKU'sunun fiyatı yoktur ve satın alınamaz.
        response.productData.orEmpty().values.filter { !it.price.isNullOrBlank() }.map { it.toAmazonProduct() }
    }

    override suspend fun purchase(sku: String): AmazonPurchaseOutcome {
        val response = request<PurchaseResponse> { api.purchase(sku) }
        val reason = when (response.requestStatus) {
            PurchaseResponse.RequestStatus.SUCCESSFUL -> {
                return AmazonPurchaseOutcome.Completed(
                    AmazonPurchases(response.userData.toUser(), listOfNotNull(response.receipt?.toAmazonReceipt())),
                )
            }
            PurchaseResponse.RequestStatus.INVALID_SKU -> AmazonPurchaseFailure.INVALID_SKU
            PurchaseResponse.RequestStatus.ALREADY_PURCHASED -> AmazonPurchaseFailure.ALREADY_PURCHASED
            PurchaseResponse.RequestStatus.PENDING -> AmazonPurchaseFailure.PENDING
            PurchaseResponse.RequestStatus.NOT_SUPPORTED -> AmazonPurchaseFailure.NOT_SUPPORTED
            PurchaseResponse.RequestStatus.INACTIVE_BASE_SUBSCRIPTION -> AmazonPurchaseFailure.INACTIVE_BASE_SUBSCRIPTION
            PurchaseResponse.RequestStatus.FAILED, null -> AmazonPurchaseFailure.FAILED
        }
        return AmazonPurchaseOutcome.Failed(reason)
    }

    override suspend fun modifySubscription(sku: String, immediate: Boolean): AmazonPurchaseOutcome {
        val mode = if (immediate) ProrationMode.IMMEDIATE else ProrationMode.DEFERRED
        val response = request<ModifySubscriptionResponse> { api.modifySubscription(sku, mode) }
        val reason = when (response.requestStatus) {
            ModifySubscriptionResponse.RequestStatus.SUCCESSFUL -> {
                val receipts = response.receipts.orEmpty().map { it.toAmazonReceipt() }
                return AmazonPurchaseOutcome.Completed(AmazonPurchases(response.userData.toUser(), receipts))
            }
            ModifySubscriptionResponse.RequestStatus.INVALID_SKU -> AmazonPurchaseFailure.INVALID_SKU
            ModifySubscriptionResponse.RequestStatus.INVALID_REQUEST -> AmazonPurchaseFailure.INVALID_REQUEST
            ModifySubscriptionResponse.RequestStatus.NOT_SUPPORTED -> AmazonPurchaseFailure.NOT_SUPPORTED
            ModifySubscriptionResponse.RequestStatus.FAILED, null -> AmazonPurchaseFailure.FAILED
        }
        return AmazonPurchaseOutcome.Failed(reason)
    }

    override suspend fun getPurchases(all: Boolean): AmazonPurchases {
        val receipts = mutableListOf<AmazonReceipt>()
        while (true) {
            val response = query<PurchaseUpdatesResponse> { api.getPurchaseUpdates(all) }
            check(response.requestStatus == PurchaseUpdatesResponse.RequestStatus.SUCCESSFUL, response.requestStatus, "Amazon satın alma listesi")
            receipts += response.receipts.orEmpty().map { it.toAmazonReceipt() }
            if (!response.hasMore()) return AmazonPurchases(response.userData.toUser(), receipts.distinctBy { it.receiptId })
        }
    }

    override fun notifyFulfilled(receiptId: String) = api.notifyFulfillment(receiptId, FulfillmentResult.FULFILLED)

    override fun onUserDataResponse(response: UserDataResponse) {
        resolve(response.requestId, response)
    }

    override fun onProductDataResponse(response: ProductDataResponse) {
        resolve(response.requestId, response)
    }

    override fun onPurchaseUpdatesResponse(response: PurchaseUpdatesResponse) {
        resolve(response.requestId, response)
    }

    override fun onPurchaseResponse(response: PurchaseResponse) {
        val claimed = resolve(response.requestId, response)
        if (!claimed && response.requestStatus == PurchaseResponse.RequestStatus.SUCCESSFUL) onUnclaimedPurchases()
    }

    override fun onModifySubscriptionResponse(response: ModifySubscriptionResponse) {
        val claimed = resolve(response.requestId, response)
        if (!claimed && response.requestStatus == ModifySubscriptionResponse.RequestStatus.SUCCESSFUL) onUnclaimedPurchases()
    }

    private fun resolve(id: RequestId?, response: Any): Boolean =
        synchronized(pending) { pending.remove(id) }?.complete(response) ?: false

    private suspend fun <T : Any> request(send: () -> RequestId): T {
        val deferred = CompletableDeferred<Any>()
        var id: RequestId? = null
        try {
            withContext(dispatcher) { id = send().also { synchronized(pending) { pending[it] = deferred } } }
            @Suppress("UNCHECKED_CAST")
            return deferred.await() as T
        } finally {
            // Beklemesi iptal edilen satın almanın yanıtı sahipsiz sayılır ve eşitlemeyle bildirilir.
            synchronized(pending) { pending.remove(id) }
        }
    }

    private suspend fun <T : Any> query(send: () -> RequestId): T = try {
        withTimeout(queryTimeoutMillis) { request<T>(send) }
    } catch (_: TimeoutCancellationException) {
        throw AmazonBillingException(notSupported = false, "Amazon Appstore yanıt vermedi.")
    }

    private fun check(successful: Boolean, status: Enum<*>?, what: String) {
        if (successful) return
        throw AmazonBillingException(notSupported = status?.name == "NOT_SUPPORTED", "$what alınamadı (${status?.name}).", status?.name)
    }

    private fun UserData?.toUser(): AmazonUser {
        val id = this?.userId?.takeIf { it.isNotBlank() }
            ?: throw AmazonBillingException(notSupported = false, "Amazon kullanıcı kimliği yok; Amazon hesabında oturum açılmamış olabilir.")
        return AmazonUser(id, marketplace?.takeIf { it.isNotBlank() } ?: countryCode?.takeIf { it.isNotBlank() })
    }

    private fun Receipt.toAmazonReceipt() = AmazonReceipt(
        receiptId = receiptId,
        sku = sku,
        termSku = termSku?.takeIf { it.isNotBlank() },
        type = productType.toAmazonType(),
        isCanceled = isCanceled,
    )

    private fun Product.toAmazonProduct() = AmazonProduct(
        sku = sku,
        type = productType.toAmazonType(),
        title = title.orEmpty(),
        description = description.orEmpty(),
        formattedPrice = price,
        subscriptionPeriod = AmazonPeriod.toIso(subscriptionPeriod),
        freeTrialPeriod = AmazonPeriod.toIso(freeTrialPeriod),
        introductoryPrice = promotions.orEmpty().firstOrNull { it.promotionType.equals("Introductory", ignoreCase = true) }
            ?.promotionPlans?.firstOrNull()
            ?.let { AmazonIntroductoryPrice(it.promotionPrice, AmazonPeriod.toIso(it.promotionPricePeriod).orEmpty(), it.promotionPriceCycles) },
    )

    private fun ProductType.toAmazonType(): AmazonProductType = when (this) {
        ProductType.CONSUMABLE -> AmazonProductType.CONSUMABLE
        ProductType.ENTITLED -> AmazonProductType.ENTITLED
        ProductType.SUBSCRIPTION -> AmazonProductType.SUBSCRIPTION
    }

    private companion object {
        /** `PurchasingService.getProductData` tek istekte en çok 100 SKU kabul eder. */
        const val MAX_SKUS = 100
        const val QUERY_TIMEOUT_MILLIS = 30_000L
    }
}
