package com.monaryo.internal

import android.app.Activity
import android.content.Context
import com.android.billingclient.api.BillingClient
import com.android.billingclient.api.BillingClient.BillingResponseCode
import com.android.billingclient.api.BillingClientStateListener
import com.android.billingclient.api.BillingFlowParams
import com.android.billingclient.api.BillingFlowParams.ProductDetailsParams.SubscriptionProductReplacementParams.ReplacementMode
import com.android.billingclient.api.BillingResult
import com.android.billingclient.api.ConsumeParams
import com.android.billingclient.api.GetBillingConfigParams
import com.android.billingclient.api.InAppMessageParams
import com.android.billingclient.api.InAppMessageParams.InAppMessageCategoryId
import com.android.billingclient.api.InAppMessageResult.InAppMessageResponseCode
import com.android.billingclient.api.PendingPurchasesParams
import com.android.billingclient.api.ProductDetails
import com.android.billingclient.api.Purchase
import com.android.billingclient.api.PurchasesUpdatedListener
import com.android.billingclient.api.QueryProductDetailsParams
import com.android.billingclient.api.QueryPurchasesParams
import com.monaryo.MonaryoException
import com.monaryo.SubscriptionReplacementMode
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/**
 * Play Billing Library üzerinde [BillingGateway] uygulaması.
 *
 * Bağlantı ilk kullanımda kurulur; kopmalarda (`SERVICE_DISCONNECTED`) bir sonraki işlemde
 * üstel geri çekilmeyle yeniden bağlanılır ve işlem tekrarlanır. Ayrıca kütüphanenin
 * `enableAutoServiceReconnection` özelliği açıktır.
 */
