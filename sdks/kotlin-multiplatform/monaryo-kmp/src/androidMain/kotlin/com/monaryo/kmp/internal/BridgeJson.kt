package com.monaryo.kmp.internal

import com.monaryo.CustomerCenterOptions
import com.monaryo.CustomerInfo
import com.monaryo.EntitlementInfo
import com.monaryo.FlowResult
import com.monaryo.LogInResult
import com.monaryo.MonaryoFlow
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
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

/**
 * com.monaryo modellerini ortak kodun (`ModelParser`) beklediği JSON biçimine çevirir; biçim Unity, React Native
 * ve Capacitor köprüleriyle aynıdır.
 */
internal object BridgeJson {
    fun customerInfo(info: CustomerInfo): JsonObject = buildJsonObject {
        put("appUserId", info.appUserId)
        info.originalAppUserId?.let { put("originalAppUserId", it) }
        iso(info.firstSeenAt)?.let { put("firstSeenAt", it) }
        iso(info.requestedAt)?.let { put("requestedAt", it) }
        info.managementUrl?.let { put("managementUrl", it) }
        putJsonObject("entitlements") { info.entitlements.forEach { (key, value) -> put(key, entitlement(value)) } }
        put("subscriptions", JsonArray(info.subscriptions.map(::subscription)))
        put("nonSubscriptions", JsonArray(info.nonSubscriptions.map(::nonSubscription)))
        put("verification", info.verification.value)
    }

    private fun entitlement(value: EntitlementInfo): JsonObject = buildJsonObject {
        put("identifier", value.identifier)
        put("isActive", value.isActive)
        put("productId", value.productId)
        put("store", value.store.value)
        put("periodType", value.periodType.value)
        iso(value.purchasedAt)?.let { put("purchasedAt", it) }
        iso(value.expiresAt)?.let { put("expiresAt", it) }
        put("willRenew", value.willRenew)
        put("isSandbox", value.isSandbox)
        iso(value.billingIssueDetectedAt)?.let { put("billingIssueDetectedAt", it) }
        iso(value.unsubscribeDetectedAt)?.let { put("unsubscribeDetectedAt", it) }
        put("isProvisional", value.isProvisional)
    }

    private fun subscription(value: SubscriptionInfo): JsonObject = buildJsonObject {
        put("productId", value.productId)
        put("store", value.store.value)
        put("status", value.status.value)
        put("periodType", value.periodType.value)
        iso(value.purchasedAt)?.let { put("purchasedAt", it) }
        iso(value.originalPurchasedAt)?.let { put("originalPurchasedAt", it) }
        iso(value.expiresAt)?.let { put("expiresAt", it) }
        put("willRenew", value.willRenew)
        put("isSandbox", value.isSandbox)
        value.priceMicros?.let { put("priceMicros", it) }
        value.currency?.let { put("currency", it) }
    }

    private fun nonSubscription(value: NonSubscriptionTransaction): JsonObject = buildJsonObject {
        put("productId", value.productId)
        put("store", value.store.value)
        iso(value.purchasedAt)?.let { put("purchasedAt", it) }
        value.transactionId?.let { put("transactionId", it) }
        put("isSandbox", value.isSandbox)
    }

    fun offerings(offerings: Offerings): JsonObject = buildJsonObject {
        offerings.current?.let { put("currentOfferingId", it.identifier) }
        put("offerings", JsonArray(offerings.all.values.map(::offering)))
    }

    private fun offering(offering: Offering): JsonObject = buildJsonObject {
        put("identifier", offering.identifier)
        offering.description?.let { put("description", it) }
        put("metadata", toJson(offering.metadata))
        put("availablePackages", JsonArray(offering.availablePackages.map(::packageJson)))
    }

    private fun packageJson(pkg: Package): JsonObject = buildJsonObject {
        put("identifier", pkg.identifier)
        putJsonObject("product") {
            put("identifier", pkg.productId)
            // Test Store ürününde mağaza ürünü yoktur; ürün kimliği gösterilir.
            put("title", pkg.storeProductDetails?.title ?: pkg.amazonProduct?.title ?: pkg.productId)
            put("description", pkg.storeProductDetails?.description ?: pkg.amazonProduct?.description ?: "")
            put("price", pkg.priceMicros / 1_000_000.0)
            put("priceString", pkg.formattedPrice)
            put("priceMicros", pkg.priceMicros)
            put("currencyCode", pkg.currencyCode)
            pkg.billingPeriod?.let { put("subscriptionPeriod", it) }
            pkg.basePlanId?.let { put("basePlanId", it) }
            if (pkg.isTestStoreProduct) put("isTestStoreProduct", true)
        }
    }

