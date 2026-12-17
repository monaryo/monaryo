package com.monaryo.capacitor

import com.monaryo.CustomerInfo
import com.monaryo.EntitlementInfo
import com.monaryo.FlowPresentationResult
import com.monaryo.LogInResult
import com.monaryo.MonaryoException
import com.monaryo.NonSubscriptionTransaction
import com.monaryo.Offering
import com.monaryo.Offerings
import com.monaryo.Package
import com.monaryo.PurchaseResult
import com.monaryo.PresentationResult
import com.monaryo.SetAttributesResult
import com.monaryo.StoreOffer
import com.monaryo.SubscriptionInfo
import com.monaryo.Wallet
import com.monaryo.WalletOperation
import com.monaryo.WalletTransaction
import com.monaryo.WalletTransactionPage
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

/** com.monaryo modellerini JS katmanının (`src/parse.ts`) beklediği JSON biçimine çevirir; biçim React Native ve Unity köprüleriyle aynıdır. */
internal object BridgeJson {
    fun customerInfo(info: CustomerInfo): JSONObject = JSONObject().apply {
        put("appUserId", info.appUserId)
        putOpt("originalAppUserId", info.originalAppUserId)
        putOpt("firstSeenAt", iso(info.firstSeenAt))
        putOpt("requestedAt", iso(info.requestedAt))
        putOpt("managementUrl", info.managementUrl)
        put("entitlements", JSONObject().apply { info.entitlements.forEach { (key, value) -> put(key, entitlement(value)) } })
        put("subscriptions", JSONArray(info.subscriptions.map(::subscription)))
        put("nonSubscriptions", JSONArray(info.nonSubscriptions.map(::nonSubscription)))
        put("verification", info.verification.value)
    }

    private fun entitlement(value: EntitlementInfo): JSONObject = JSONObject().apply {
        put("identifier", value.identifier)
        put("isActive", value.isActive)
        put("productId", value.productId)
        put("store", value.store.value)
        put("periodType", value.periodType.value)
        putOpt("purchasedAt", iso(value.purchasedAt))
        putOpt("expiresAt", iso(value.expiresAt))
        put("willRenew", value.willRenew)
        put("isSandbox", value.isSandbox)
        putOpt("billingIssueDetectedAt", iso(value.billingIssueDetectedAt))
        putOpt("unsubscribeDetectedAt", iso(value.unsubscribeDetectedAt))
        put("isProvisional", value.isProvisional)
    }

    private fun subscription(value: SubscriptionInfo): JSONObject = JSONObject().apply {
        put("productId", value.productId)
        put("store", value.store.value)
        put("status", value.status.value)
        put("periodType", value.periodType.value)
        putOpt("purchasedAt", iso(value.purchasedAt))
        putOpt("originalPurchasedAt", iso(value.originalPurchasedAt))
        putOpt("expiresAt", iso(value.expiresAt))
        put("willRenew", value.willRenew)
        put("isSandbox", value.isSandbox)
        putOpt("priceMicros", value.priceMicros)
        putOpt("currency", value.currency)
    }

    private fun nonSubscription(value: NonSubscriptionTransaction): JSONObject = JSONObject().apply {
        put("productId", value.productId)
        put("store", value.store.value)
        putOpt("purchasedAt", iso(value.purchasedAt))
        putOpt("transactionId", value.transactionId)
        put("isSandbox", value.isSandbox)
    }

    fun offerings(offerings: Offerings): JSONObject = JSONObject().apply {
        putOpt("currentOfferingId", offerings.current?.identifier)
        put("offerings", JSONArray(offerings.all.values.map(::offering)))
    }

    private fun offering(offering: Offering): JSONObject = JSONObject().apply {
        put("identifier", offering.identifier)
        putOpt("description", offering.description)
        put("metadata", toJson(offering.metadata))
        put("availablePackages", JSONArray(offering.availablePackages.map(::packageJson)))
    }

    /**
     * Test Store paketinde (sözleşme 3.9) Play ürünü yoktur: başlık ürün kimliğidir, fiyat alanları `0`/boş yazılır ve
     * `isTestStoreProduct` `true` olur. `Package.productDetails` Test Store'da hata fırlattığı için okunmaz.
     */
    internal fun packageJson(
        identifier: String,
        productId: String,
        details: Pair<String, String>?,
        priceMicros: Long,
        formattedPrice: String,
        currencyCode: String,
        billingPeriod: String?,
        basePlanId: String?,
        isTestStoreProduct: Boolean,
    ): JSONObject = JSONObject().apply {
        put("identifier", identifier)
        put(
            "product",
            JSONObject().apply {
                put("identifier", productId)
                put("title", details?.first?.takeIf { it.isNotBlank() } ?: productId)
                put("description", details?.second ?: "")
                put("price", if (isTestStoreProduct) 0.0 else priceMicros / 1_000_000.0)
                put("priceString", if (isTestStoreProduct) "" else formattedPrice)
                put("priceMicros", if (isTestStoreProduct) 0L else priceMicros)
                putOpt("currencyCode", currencyCode.takeUnless { isTestStoreProduct || it.isBlank() })
                putOpt("subscriptionPeriod", billingPeriod)
                putOpt("basePlanId", basePlanId)
                put("isTestStoreProduct", isTestStoreProduct)
            },
        )
    }

