package com.monaryo.unity

import com.monaryo.CustomerCenterOptions
import com.monaryo.CustomerInfo
import com.monaryo.EntitlementInfo
import com.monaryo.FlowResult
import com.monaryo.LogInResult
import com.monaryo.MonaryoException
import com.monaryo.NonSubscriptionTransaction
import com.monaryo.OfferKind
import com.monaryo.Offering
import com.monaryo.Offerings
import com.monaryo.Package
import com.monaryo.PresentationResult
import com.monaryo.PurchaseResult
import com.monaryo.SetAttributesResult
import com.monaryo.Store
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

/** com.monaryo modellerini Unity C# katmanının (`Runtime/Core/ModelParser.cs`) beklediği JSON biçimine çevirir; biçim React Native ve Capacitor köprüleriyle aynıdır. */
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

    private fun packageJson(pkg: Package): JSONObject = JSONObject().apply {
        put("identifier", pkg.identifier)
        put(
            "product",
            JSONObject().apply {
                put("identifier", pkg.productId)
                // Test Store ürününde mağaza ürünü yoktur; ürün kimliği gösterilir.
                put("title", pkg.storeProductDetails?.title ?: pkg.amazonProduct?.title ?: pkg.productId)
                put("description", pkg.storeProductDetails?.description ?: pkg.amazonProduct?.description ?: "")
                put("price", pkg.priceMicros / 1_000_000.0)
                put("priceString", pkg.formattedPrice)
                put("priceMicros", pkg.priceMicros)
                put("currencyCode", pkg.currencyCode)
                putOpt("subscriptionPeriod", pkg.billingPeriod)
                putOpt("basePlanId", pkg.basePlanId)
                if (pkg.isTestStoreProduct) put("isTestStoreProduct", true)
            },
        )
    }

    fun purchaseResult(result: PurchaseResult, pkg: Package): JSONObject = JSONObject().apply {
        put("customerInfo", customerInfo(result.customerInfo))
        val purchase = result.storePurchase
        put("productIdentifier", purchase?.products?.firstOrNull() ?: pkg.productId)
        // Test ve bekleyen Play satın almalarında orderId boş olabilir; o durumda satın alma jetonu kullanılır.
        // Test Store satın almasında Play nesnesi yoktur; işlem kimliği `test_…` biçimindedir; Amazon'da makbuz kimliğidir.
        val transactionId = result.transactionId?.takeIf { it.isNotBlank() } ?: purchase?.purchaseToken
        put("transactionIdentifier", transactionId ?: JSONObject.NULL)
    }

    /** Teklifler sözleşme 3.8.1 biçiminde `{"offers": [...]}` olarak döner. */
    fun offers(offers: List<StoreOffer>): JSONObject = JSONObject().put("offers", JSONArray(offers.map(::offer)))

    fun offer(offer: StoreOffer): JSONObject = JSONObject().apply {
        put("store", offer.store.value)
        put("kind", offer.kind.value)
        put("productId", offer.productId)
        put("offerIdentifier", offer.offerIdentifier)
        put("displayName", offer.displayName)
        put("eligible", offer.isEligible)
        put("requiresSignature", offer.requiresSignature)
        put("code", offer.code ?: JSONObject.NULL)
        put("redemptionUrl", offer.redemptionUrl ?: JSONObject.NULL)
    }

    /** C#'tan gelen sözleşme biçimindeki teklif nesnesini çözer. */
    fun offer(obj: JSONObject): StoreOffer {
        val productId = obj.optStringOrNull("productId")
        val offerIdentifier = obj.optStringOrNull("offerIdentifier")
        if (productId == null || offerIdentifier == null) {
            throw MonaryoException(MonaryoException.VALIDATION_FAILED, "Teklif nesnesinde productId ve offerIdentifier zorunludur.")
        }
        return StoreOffer(
            store = Store.fromValue(obj.optStringOrNull("store")),
            kind = OfferKind.fromValue(obj.optStringOrNull("kind")),
            productId = productId,
            offerIdentifier = offerIdentifier,
            displayName = obj.optStringOrNull("displayName") ?: "",
            isEligible = obj.optBoolean("eligible", false),
            requiresSignature = obj.optBoolean("requiresSignature", false),
            code = obj.optStringOrNull("code"),
            redemptionUrl = obj.optStringOrNull("redemptionUrl"),
        )
    }

    /** C#'taki `CustomerCenterOptions` köprü nesnesini çözer; boş değerler yok sayılır. */
    fun customerCenterOptions(obj: JSONObject?): CustomerCenterOptions {
        if (obj == null) return CustomerCenterOptions()
        val strings = LinkedHashMap<String, String>()
        obj.optJSONObject("strings")?.let { map ->
            for (key in map.keys()) map.optStringOrNull(key)?.let { strings[key] = it }
        }
        return CustomerCenterOptions(
            supportEmail = obj.optStringOrNull("supportEmail"),
            supportUrl = obj.optStringOrNull("supportUrl"),
            localeOverride = obj.optStringOrNull("localeOverride")?.let(Locale::forLanguageTag),
            strings = strings,
        )
    }

    /**
     * Paywall sonucunu `{type: purchased|restored|cancelled|error, customerInfo?, error?}` biçimine çevirir.
     * Customer Center'da [PresentationResult.Cancelled] `dismissed` olarak bildirilir.
     */
    fun presentationResult(result: PresentationResult, customerCenter: Boolean = false): JSONObject = JSONObject().apply {
        when (result) {
            is PresentationResult.Purchased -> {
                put("type", "purchased")
                put("customerInfo", customerInfo(result.customerInfo))
            }
            is PresentationResult.Restored -> {
                put("type", "restored")
                put("customerInfo", customerInfo(result.customerInfo))
            }
            PresentationResult.Cancelled -> put("type", if (customerCenter) "dismissed" else "cancelled")
            is PresentationResult.Error -> {
                put("type", "error")
                put("error", BridgeErrors.describe(result.error).toJson())
            }
        }
    }

    /** Kapanan akışın sonucu: `{type: completed|dismissed, answers, lastScreenId?}`. */
    fun flowResult(result: FlowResult): JSONObject = JSONObject().apply {
        put("type", result.status.value)
        put(
            "answers",
            JSONObject().apply { result.answers.forEach { (questionId, optionIds) -> put(questionId, JSONArray(optionIds)) } },
        )
        result.lastScreenId?.let { put("lastScreenId", it) }
    }

    private fun JSONObject.optStringOrNull(key: String): String? =
        if (!has(key) || isNull(key)) null else optString(key).takeIf { it.isNotEmpty() }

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

    fun setAttributesResult(result: SetAttributesResult): JSONObject = JSONObject().apply {
        put("updated", result.updated)
        put("deleted", result.deleted)
        put("ignored", JSONArray(result.ignored))
    }

    /** C# katmanından gelen `{ anahtar: metin | null }` JSON'unu çözer. */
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