internal class PlayBillingGateway(
    context: Context,
    private val logger: Logger,
) : BillingGateway, PurchasesUpdatedListener {

    private val updates = MutableSharedFlow<List<Purchase>>(
        extraBufferCapacity = 16,
        onBufferOverflow = BufferOverflow.DROP_OLDEST,
    )
    override val purchaseUpdates: Flow<List<Purchase>> = updates.asSharedFlow()

    private val client: BillingClient = BillingClient.newBuilder(context.applicationContext)
        .setListener(this)
        .enablePendingPurchases(pendingPurchasesParams())
        .enableAutoServiceReconnection()
        .build()

    private val connectionMutex = Mutex()
    private val pendingFlow = AtomicReference<CompletableDeferred<PurchaseFlowResult>?>(null)

    override fun onPurchasesUpdated(result: BillingResult, purchases: MutableList<Purchase>?) {
        val flowResult = when (result.responseCode) {
            BillingResponseCode.OK -> PurchaseFlowResult.Success(purchases.orEmpty().toList())
            BillingResponseCode.USER_CANCELED -> PurchaseFlowResult.Cancelled
            else -> PurchaseFlowResult.Failed(
                result.responseCode,
                result.debugMessage,
                result.onPurchasesUpdatedSubResponseCode,
            )
        }
        val waiting = pendingFlow.getAndSet(null)
        if (waiting != null) {
            waiting.complete(flowResult)
        } else if (flowResult is PurchaseFlowResult.Success && flowResult.purchases.isNotEmpty()) {
            updates.tryEmit(flowResult.purchases)
        }
    }

    override suspend fun queryProductDetails(productIds: List<String>, type: ProductType): List<ProductDetails> {
        if (productIds.isEmpty()) return emptyList()
        val params = QueryProductDetailsParams.newBuilder()
            .setProductList(
                productIds.distinct().map {
                    QueryProductDetailsParams.Product.newBuilder().setProductId(it).setProductType(type.value).build()
                },
            )
            .build()
        return withConnection {
            suspendCancellableCoroutine { cont ->
                client.queryProductDetailsAsync(params) { result, details ->
                    cont.resume(result to details.productDetailsList.toList())
                }
            }
        }
    }

    override suspend fun launchPurchaseFlow(
        activity: Activity,
        productDetails: ProductDetails,
        offerToken: String?,
        obfuscatedAccountId: String?,
        replacement: SubscriptionReplacement?,
    ): PurchaseFlowResult {
        ensureConnected()
        val productParams = BillingFlowParams.ProductDetailsParams.newBuilder()
            .setProductDetails(productDetails)
            .apply { if (offerToken != null) setOfferToken(offerToken) }
            .apply { if (replacement != null) setSubscriptionProductReplacementParams(replacementParams(replacement)) }
            .build()
        val flowParams = BillingFlowParams.newBuilder()
            .setProductDetailsParamsList(listOf(productParams))
            .apply { if (obfuscatedAccountId != null) setObfuscatedAccountId(obfuscatedAccountId) }
            .apply {
                if (replacement != null) {
                    setSubscriptionUpdateParams(
                        BillingFlowParams.SubscriptionUpdateParams.newBuilder()
                            .setOldPurchaseToken(replacement.oldPurchaseToken)
                            .build(),
                    )
                }
            }
            .build()

        val deferred = CompletableDeferred<PurchaseFlowResult>()
        if (!pendingFlow.compareAndSet(null, deferred)) {
            throw MonaryoException(
                MonaryoException.STORE_PROBLEM,
                "Başka bir satın alma akışı sürüyor.",
            )
        }
        val launchResult = try {
            withContext(Dispatchers.Main) { client.launchBillingFlow(activity, flowParams) }
        } catch (e: Throwable) {
            pendingFlow.compareAndSet(deferred, null)
            throw e
        }
        if (launchResult.responseCode != BillingResponseCode.OK) {
            pendingFlow.compareAndSet(deferred, null)
            return if (launchResult.responseCode == BillingResponseCode.USER_CANCELED) {
                PurchaseFlowResult.Cancelled
            } else {
                PurchaseFlowResult.Failed(launchResult.responseCode, launchResult.debugMessage)
            }
        }
        return try {
            deferred.await()
        } finally {
            pendingFlow.compareAndSet(deferred, null)
        }
    }

    private fun replacementParams(
        replacement: SubscriptionReplacement,
    ): BillingFlowParams.ProductDetailsParams.SubscriptionProductReplacementParams =
        BillingFlowParams.ProductDetailsParams.SubscriptionProductReplacementParams.newBuilder()
            .setOldProductId(replacement.oldProductId)
            .setReplacementMode(playReplacementMode(replacement.mode))
            .build()

    override suspend fun queryPurchases(type: ProductType): List<Purchase> {
        val params = QueryPurchasesParams.newBuilder().setProductType(type.value).build()
        return withConnection {
            suspendCancellableCoroutine { cont ->
                client.queryPurchasesAsync(params) { result, purchases -> cont.resume(result to purchases.toList()) }
            }
        }
    }

    override suspend fun consume(purchaseToken: String) {
        val params = ConsumeParams.newBuilder().setPurchaseToken(purchaseToken).build()
        withConnection {
            suspendCancellableCoroutine { cont ->
                client.consumeAsync(params) { result, _ -> cont.resume(result to Unit) }
            }
        }
    }

    override suspend fun storeCountry(): String? = try {
        ensureConnected()
        suspendCancellableCoroutine { cont ->
            client.getBillingConfigAsync(GetBillingConfigParams.newBuilder().build()) { result, config ->
                cont.resume(if (result.responseCode == BillingResponseCode.OK) config?.countryCode?.takeIf { it.isNotBlank() } else null)
            }
        }
    } catch (e: MonaryoException) {
        logger.debug("Mağaza ülkesi okunamadı (${e.code}).")
        null
    }

    override suspend fun showInAppMessages(activity: Activity): InAppMessageResponse {
        ensureConnected()
        val params = InAppMessageParams.newBuilder()
            .addInAppMessageCategoryToShow(InAppMessageCategoryId.TRANSACTIONAL)
            .build()
        return withContext(Dispatchers.Main) {
            suspendCancellableCoroutine { cont ->
                val resumed = AtomicBoolean(false)
                val result = client.showInAppMessages(activity, params) { message ->
                    if (resumed.compareAndSet(false, true)) {
                        cont.resume(
                            InAppMessageResponse(
                                subscriptionStatusUpdated =
                                    message.responseCode == InAppMessageResponseCode.SUBSCRIPTION_STATUS_UPDATED,
                                purchaseToken = message.purchaseToken?.takeIf { it.isNotBlank() },
                            ),
                        )
                    }
                }
                // Play isteği kabul etmediyse dinleyici çağrılmayabilir; çağrı askıda kalmamalı.
                if (result.responseCode != BillingResponseCode.OK && resumed.compareAndSet(false, true)) {
                    cont.resumeWithException(BillingErrors.toException(result.responseCode, result.debugMessage))
                }
            }
        }
    }

    override fun endConnection() {
        client.endConnection()
    }

    /** İşlemi bağlantı hazırken çalıştırır; bağlantı koptuysa yeniden bağlanıp en çok [MAX_ATTEMPTS] kez dener. */
    private suspend fun <T> withConnection(block: suspend () -> Pair<BillingResult, T>): T {
        var attempt = 1
        while (true) {
            ensureConnected()
            val (result, value) = block()
            if (result.responseCode == BillingResponseCode.OK) return value
            if (result.responseCode in RETRYABLE_CODES && attempt < MAX_ATTEMPTS) {
                logger.debug("Play Billing kodu ${result.responseCode}; yeniden deneniyor ($attempt/$MAX_ATTEMPTS)")
                delay(backoff(attempt))
                attempt++
                continue
            }
            throw BillingErrors.toException(result.responseCode, result.debugMessage)
        }
    }

    private suspend fun ensureConnected() {
        connectionMutex.withLock {
            if (client.isReady) return
            var attempt = 1
            while (true) {
                val result = startConnection()
                if (result.responseCode == BillingResponseCode.OK) return
                if (result.responseCode in RETRYABLE_CODES && attempt < MAX_ATTEMPTS) {
                    logger.debug("Play Billing bağlantısı kurulamadı (${result.responseCode}); deneme $attempt")
                    delay(backoff(attempt))
                    attempt++
                    continue
                }
                throw BillingErrors.toException(result.responseCode, result.debugMessage)
            }
        }
    }

    private suspend fun startConnection(): BillingResult = suspendCancellableCoroutine { cont ->
        val resumed = AtomicBoolean(false)
        client.startConnection(object : BillingClientStateListener {
            override fun onBillingSetupFinished(result: BillingResult) {
                if (resumed.compareAndSet(false, true)) cont.resume(result)
            }

            override fun onBillingServiceDisconnected() {
                logger.debug("Play Billing bağlantısı koptu; bir sonraki işlemde yeniden bağlanılacak.")
                if (resumed.compareAndSet(false, true)) {
                    cont.resume(
                        BillingResult.newBuilder()
                            .setResponseCode(BillingResponseCode.SERVICE_DISCONNECTED)
                            .setDebugMessage("Bağlantı kurulurken koptu.")
                            .build(),
                    )
                }
            }
        })
    }

    private fun backoff(attempt: Int): Long = BASE_BACKOFF_MILLIS shl (attempt - 1)

    internal companion object {
        private const val MAX_ATTEMPTS = 3
        private const val BASE_BACKOFF_MILLIS = 500L

        /**
         * Bekleyen (nakit, banka onayı vb.) ödemeler: tek seferlik ürünler ve ön ödemeli abonelik planları. Ön ödemeli
         * plan etkinleştirilmezse Play bu planlarda bekleyen ödeme yöntemlerini sunmaz.
         */
        fun pendingPurchasesParams(): PendingPurchasesParams =
            PendingPurchasesParams.newBuilder().enableOneTimeProducts().enablePrepaidPlans().build()

        /** Ürün düzeyindeki değerler, eski `SubscriptionUpdateParams` değerlerinden farklıdır; sabitler kullanılmalıdır. */
        fun playReplacementMode(mode: SubscriptionReplacementMode): Int = when (mode) {
            SubscriptionReplacementMode.AUTOMATIC,
            SubscriptionReplacementMode.WITH_TIME_PRORATION,
            -> ReplacementMode.WITH_TIME_PRORATION
            SubscriptionReplacementMode.CHARGE_PRORATED_PRICE -> ReplacementMode.CHARGE_PRORATED_PRICE
            SubscriptionReplacementMode.WITHOUT_PRORATION -> ReplacementMode.WITHOUT_PRORATION
            SubscriptionReplacementMode.CHARGE_FULL_PRICE -> ReplacementMode.CHARGE_FULL_PRICE
            SubscriptionReplacementMode.DEFERRED -> ReplacementMode.DEFERRED
        }

        private val RETRYABLE_CODES = setOf(
            BillingResponseCode.SERVICE_DISCONNECTED,
            BillingResponseCode.SERVICE_UNAVAILABLE,
            BillingResponseCode.NETWORK_ERROR,
            BillingResponseCode.ERROR,
        )
    }
}