    private fun packageJson(pkg: Package): JSONObject = packageJson(
        identifier = pkg.identifier,
        productId = pkg.productId,
        details = pkg.storeProductDetails?.let { it.title to it.description } ?: pkg.amazonProduct?.let { it.title to it.description },
        priceMicros = pkg.priceMicros,
        formattedPrice = pkg.formattedPrice,
        currencyCode = pkg.currencyCode,
        billingPeriod = pkg.billingPeriod,
        basePlanId = pkg.basePlanId,
        isTestStoreProduct = pkg.isTestStoreProduct,
    )

    fun purchaseResult(result: PurchaseResult, pkg: Package): JSONObject = JSONObject().apply {
        put("customerInfo", customerInfo(result.customerInfo))
        // Test Store satın almasında Play satın alma nesnesi yoktur; işlem kimliği sunucunun Test Store işlemidir.
        val purchase = result.storePurchase
        put("productIdentifier", purchase?.products?.firstOrNull() ?: pkg.productId)
        put("transactionIdentifier", transactionIdentifier(purchase?.orderId, purchase?.purchaseToken, result.transactionId))
    }

    /** Test ve bekleyen satın almalarda orderId boş olabilir; o durumda satın alma jetonu, Test Store'da işlem kimliği kullanılır. */
    internal fun transactionIdentifier(orderId: String?, purchaseToken: String?, transactionId: String?): String =
        orderId?.takeIf { it.isNotBlank() }
            ?: purchaseToken?.takeIf { it.isNotBlank() }
            ?: transactionId.orEmpty()

    /** Teklifler sözleşme 3.8.1 biçiminde (`eligible`, `productId`, `redemptionUrl`) yazılır. */
    fun offers(offers: List<StoreOffer>): JSONArray = JSONArray(offers.map(::offer))

    internal fun offer(offer: StoreOffer): JSONObject = JSONObject().apply {
        put("store", offer.store.value)
        put("kind", offer.kind.value)
        put("productId", offer.productId)
        put("offerIdentifier", offer.offerIdentifier)
        put("displayName", offer.displayName)
        put("eligible", offer.isEligible)
        put("requiresSignature", offer.requiresSignature)
        putOpt("code", offer.code)
        putOpt("redemptionUrl", offer.redemptionUrl)
    }

    /** Modal sunum sonucu: `{ result, customerInfo?, error? }`. */
    fun presentation(result: PresentationResult): JSONObject = when (result) {
        is PresentationResult.Purchased -> JSONObject().put("result", "purchased").put("customerInfo", customerInfo(result.customerInfo))
        is PresentationResult.Restored -> JSONObject().put("result", "restored").put("customerInfo", customerInfo(result.customerInfo))
        is PresentationResult.Cancelled -> JSONObject().put("result", "cancelled")
        is PresentationResult.Error -> presentationError(BridgeErrors.describe(result.error))
    }

    fun presentationError(failure: BridgeFailure): JSONObject = JSONObject().apply {
        put("result", "error")
        put(
            "error",
            JSONObject().apply {
                put("code", failure.code)
                put("message", failure.message)
                failure.status?.let { put("status", it) }
                failure.traceId?.let { put("traceId", it) }
                if (failure.fields.isNotEmpty()) put("fields", JSONObject(failure.fields))
            },
        )
    }

    /** `presentFlow` sonucu: `{ status, answers, lastScreenId? }` ya da [flowError]. */
    fun flow(result: FlowPresentationResult): JSONObject = when (result) {
        is FlowPresentationResult.Finished -> JSONObject().apply {
            put("status", result.result.status.value)
            put(
                "answers",
                JSONObject().apply { result.result.answers.forEach { (questionId, optionIds) -> put(questionId, JSONArray(optionIds)) } },
            )
            result.result.lastScreenId?.let { put("lastScreenId", it) }
        }
        is FlowPresentationResult.Error -> flowError(BridgeErrors.describe(result.error))
    }