    fun purchaseResult(result: PurchaseResult, pkg: Package): JsonObject = buildJsonObject {
        put("customerInfo", customerInfo(result.customerInfo))
        val purchase = result.storePurchase
        put("productIdentifier", purchase?.products?.firstOrNull() ?: pkg.productId)
        // Test ve bekleyen Play satın almalarında orderId boş olabilir; o durumda satın alma jetonu kullanılır.
        // Test Store satın almasında Play nesnesi yoktur; işlem kimliği `test_…` biçimindedir.
        put("transactionIdentifier", result.transactionId?.takeIf { it.isNotBlank() } ?: purchase?.purchaseToken)
    }

    /** Teklifler sözleşme 3.8.1 biçiminde `{"offers": [...]}` olarak döner. */
    fun offers(offers: List<StoreOffer>): JsonObject = buildJsonObject { put("offers", JsonArray(offers.map(::offer))) }

    fun offer(offer: StoreOffer): JsonObject = buildJsonObject {
        put("store", offer.store.value)
        put("kind", offer.kind.value)
        put("productId", offer.productId)
        put("offerIdentifier", offer.offerIdentifier)
        put("displayName", offer.displayName)
        put("eligible", offer.isEligible)
        put("requiresSignature", offer.requiresSignature)
        put("code", offer.code)
        put("redemptionUrl", offer.redemptionUrl)
    }

    /** Ortak koddan gelen sözleşme biçimindeki teklif nesnesini çözer. */
    fun offer(obj: JsonObject): StoreOffer {
        val productId = obj.string("productId")
        val offerIdentifier = obj.string("offerIdentifier")
        if (productId == null || offerIdentifier == null) {
            throw BridgeFailure(BridgeErrors.VALIDATION_FAILED, "Teklif nesnesinde productId ve offerIdentifier zorunludur.")
        }
        return StoreOffer(
            store = Store.fromValue(obj.string("store")),
            kind = OfferKind.fromValue(obj.string("kind")),
            productId = productId,
            offerIdentifier = offerIdentifier,
            displayName = obj.string("displayName") ?: "",
            isEligible = obj.boolean("eligible"),
            requiresSignature = obj.boolean("requiresSignature"),
            code = obj.string("code"),
            redemptionUrl = obj.string("redemptionUrl"),
        )
    }

    /** Ortak koddaki `CustomerCenterOptions` köprü nesnesini çözer; boş değerler yok sayılır. */
    fun customerCenterOptions(obj: JsonObject?): CustomerCenterOptions {
        if (obj == null) return CustomerCenterOptions()
        val strings = LinkedHashMap<String, String>()
        (obj["strings"] as? JsonObject)?.let { map -> map.keys.forEach { key -> map.string(key)?.let { strings[key] = it } } }
        return CustomerCenterOptions(
            supportEmail = obj.string("supportEmail"),
            supportUrl = obj.string("supportUrl"),
            localeOverride = obj.string("localeOverride")?.let(Locale::forLanguageTag),
            strings = strings,
        )
    }

