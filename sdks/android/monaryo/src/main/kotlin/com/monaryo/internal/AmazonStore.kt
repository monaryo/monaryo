@file:OptIn(InternalMonaryoApi::class)

package com.monaryo.internal

import com.monaryo.CustomerInfo
import com.monaryo.IntroductoryPrice
import com.monaryo.MonaryoException
import com.monaryo.Offering
import com.monaryo.Offerings
import com.monaryo.Package
import com.monaryo.PackageType
import com.monaryo.PurchaseFailureReason
import com.monaryo.PurchaseResult
import com.monaryo.Store
import com.monaryo.SubscriptionReplacementMode
import com.monaryo.amazon.AmazonBillingClient
import com.monaryo.amazon.AmazonBillingException
import com.monaryo.amazon.AmazonPrice
import com.monaryo.amazon.AmazonProduct
import com.monaryo.amazon.AmazonProductType
import com.monaryo.amazon.AmazonPurchaseFailure
import com.monaryo.amazon.AmazonPurchaseOutcome
import com.monaryo.amazon.AmazonPurchases
import com.monaryo.amazon.AmazonReceipt
import com.monaryo.amazon.AmazonUser
import com.monaryo.amazon.InternalMonaryoApi
import com.monaryo.withStoreFailure
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.sync.Mutex
import java.util.Collections

/** Amazon makbuzunu Monaryo'ya gönderip güncel durumu döndürür (sözleşme 3.12). */
internal fun interface AmazonReceiptSender {
    suspend fun send(
        receiptId: String,
        amazonUserId: String,
        presentedOfferingId: String?,
        priceMicros: Long?,
        currency: String?,
    ): CustomerInfo
}

/** [AmazonStore.syncUnfinished] sonucu: gönderimi denenen makbuz kimlikleri ve Monaryo'nun doğruladığı makbuzlar. */
internal data class AmazonSyncResult(
    val attempted: Set<String> = emptySet(),
    val delivered: List<AmazonReceipt> = emptyList(),
)

/**
 * Amazon Appstore akışı. Teslim bildirimi ([AmazonBillingClient.notifyFulfilled]) yalnız Monaryo makbuzu doğruladıktan sonra
 * yapılır; bildirilmeyen makbuz Amazon'un bekleyen listesinde kaldığından sonraki eşitlemede yeniden gönderilir.
 *
 * @param client Gözlemci kipinde `null`: Amazon tek dinleyici tuttuğundan SDK kendi dinleyicisini kaydederse uygulamanın
 * dinleyicisi devre dışı kalır.
 */
