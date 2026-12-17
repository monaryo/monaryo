package com.monaryo.reactnative

import com.monaryo.CustomerCenterOptions
import com.monaryo.CustomerInfo
import com.monaryo.EntitlementInfo
import com.monaryo.FlowPresentationResult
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

/** com.monaryo modellerini JS katmanının (`src/parse.ts`) beklediği JSON biçimine çevirir. */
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
                // Test Store ürünlerinde mağaza ürünü yoktur: başlık ürün kimliği, fiyat yoktur.
                val details = pkg.storeProductDetails
                val amazon = pkg.amazonProduct
                put("identifier", pkg.productId)
                put("title", details?.title ?: amazon?.title ?: pkg.productId)
                put("description", details?.description ?: amazon?.description ?: "")
                put("price", pkg.priceMicros / 1_000_000.0)
                put("priceString", pkg.formattedPrice)
                put("priceMicros", pkg.priceMicros)
                putOpt("currencyCode", pkg.currencyCode.takeIf { it.isNotEmpty() })
                putOpt("subscriptionPeriod", pkg.billingPeriod)
                putOpt("basePlanId", pkg.basePlanId)
                put("isTestStoreProduct", pkg.isTestStoreProduct)
            },
        )
    }

    fun purchaseResult(result: PurchaseResult, pkg: Package): JSONObject = JSONObject().apply {
        val storePurchase = result.storePurchase
        put("customerInfo", customerInfo(result.customerInfo))
        put("productIdentifier", storePurchase?.products?.firstOrNull() ?: pkg.productId)
        // Test ve bekleyen satın almalarda orderId boş olabilir; o durumda satın alma jetonu kullanılır.
        // Test Store'da işlem kimliği sunucunun `test_…` kimliği, Amazon'da makbuz kimliğidir.
        put(
            "transactionIdentifier",
            result.transactionId?.takeIf { it.isNotBlank() } ?: storePurchase?.purchaseToken ?: "",
        )
    }

    fun offers(offers: List<StoreOffer>): JSONObject = JSONObject().apply {
        put("offers", JSONArray(offers.map(::offer)))
    }

    private fun offer(offer: StoreOffer): JSONObject = JSONObject().apply {
        put("store", offer.store.value)
        put("kind", offer.kind.value)
        put("productId", offer.productId)
        put("offerIdentifier", offer.offerIdentifier)
        put("displayName", offer.displayName)
        put("isEligible", offer.isEligible)
        put("requiresSignature", offer.requiresSignature)
        put("code", offer.code ?: JSONObject.NULL)
        put("redemptionUrl", offer.redemptionUrl ?: JSONObject.NULL)
    }

    /** JS'ten gelen teklif JSON'unu çözer. Uygunluk ve teklif jetonu yerel tarafta yeniden denetlenir. */
    fun offer(json: String): StoreOffer {
        val obj = parseObject(json, "Teklif")
        val kind = obj.optString("kind")
        val productId = obj.optString("productId")
        val offerIdentifier = obj.optString("offerIdentifier")
        if (kind.isEmpty() || productId.isEmpty() || offerIdentifier.isEmpty()) {
            throw MonaryoException(
                MonaryoException.VALIDATION_FAILED,
                "Teklif kind, productId ve offerIdentifier alanlarını içermelidir.",
            )
        }
        return StoreOffer(
            store = Store.fromValue(obj.optString("store")),
            kind = OfferKind.fromValue(kind),
            productId = productId,
            offerIdentifier = offerIdentifier,
            displayName = obj.optString("displayName"),
            isEligible = obj.optBoolean("isEligible", false),
            requiresSignature = obj.optBoolean("requiresSignature", false),
            code = optionalString(obj, "code"),
            redemptionUrl = optionalString(obj, "redemptionUrl"),
        )
    }

    /** JS'ten gelen `{ supportEmail?, supportUrl?, locale?, strings? }` seçeneklerini çözer. */
    fun customerCenterOptions(json: String): CustomerCenterOptions {
        val obj = parseObject(json, "Customer Center seçenekleri")
        val strings = LinkedHashMap<String, String>()
        obj.optJSONObject("strings")?.let { raw ->
            for (key in raw.keys()) {
                (raw.opt(key) as? String)?.let { strings[key] = it }
            }
        }
        return CustomerCenterOptions(
            supportEmail = optionalString(obj, "supportEmail"),
            supportUrl = optionalString(obj, "supportUrl"),
            localeOverride = optionalString(obj, "locale")?.let { Locale.forLanguageTag(it.replace('_', '-')) },
            strings = strings,
        )
    }

    /** Modal sunum sonucunu `{ result, customerInfo?, error? }` biçimine çevirir. */
    fun presentation(result: PresentationResult): JSONObject = when (result) {
        is PresentationResult.Purchased -> JSONObject().apply {
            put("result", "purchased")
            put("customerInfo", customerInfo(result.customerInfo))
        }
        is PresentationResult.Restored -> JSONObject().apply {
            put("result", "restored")
            put("customerInfo", customerInfo(result.customerInfo))
        }
        PresentationResult.Cancelled -> JSONObject().put("result", "cancelled")
        is PresentationResult.Error -> presentationError(result.error.code, result.error.message, result.error.status, result.error.traceId)
    }

    /** Ekran gösterilemediğinde dönen `{ result: "error", error: { code, message, status?, traceId? } }`. */
    fun presentationError(code: String, message: String?, status: Int? = null, traceId: String? = null): JSONObject =
        JSONObject().apply {
            put("result", "error")
            put(
                "error",
                JSONObject().apply {
                    put("code", code)
                    put("message", message ?: code)
                    putOpt("status", status)
                    putOpt("traceId", traceId)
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
            putOpt("lastScreenId", result.result.lastScreenId)
        }
        is FlowPresentationResult.Error -> flowError(result.error.code, result.error.message, result.error.status, result.error.traceId)
    }

    /** Akış indirilemediğinde ya da açılamadığında dönen `{ status: "error", answers: {}, error: { code, message } }`. */
    fun flowError(code: String, message: String?, status: Int? = null, traceId: String? = null): JSONObject =
        JSONObject().apply {
            put("status", "error")
            put("answers", JSONObject())
            put(
                "error",
                JSONObject().apply {
                    put("code", code)
                    put("message", message ?: code)
                    putOpt("status", status)
                    putOpt("traceId", traceId)
                },
            )
        }

    private fun parseObject(json: String, what: String): JSONObject = try {
        JSONObject(json)
    } catch (e: JSONException) {
        throw MonaryoException(MonaryoException.VALIDATION_FAILED, "$what JSON nesnesi olmalıdır.", cause = e)
    }

    fun optionalString(obj: JSONObject, key: String): String? =
        if (obj.isNull(key)) null else obj.optString(key).takeIf { it.isNotEmpty() }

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