    /**
     * Sunum sonucunu `{type: purchased|restored|cancelled|error, customerInfo?, error?}` biçimine çevirir.
     * Customer Center'da [PresentationResult.Cancelled] `dismissed` olarak bildirilir.
     */
    fun presentationResult(result: PresentationResult, customerCenter: Boolean): JsonObject = buildJsonObject {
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

    /** İndirilen akış: `{id, version, document}`; belge sunucunun gönderdiği haliyle taşınır. */
    fun flow(flow: MonaryoFlow): JsonObject = buildJsonObject {
        put("id", flow.id)
        put("version", flow.version)
        put("document", Json.parseToJsonElement(flow.documentJson))
    }

    /** Kapanan akışın sonucu: `{type: completed|dismissed, answers, lastScreenId?}`. */
    fun flowResult(result: FlowResult): JsonObject = buildJsonObject {
        put("type", result.status.value)
        put(
            "answers",
            JsonObject(result.answers.mapValues { (_, optionIds) -> JsonArray(optionIds.map { JsonPrimitive(it) }) }),
        )
        result.lastScreenId?.let { put("lastScreenId", it) }
    }

    fun logInResult(result: LogInResult): JsonObject = buildJsonObject {
        put("customerInfo", customerInfo(result.customerInfo))
        put("created", result.created)
    }

    /** Cüzdan yanıtları sözleşme 3.10 biçimindedir; `verification` alanı eklenir. */
    fun wallet(wallet: Wallet): JsonObject = buildJsonObject {
        put("appUserId", wallet.appUserId)
        put(
            "balances",
            JsonArray(
                wallet.balances.map { balance ->
                    buildJsonObject {
                        put("currency", balance.currency)
                        put("name", balance.name)
                        put("balance", balance.balance)
                        iso(balance.updatedAt)?.let { put("updatedAt", it) }
                    }
                },
            ),
        )
        put("verification", wallet.verification.value)
    }

    fun walletTransactionPage(page: WalletTransactionPage): JsonObject = buildJsonObject {
        put("transactions", JsonArray(page.transactions.map(::walletTransaction)))
        page.nextCursor?.let { put("nextCursor", it) }
        put("verification", page.verification.value)
    }

    fun walletOperation(operation: WalletOperation): JsonObject = buildJsonObject {
        put("appUserId", operation.appUserId)
        put("transaction", walletTransaction(operation.transaction))
        putJsonObject("balance") {
            put("currency", operation.transaction.currency)
            put("balance", operation.balance)
        }
        put("verification", operation.verification.value)
    }

    private fun walletTransaction(value: WalletTransaction): JsonObject = buildJsonObject {
        put("id", value.id)
        put("currency", value.currency)
        put("amount", value.amount)
        put("reason", value.reason)
        put("balanceAfter", value.balanceAfter)
        value.reference?.let { put("reference", it) }
        value.store?.let { put("store", it.value) }
        value.storeTransactionId?.let { put("storeTransactionId", it) }
        iso(value.createdAt)?.let { put("createdAt", it) }
    }

    fun setAttributesResult(result: SetAttributesResult): JsonObject = buildJsonObject {
        put("updated", result.updated)
        put("deleted", result.deleted)
        put("ignored", buildJsonArray { result.ignored.forEach { add(JsonPrimitive(it)) } })
    }

    /** Ortak koddan gelen `{ anahtar: metin | null }` JSON'unu çözer. */
    fun attributes(json: String): Map<String, String?> {
        val obj = try {
            Json.parseToJsonElement(json) as? JsonObject
        } catch (_: SerializationException) {
            null
        } ?: throw BridgeFailure(BridgeErrors.VALIDATION_FAILED, "Öznitelikler JSON nesnesi olmalıdır.")
        val result = LinkedHashMap<String, String?>()
        for ((key, value) in obj) {
            result[key] = when {
                value is JsonNull -> null
                value is JsonPrimitive && value.isString -> value.content
                else -> throw BridgeFailure(
                    BridgeErrors.VALIDATION_FAILED,
                    "Öznitelik değeri metin ya da null olmalıdır: $key",
                    fields = mapOf(key to "invalid_value"),
                )
            }
        }
        return result
    }

    /** Boş olmayan metin; alan yoksa, `null` ise ya da metin değilse `null`. */
    fun JsonObject.string(key: String): String? =
        (this[key] as? JsonPrimitive)?.takeIf { it.isString }?.content?.takeIf { it.isNotEmpty() }

    fun JsonObject.boolean(key: String, fallback: Boolean = false): Boolean =
        (this[key] as? JsonPrimitive)?.takeIf { !it.isString }?.booleanOrNull ?: fallback

    fun JsonObject.long(key: String): Long? = (this[key] as? JsonPrimitive)?.takeIf { !it.isString }?.longOrNull

    private fun toJson(value: Any?): JsonElement = when (value) {
        null -> JsonNull
        is JsonElement -> value
        is Map<*, *> -> JsonObject(value.entries.associate { (key, item) -> key.toString() to toJson(item) })
        is Iterable<*> -> JsonArray(value.map(::toJson))
        is String -> JsonPrimitive(value)
        is Number -> JsonPrimitive(value)
        is Boolean -> JsonPrimitive(value)
        else -> JsonPrimitive(value.toString())
    }

    /** ISO 8601 UTC (`2026-12-12T09:30:00Z`); minSdk 24 için java.time yerine SimpleDateFormat. */
    private fun iso(date: Date?): String? {
        if (date == null) return null
        val format = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US)
        format.timeZone = TimeZone.getTimeZone("UTC")
        return format.format(date)
    }
}