internal class AmazonStore(
    private val client: AmazonBillingClient?,
    private val sender: AmazonReceiptSender,
    private val logger: Logger,
) {
    private val syncMutex = Mutex()

    /** Bu oturumda sunucunun kalıcı olarak reddettiği makbuzlar; her öne gelişte yeniden gönderilmez. */
    private val rejected: MutableSet<String> = Collections.synchronizedSet(mutableSetOf())

    suspend fun offerings(raw: RawOfferings): Offerings {
        if (client == null) return build(raw) { offeringId, pkg, sku -> unpricedPackage(offeringId, pkg, sku) }
        val skus = raw.offerings.flatMap { o -> o.packages.mapNotNull { it.sku() } }.toSet()
        if (skus.isEmpty()) return build(raw) { _, _, _ -> null }
        val products = query { it.getProducts(skus) }.associateBy { it.sku }
        val user = query { it.getUser() }
        return build(raw) { offeringId, pkg, sku ->
            val product = products[sku]
            if (product == null) {
                logger.debug("Paket atlandı: $offeringId/${pkg.identifier} ($sku) Amazon Appstore'da bulunamadı.")
                null
            } else {
                storePackage(offeringId, pkg, product, user.marketplace)
            }
        }
    }

    suspend fun purchase(pkg: Package): PurchaseResult {
        val purchases = completed(query { it.purchase(pkg.productId) })
        val receipt = purchases.receipts.firstOrNull { !it.isCanceled } ?: throw missingReceipt()
        return deliver(purchases.user, receipt, pkg)
    }

    /**
     * Plan değişimi (Amazon `modifySubscription`). Amazon yalnız "hemen" ve "dönem sonunda" değişimi tanır ve bu özelliği
     * seçilmiş iş ortaklarına açar.
     */
    suspend fun changeSubscription(pkg: Package, mode: SubscriptionReplacementMode, oldProductId: String?): PurchaseResult {
        val immediate = when (mode) {
            SubscriptionReplacementMode.AUTOMATIC -> true
            SubscriptionReplacementMode.DEFERRED -> false
            else -> throw MonaryoException(
                MonaryoException.VALIDATION_FAILED,
                "Amazon Appstore '${mode.value}' değişim kipini desteklemez; automatic ya da deferred kullanın.",
                fields = mapOf("replacementMode" to "not_supported"),
            )
        }
        val active = query { it.getPurchases(all = true) }.receipts
            .filter { it.type == AmazonProductType.SUBSCRIPTION && !it.isCanceled }
            .filter { oldProductId == null || oldProductId == it.termSku || oldProductId == it.sku }
        if (active.isEmpty()) {
            throw MonaryoException(
                MonaryoException.NO_ACTIVE_SUBSCRIPTION,
                "Değiştirilecek etkin Amazon aboneliği yok${oldProductId?.let { " ($it)" }.orEmpty()}; purchase() kullanın.",
            )
        }
        val purchases = completed(query { it.modifySubscription(pkg.productId, immediate) })
        // Hemen yapılan değişimde eski aboneliğin kapanan makbuzu da döner; önce o bildirilir ki haklar çakışmasın.
        for (receipt in purchases.receipts.filter { it.isCanceled }) sendQuietly(purchases.user, receipt)
        val remaining = purchases.receipts.filter { !it.isCanceled }
        val receipt = remaining.firstOrNull { it.isFor(pkg) } ?: remaining.firstOrNull() ?: throw missingReceipt()
        return deliver(purchases.user, receipt, pkg)
    }

    /** Geçmişteki geçerli bütün makbuzları bildirir; makbuz yoksa `null`. */
    suspend fun restore(): CustomerInfo? {
        val purchases = query { it.getPurchases(all = true) }
        var latest: CustomerInfo? = null
        var firstError: MonaryoException? = null
        for (receipt in purchases.receipts.filter { !it.isCanceled }) {
            try {
                latest = deliver(purchases.user, receipt)
            } catch (e: MonaryoException) {
                logger.warn("Geri yüklenen makbuz doğrulanamadı: ${receipt.productId()} (${e.code})", e)
                if (firstError == null) firstError = e
            }
        }
        if (latest == null && firstError != null) throw firstError
        return latest
    }

    /**
     * Teslimi bildirilmemiş makbuzları eşitler. Amazon, onaylanan bekleyen satın almayı uygulamaya bildirmediğinden
     * açılışta ve uygulama her öne geldiğinde çağrılır.
     */
    suspend fun syncUnfinished(): AmazonSyncResult {
        if (client == null || !syncMutex.tryLock()) return AmazonSyncResult()
        try {
            val purchases = try {
                query { it.getPurchases(all = false) }
            } catch (e: MonaryoException) {
                logger.warn("Amazon'daki bekleyen makbuzlar sorgulanamadı (${e.code}).", e)
                return AmazonSyncResult()
            }
            val receipts = purchases.receipts.filter { !it.isCanceled && it.receiptId !in rejected }
            val delivered = receipts.filter { sendQuietly(purchases.user, it, fulfill = true) }
            return AmazonSyncResult(receipts.map { it.receiptId }.toSet(), delivered)
        } finally {
            syncMutex.unlock()
        }
    }

    private suspend fun deliver(user: AmazonUser, receipt: AmazonReceipt): CustomerInfo {
        val info = sender.send(receipt.receiptId, user.userId, null, null, null)
        requireClient().notifyFulfilled(receipt.receiptId)
        return info
    }

    private suspend fun deliver(user: AmazonUser, receipt: AmazonReceipt, pkg: Package): PurchaseResult {
        // Ertelenen değişimde makbuz yenilemeye dek eski plana aittir; yeni planın fiyatı onun adına bildirilmez.
        val hasPrice = receipt.isFor(pkg) && pkg.priceMicros > 0 && pkg.currencyCode.isNotEmpty()
        val info = sender.send(
            receipt.receiptId,
            user.userId,
            pkg.offeringIdentifier,
            pkg.priceMicros.takeIf { hasPrice },
            pkg.currencyCode.takeIf { hasPrice },
        )
        requireClient().notifyFulfilled(receipt.receiptId)
        return PurchaseResult(info, storePurchase = null, transactionId = receipt.receiptId, store = Store.AMAZON)
    }

    /** @return Makbuz Monaryo'da doğrulandıysa `true`. */
    private suspend fun sendQuietly(user: AmazonUser, receipt: AmazonReceipt, fulfill: Boolean = false): Boolean =
        try {
            if (fulfill) deliver(user, receipt) else sender.send(receipt.receiptId, user.userId, null, null, null)
            true
        } catch (e: CancellationException) {
            throw e
        } catch (e: MonaryoException) {
            if (e.status == HTTP_UNPROCESSABLE) rejected += receipt.receiptId
            logger.warn("Makbuz Monaryo'ya bildirilemedi: ${receipt.productId()} (${e.code}).", e)
            false
        }

    private fun completed(outcome: AmazonPurchaseOutcome): AmazonPurchases = when (outcome) {
        is AmazonPurchaseOutcome.Completed -> outcome.purchases
        is AmazonPurchaseOutcome.Failed -> throw failure(outcome.reason)
    }

    /**
     * Amazon'un durumunu Monaryo hatasına çevirir; [MonaryoException.code] geriye uyum için değişmez. Neden, sözleşme
     * 7.5'te Amazon için tanımlı olanlardan seçilir; karşılığı olmayan durumlar `store_problem` olur.
     */
    private fun failure(reason: AmazonPurchaseFailure): MonaryoException {
        val exception = when (reason) {
            AmazonPurchaseFailure.FAILED -> MonaryoException.PurchaseCancelled()
            AmazonPurchaseFailure.PENDING -> MonaryoException.PurchasePending()
            AmazonPurchaseFailure.INVALID_SKU ->
                MonaryoException(MonaryoException.PRODUCT_NOT_AVAILABLE, "Ürün Amazon Appstore'da satın alınamıyor.")
            AmazonPurchaseFailure.ALREADY_PURCHASED ->
                MonaryoException(MonaryoException.PRODUCT_ALREADY_OWNED, "Ürün zaten satın alınmış; restorePurchases() çağırın.")
            AmazonPurchaseFailure.NOT_SUPPORTED ->
                MonaryoException(MonaryoException.BILLING_UNAVAILABLE, "Amazon Appstore bu işlemi bu cihazda ya da uygulamada desteklemiyor.")
            AmazonPurchaseFailure.INACTIVE_BASE_SUBSCRIPTION ->
                MonaryoException(MonaryoException.NO_ACTIVE_SUBSCRIPTION, "Ek abonelik için etkin bir temel Amazon aboneliği gerekir.")
            AmazonPurchaseFailure.INVALID_REQUEST ->
                MonaryoException(MonaryoException.STORE_PROBLEM, "Amazon abonelik değişimini geçersiz buldu; ürünlerin aynı abonelikte olduğunu denetleyin.")
        }
        val failureReason = when (reason) {
            AmazonPurchaseFailure.FAILED -> PurchaseFailureReason.CANCELLED
            AmazonPurchaseFailure.PENDING -> PurchaseFailureReason.PENDING
            AmazonPurchaseFailure.INVALID_SKU -> PurchaseFailureReason.PRODUCT_NOT_AVAILABLE
            AmazonPurchaseFailure.ALREADY_PURCHASED -> PurchaseFailureReason.PRODUCT_ALREADY_OWNED
            AmazonPurchaseFailure.NOT_SUPPORTED,
            AmazonPurchaseFailure.INACTIVE_BASE_SUBSCRIPTION,
            AmazonPurchaseFailure.INVALID_REQUEST,
            -> PurchaseFailureReason.STORE_PROBLEM
        }
        // Değerlerin adları Amazon'un `RequestStatus` adlarıyla aynıdır.
        return exception.withStoreFailure(failureReason, reason.name)
    }

    private suspend fun <T> query(block: suspend (AmazonBillingClient) -> T): T = try {
        block(requireClient())
    } catch (e: AmazonBillingException) {
        val code = if (e.notSupported) MonaryoException.BILLING_UNAVAILABLE else MonaryoException.STORE_PROBLEM
        throw MonaryoException(code, e.message ?: "Amazon Appstore yanıt vermedi.", cause = e)
            .withStoreFailure(PurchaseFailureReason.STORE_PROBLEM, e.storeCode)
    }

    private fun requireClient(): AmazonBillingClient = client ?: throw MonaryoException(
        MonaryoException.OBSERVER_MODE_ENABLED,
        "Gözlemci kipinde SDK Amazon'u sorgulamaz; getPurchaseUpdates sonucundaki her makbuzu recordAmazonPurchase ile bildirin.",
    )

    private fun missingReceipt() = MonaryoException(MonaryoException.STORE_PROBLEM, "Amazon satın alma makbuzu döndürmedi.")
        .withStoreFailure(PurchaseFailureReason.STORE_PROBLEM)

    private fun build(raw: RawOfferings, create: (String, RawPackage, String) -> Package?): Offerings {
        val all = LinkedHashMap<String, Offering>()
        for (offering in raw.offerings) {
            all[offering.identifier] = Offering(
                identifier = offering.identifier,
                description = offering.description,
                metadata = offering.metadata,
                availablePackages = offering.packages.mapNotNull { p -> p.sku()?.let { create(offering.identifier, p, it) } },
                paywall = offering.paywall,
            )
        }
        return PaywallOfferingLinker.offerings(raw, all)
    }

    private fun storePackage(offeringId: String, raw: RawPackage, product: AmazonProduct, marketplace: String?): Package {
        val price = AmazonPrice.parse(product.formattedPrice, marketplace)
        return newPackage(
            offeringId, raw, product.sku,
            isSubscription = product.type == AmazonProductType.SUBSCRIPTION,
            billingPeriod = product.subscriptionPeriod,
            price = price,
            product = product,
            introductory = product.introductoryPrice?.let {
                val intro = AmazonPrice.parse(it.formattedPrice, marketplace)
                IntroductoryPrice(it.formattedPrice, intro?.micros ?: 0L, intro?.currency.orEmpty(), it.billingPeriod, it.billingCycleCount)
            },
        )
    }

    private fun unpricedPackage(offeringId: String, raw: RawPackage, sku: String): Package {
        val period = TestStore.periodFor(raw.identifier)
        return newPackage(offeringId, raw, sku, isSubscription = period != null, billingPeriod = period)
    }

    private fun newPackage(
        offeringId: String,
        raw: RawPackage,
        sku: String,
        isSubscription: Boolean,
        billingPeriod: String?,
        price: AmazonPrice? = null,
        product: AmazonProduct? = null,
        introductory: IntroductoryPrice? = null,
    ) = Package(
        identifier = raw.identifier,
        packageType = PackageType.fromIdentifier(raw.identifier),
        offeringIdentifier = offeringId,
        storeProductDetails = null,
        platformProductId = sku,
        productId = sku,
        basePlanId = null,
        offerToken = null,
        isSubscription = isSubscription,
        formattedPrice = product?.formattedPrice.orEmpty(),
        priceMicros = price?.micros ?: 0L,
        currencyCode = price?.currency.orEmpty(),
        billingPeriod = billingPeriod,
        freeTrialPeriod = product?.freeTrialPeriod,
        introductoryPrice = introductory,
        webProduct = raw.webProduct,
        amazonProduct = product,
    )

    private fun RawPackage.sku(): String? = amazonProductId?.trim()?.takeIf { it.isNotEmpty() }

    private fun AmazonReceipt.productId(): String = termSku ?: sku

    private fun AmazonReceipt.isFor(pkg: Package): Boolean = pkg.productId == termSku || pkg.productId == sku

    private companion object {
        const val HTTP_UNPROCESSABLE = 422
    }
}