    /** Akış indirilemediğinde ya da açılamadığında dönen `{ status: "error", answers: {}, error }`. */
    fun flowError(failure: BridgeFailure): JSONObject = JSONObject().apply {
        put("status", "error")
        put("answers", JSONObject())
        put(
            "error",
            JSONObject().apply {
                put("code", failure.code)
                put("message", failure.message)
                failure.status?.let { put("status", it) }
                failure.traceId?.let { put("traceId", it) }
                if (failure.fields.isNotEmpty()) put("fields", JSONObject(failure.fields))
            },
        )
    }

    fun logInResult(result: LogInResult): JSONObject = JSONObject().apply {
        put("customerInfo", customerInfo(result.customerInfo))
        put("created", result.created)
    }

    /** Cüzdan yanıtları sözleşme 3.10 biçimindedir; `verification` alanı eklenir. */
    fun wallet(wallet: Wallet): JSONObject = JSONObject().apply {
        put("appUserId", wallet.appUserId)
        put(
            "balances",
            JSONArray(
                wallet.balances.map { balance ->
                    JSONObject().apply {
                        put("currency", balance.currency)
                        put("name", balance.name)
                        put("balance", balance.balance)
                        putOpt("updatedAt", iso(balance.updatedAt))
                    }
                },
            ),
        )
        put("verification", wallet.verification.value)
    }

    fun walletTransactionPage(page: WalletTransactionPage): JSONObject = JSONObject().apply {
        put("transactions", JSONArray(page.transactions.map(::walletTransaction)))
        putOpt("nextCursor", page.nextCursor)
        put("verification", page.verification.value)
    }

    fun walletOperation(operation: WalletOperation): JSONObject = JSONObject().apply {
        put("appUserId", operation.appUserId)
        put("transaction", walletTransaction(operation.transaction))
        put("balance", JSONObject().put("currency", operation.transaction.currency).put("balance", operation.balance))
        put("verification", operation.verification.value)
    }

    private fun walletTransaction(value: WalletTransaction): JSONObject = JSONObject().apply {
        put("id", value.id)
        put("currency", value.currency)
        put("amount", value.amount)
        put("reason", value.reason)
        put("balanceAfter", value.balanceAfter)
        putOpt("reference", value.reference)
        putOpt("store", value.store?.value)
        putOpt("storeTransactionId", value.storeTransactionId)
        putOpt("createdAt", iso(value.createdAt))
    }

    /** Verilmeyen ve `null` alanları `null` okur (`optString` "null" metni üretirdi). */
    fun optionalString(json: JSONObject, key: String): String? = if (json.isNull(key)) null else json.getString(key)

    fun setAttributesResult(result: SetAttributesResult): JSONObject = JSONObject().apply {
        put("updated", result.updated)
        put("deleted", result.deleted)
        put("ignored", JSONArray(result.ignored))
    }

    /** JS'ten gelen `{ anahtar: metin | null }` JSON'unu çözer. */
    fun attributes(json: String): Map<String, String?> {
        val obj = try {
            JSONObject(json)
        } catch (e: JSONException) {
            throw MonaryoException(MonaryoException.VALIDATION_FAILED, "Öznitelikler JSON nesnesi olmalıdır.", cause = e)
        }
        val result = LinkedHashMap<String, String?>()
        for (key in obj.keys()) {
            result[key] = when (val value = obj.get(key)) {
                JSONObject.NULL -> null
                is String -> value
                else -> throw MonaryoException(
                    MonaryoException.VALIDATION_FAILED,
                    "Öznitelik değeri metin ya da null olmalıdır: $key",
                    fields = mapOf(key to "invalid_value"),
                )
            }
        }
        return result
    }

    /** Paywall değişkenlerinin `{ ad: metin }` JSON'unu çözer. */
    fun paywallVariables(json: String): Map<String, String> = buildMap {
        for ((name, value) in attributes(json)) if (value != null) put(name, value)
    }

    private fun toJson(value: Any?): Any = when (value) {
        null -> JSONObject.NULL
        is Map<*, *> -> JSONObject().apply { value.forEach { (k, v) -> put(k.toString(), toJson(v)) } }
        is Iterable<*> -> JSONArray(value.map(::toJson))
        is JSONObject, is JSONArray, is String, is Number, is Boolean -> value
        else -> value.toString()
    }

    /** ISO 8601 UTC (`2026-12-12T09:30:00Z`); minSdk 24 için java.time yerine SimpleDateFormat. */
    private fun iso(date: Date?): String? {
        if (date == null) return null
        val format = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US)
        format.timeZone = TimeZone.getTimeZone("UTC")
        return format.format(date)
    }
}
