package com.monaryo.kmp.internal

import com.monaryo.kmp.CustomerCenterOptions
import com.monaryo.kmp.CustomerCenterResult
import com.monaryo.kmp.CustomerInfo
import com.monaryo.kmp.EntitlementInfo
import com.monaryo.kmp.FlowResult
import com.monaryo.kmp.LogInResult
import com.monaryo.kmp.MonaryoFlow
import com.monaryo.kmp.MonaryoErrorCode
import com.monaryo.kmp.MonaryoException
import com.monaryo.kmp.NonSubscriptionTransaction
import com.monaryo.kmp.Offering
import com.monaryo.kmp.Offerings
import com.monaryo.kmp.Package
import com.monaryo.kmp.PaywallResult
import com.monaryo.kmp.PeriodType
import com.monaryo.kmp.PurchaseResult
import com.monaryo.kmp.SetAttributesResult
import com.monaryo.kmp.Store
import com.monaryo.kmp.StoreOffer
import com.monaryo.kmp.StoreOfferKind
import com.monaryo.kmp.StoreProduct
import com.monaryo.kmp.StorePurchaseIntent
import com.monaryo.kmp.SubscriptionInfo
import com.monaryo.kmp.SubscriptionStatus
import com.monaryo.kmp.VerificationResult
import com.monaryo.kmp.Wallet
import com.monaryo.kmp.WalletBalance
import com.monaryo.kmp.WalletOperation
import com.monaryo.kmp.WalletTransaction
import com.monaryo.kmp.WalletTransactionPage
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject
import kotlin.math.roundToLong

/**
 * Yerel köprülerden (iOS/Android) gelen JSON'u modellere çevirir. Biçim Unity, React Native ve Capacitor
 * köprüleriyle aynıdır; sunucunun `{ "subscriber": … }` sarmalı da kabul edilir. Biçim bozuksa
 * [MonaryoErrorCode.UNEXPECTED_RESPONSE] fırlatılır; sözleşmeye sonradan eklenen enum değerleri hata değil
 * `UNKNOWN` olur.
 */
internal object ModelParser {
    fun parseCustomerInfo(json: String): CustomerInfo = decode(json, "CustomerInfo") { customerInfoFrom(it, "customerInfo") }

    fun parseOfferings(json: String): Offerings = decode(json, "Offerings") { value ->
        val raw = obj(value, "offerings")
        val all = LinkedHashMap<String, Offering>()
        array(raw["offerings"], "offerings.offerings").forEachIndexed { index, item ->
            val offering = offeringFrom(item, "offerings.offerings[$index]")
            all[offering.identifier] = offering
        }
        val currentId = optionalString(raw["currentOfferingId"], "offerings.currentOfferingId")
        Offerings(current = currentId?.let(all::get), all = all)
    }

    fun parsePurchaseResult(json: String): PurchaseResult = decode(json, "PurchaseResult") { value ->
        val raw = obj(value, "purchase")
        PurchaseResult(
            customerInfo = customerInfoFrom(raw["customerInfo"], "purchase.customerInfo"),
            productIdentifier = string(raw["productIdentifier"], "purchase.productIdentifier"),
            // Mağaza işlem kimliği vermediyse (ör. bekleyen Play satın alması) boş metin.
            transactionIdentifier = optionalString(raw["transactionIdentifier"], "purchase.transactionIdentifier") ?: "",
        )
    }

    /** Köprünün App Store satın alma niyeti bildirimini (`{ productIdentifier, winBackOfferIdentifier? }`) çözer. */
    fun parsePurchaseIntent(json: String): StorePurchaseIntent = decode(json, "StorePurchaseIntent") { value ->
        val raw = obj(value, "purchaseIntent")
        StorePurchaseIntent(
            productIdentifier = string(raw["productIdentifier"], "purchaseIntent.productIdentifier"),
            winBackOfferIdentifier = lenientString(raw["winBackOfferIdentifier"])?.takeIf { it.isNotEmpty() },
        )
    }

    fun parseLogInResult(json: String): LogInResult = decode(json, "LogInResult") { value ->
        val raw = obj(value, "logIn")
        // Sunucu `/identify` yanıtı `{ subscriber, created }`, köprü yanıtı `{ customerInfo, created }` biçimindedir.
        val info = if ("customerInfo" in raw) raw["customerInfo"] else raw
        LogInResult(customerInfoFrom(info, "logIn.customerInfo"), boolean(raw["created"], "logIn.created", false))
    }

    fun parseSetAttributesResult(json: String): SetAttributesResult = decode(json, "SetAttributesResult") { value ->
        val raw = obj(value, "attributes")
        SetAttributesResult(
            updated = long(raw["updated"], "attributes.updated").toInt(),
            deleted = long(raw["deleted"], "attributes.deleted").toInt(),
            ignored = array(raw["ignored"], "attributes.ignored")
                .mapIndexed { index, item -> string(item, "attributes.ignored[$index]") },
        )
    }

    /** Köprüdeki cüzdan JSON'ları sözleşme 3.10 biçimindedir; `verification` alanı eklenir. */
    fun parseWallet(json: String): Wallet = decode(json, "Wallet") { value ->
        val raw = obj(value, "wallet")
        Wallet(
            appUserId = string(raw["appUserId"], "wallet.appUserId"),
            balances = requiredArray(raw["balances"], "wallet.balances").mapIndexed { index, item ->
                val path = "wallet.balances[$index]"
                val balance = obj(item, path)
                WalletBalance(
                    currency = string(balance["currency"], "$path.currency"),
                    name = string(balance["name"], "$path.name"),
                    balance = strictLong(balance["balance"], "$path.balance"),
                    updatedAtMillis = optionalDate(balance["updatedAt"], "$path.updatedAt"),
                )
            },
            verification = VerificationResult.fromValue(lenientString(raw["verification"])),
        )
    }

    fun parseWalletTransactionPage(json: String): WalletTransactionPage = decode(json, "WalletTransactionPage") { value ->
        val raw = obj(value, "page")
        WalletTransactionPage(
            transactions = requiredArray(raw["transactions"], "page.transactions")
                .mapIndexed { index, item -> walletTransactionFrom(item, "page.transactions[$index]") },
            nextCursor = optionalString(raw["nextCursor"], "page.nextCursor"),
            verification = VerificationResult.fromValue(lenientString(raw["verification"])),
        )
    }

    fun parseWalletOperation(json: String): WalletOperation = decode(json, "WalletOperation") { value ->
        val raw = obj(value, "operation")
        WalletOperation(
            appUserId = string(raw["appUserId"], "operation.appUserId"),
            transaction = walletTransactionFrom(raw["transaction"], "operation.transaction"),
            balance = strictLong(obj(raw["balance"], "operation.balance")["balance"], "operation.balance.balance"),
            verification = VerificationResult.fromValue(lenientString(raw["verification"])),
        )
    }

    private fun walletTransactionFrom(value: JsonElement?, path: String): WalletTransaction {
        val raw = obj(value, path)
        return WalletTransaction(
            id = string(raw["id"], "$path.id"),
            currency = string(raw["currency"], "$path.currency"),
            amount = strictLong(raw["amount"], "$path.amount"),
            reason = string(raw["reason"], "$path.reason"),
            balanceAfter = strictLong(raw["balanceAfter"], "$path.balanceAfter"),
            reference = optionalString(raw["reference"], "$path.reference"),
            store = optional(raw["store"]) { Store.fromValue(lenientString(it)) },
            storeTransactionId = optionalString(raw["storeTransactionId"], "$path.storeTransactionId"),
            createdAtMillis = optionalDate(raw["createdAt"], "$path.createdAt") ?: throw fail("$path.createdAt", "ISO 8601 zaman"),
        )
    }

    /** `{ "offers": [...] }` yanıtını (sözleşme 3.8.1) çözer. */
    fun parseOffers(json: String): List<StoreOffer> = decode(json, "StoreOffer") { value ->
        val raw = obj(value, "offers")
        array(raw["offers"], "offers.offers").mapIndexed { index, item -> offerFrom(item, "offers.offers[$index]") }
    }

    /** Köprünün paywall sonucunu (`{ type, customerInfo?, error? }`) çözer. */
    fun parsePaywallResult(json: String): PaywallResult = decode(json, "PaywallResult") { value ->
        val raw = obj(value, "paywall")
        when (string(raw["type"], "paywall.type")) {
            "purchased" -> PaywallResult.Purchased(customerInfoFrom(raw["customerInfo"], "paywall.customerInfo"))
            "restored" -> PaywallResult.Restored(customerInfoFrom(raw["customerInfo"], "paywall.customerInfo"))
            "cancelled" -> PaywallResult.Cancelled
            "error" -> PaywallResult.Error(exceptionFromPayload(obj(raw["error"], "paywall.error")))
            else -> throw fail("paywall.type", "purchased | restored | cancelled | error")
        }
    }

    /** Köprünün akış sonucunu (`{ type, answers, lastScreenId?, error? }`) çözer. */
    /** `{id, version, document}`; belge nesne olarak doğrulanır ve metin olarak taşınır. */
    fun parseFlow(json: String): MonaryoFlow = decode(json, "MonaryoFlow") { value ->
        val raw = obj(value, "flow")
        val version = long(raw["version"], "flow.version")
        if (version !in 1..Int.MAX_VALUE) throw fail("flow.version", "pozitif tamsayı")
        MonaryoFlow(string(raw["id"], "flow.id"), version.toInt(), obj(raw["document"], "flow.document").toString())
    }

    fun parseFlowResult(json: String): FlowResult = decode(json, "FlowResult") { value ->
        val raw = obj(value, "flow")
        when (string(raw["type"], "flow.type")) {
            "completed" -> FlowResult.Completed(flowAnswers(raw["answers"]), lenientString(raw["lastScreenId"]))
            "dismissed" -> FlowResult.Dismissed(flowAnswers(raw["answers"]), lenientString(raw["lastScreenId"]))
            "error" -> FlowResult.Error(exceptionFromPayload(obj(raw["error"], "flow.error")))
            else -> throw fail("flow.type", "completed | dismissed | error")
        }
    }

    /** Yanıtlar soru kimliğinden seçenek kimliklerine eşlemedir; alan yoksa boş kabul edilir. */
    private fun flowAnswers(value: JsonElement?): Map<String, List<String>> {
        if (value == null || value is JsonNull) return emptyMap()
        return obj(value, "flow.answers").mapValues { (questionId, options) ->
            (options as? JsonArray ?: throw fail("flow.answers.$questionId", "dizi")).mapIndexed { index, option ->
                string(option, "flow.answers.$questionId[$index]")
            }
        }
    }

    /** Köprünün Customer Center sonucunu (`{ type, customerInfo?, error? }`) çözer. */
    fun parseCustomerCenterResult(json: String): CustomerCenterResult = decode(json, "CustomerCenterResult") { value ->
        val raw = obj(value, "customerCenter")
        when (string(raw["type"], "customerCenter.type")) {
            "dismissed" -> CustomerCenterResult.Dismissed
            "restored" -> CustomerCenterResult.Restored(customerInfoFrom(raw["customerInfo"], "customerCenter.customerInfo"))
            "error" -> CustomerCenterResult.Error(exceptionFromPayload(obj(raw["error"], "customerCenter.error")))
            else -> throw fail("customerCenter.type", "dismissed | restored | error")
        }
    }

    /**
     * Köprünün hata yükünü (`{ code, message, status, traceId, detail, fields, failureReason, storeCode }`) tek tip
     * hataya çevirir.
     */
    fun exceptionFromPayload(payload: JsonObject): MonaryoException {
        val nativeCode = lenientString(payload["code"])
        val status = when (val raw = payload["status"]) {
            is JsonPrimitive -> raw.intOrNull ?: raw.doubleOrNull?.takeIf { it % 1.0 == 0.0 }?.toInt()
            else -> null
        }
        val code = MonaryoErrorCode.normalize(nativeCode, status)
        val fields = LinkedHashMap<String, String>()
        (payload["fields"] as? JsonObject)?.forEach { (key, value) -> lenientString(value)?.let { fields[key] = it } }
        return MonaryoException(
            code = code,
            message = lenientString(payload["message"]) ?: "Monaryo: $code",
            status = status,
            traceId = lenientString(payload["traceId"]),
            detail = lenientString(payload["detail"]),
            fields = fields,
            nativeCode = nativeCode,
        ).also { error ->
            error.failureReason = lenientString(payload["failureReason"])?.takeIf { it.isNotEmpty() }
            error.storeCode = lenientString(payload["storeCode"])?.takeIf { it.isNotEmpty() }
        }
    }

    // Köprülere gönderilen biçimler

    /** Teklifin sözleşme biçimi (`productId`, `eligible`, `redemptionUrl` …). */
    fun offerToJson(offer: StoreOffer): JsonObject = buildJsonObject {
        put("store", offer.rawStore)
        put("kind", offer.rawKind)
        put("productId", offer.productId)
        put("offerIdentifier", offer.offerIdentifier)
        put("displayName", offer.displayName)
        put("eligible", offer.isEligible)
        put("requiresSignature", offer.requiresSignature)
        put("code", offer.code)
        put("redemptionUrl", offer.redemptionUrl)
    }

    /** Customer Center seçeneklerinin köprü biçimi; boş değerler gönderilmez. */
    fun customerCenterOptionsToJson(options: CustomerCenterOptions): JsonObject = buildJsonObject {
        options.supportEmail?.trim()?.takeIf { it.isNotEmpty() }?.let { put("supportEmail", it) }
        options.supportUrl?.trim()?.takeIf { it.isNotEmpty() }?.let { put("supportUrl", it) }
        options.locale?.trim()?.takeIf { it.isNotEmpty() }?.let { put("localeOverride", it) }
        putJsonObject("strings") { options.strings.forEach { (key, value) -> put(key, value) } }
    }

    // Modeller

    private fun customerInfoFrom(value: JsonElement?, path: String): CustomerInfo {
        val raw = obj(value, path)
        val body = raw["subscriber"] as? JsonObject ?: raw
        val appUserId = string(body["appUserId"], "$path.appUserId")
        val entitlements = LinkedHashMap<String, EntitlementInfo>()
        body["entitlements"].takeUnless { it == null || it is JsonNull }?.let { rawEntitlements ->
            obj(rawEntitlements, "$path.entitlements").forEach { (key, item) ->
                entitlements[key] = entitlementFrom(item, "$path.entitlements.$key")
            }
        }
        return CustomerInfo(
            appUserId = appUserId,
            originalAppUserId = optionalString(body["originalAppUserId"], "$path.originalAppUserId") ?: appUserId,
            firstSeenAtMillis = optionalDate(body["firstSeenAt"], "$path.firstSeenAt"),
            requestedAtMillis = optionalDate(body["requestedAt"], "$path.requestedAt"),
            managementUrl = optionalString(body["managementUrl"], "$path.managementUrl")?.takeIf { it.isNotEmpty() },
            entitlements = entitlements,
            subscriptions = array(body["subscriptions"], "$path.subscriptions")
                .mapIndexed { index, item -> subscriptionFrom(item, "$path.subscriptions[$index]") },
            nonSubscriptions = array(body["nonSubscriptions"], "$path.nonSubscriptions")
                .mapIndexed { index, item -> nonSubscriptionFrom(item, "$path.nonSubscriptions[$index]") },
            verification = VerificationResult.fromValue(lenientString(body["verification"])),
        )
    }

    private fun entitlementFrom(value: JsonElement?, path: String): EntitlementInfo {
        val raw = obj(value, path)
        return EntitlementInfo(
            identifier = string(raw["identifier"], "$path.identifier"),
            isActive = boolean(raw["isActive"], "$path.isActive"),
            productId = string(raw["productId"], "$path.productId"),
            store = Store.fromValue(lenientString(raw["store"])),
            periodType = PeriodType.fromValue(lenientString(raw["periodType"])),
            purchasedAtMillis = optionalDate(raw["purchasedAt"], "$path.purchasedAt"),
            expiresAtMillis = optionalDate(raw["expiresAt"], "$path.expiresAt"),
            willRenew = boolean(raw["willRenew"], "$path.willRenew", false),
            isSandbox = boolean(raw["isSandbox"], "$path.isSandbox", false),
            billingIssueDetectedAtMillis = optionalDate(raw["billingIssueDetectedAt"], "$path.billingIssueDetectedAt"),
            unsubscribeDetectedAtMillis = optionalDate(raw["unsubscribeDetectedAt"], "$path.unsubscribeDetectedAt"),
            isProvisional = boolean(raw["isProvisional"], "$path.isProvisional", false),
        )
    }

    private fun subscriptionFrom(value: JsonElement?, path: String): SubscriptionInfo {
        val raw = obj(value, path)
        return SubscriptionInfo(
            productId = string(raw["productId"], "$path.productId"),
            store = Store.fromValue(lenientString(raw["store"])),
            status = SubscriptionStatus.fromValue(lenientString(raw["status"])),
            periodType = PeriodType.fromValue(lenientString(raw["periodType"])),
            purchasedAtMillis = optionalDate(raw["purchasedAt"], "$path.purchasedAt"),
            originalPurchasedAtMillis = optionalDate(raw["originalPurchasedAt"], "$path.originalPurchasedAt"),
            expiresAtMillis = optionalDate(raw["expiresAt"], "$path.expiresAt"),
            willRenew = boolean(raw["willRenew"], "$path.willRenew", false),
            isSandbox = boolean(raw["isSandbox"], "$path.isSandbox", false),
            priceMicros = optional(raw["priceMicros"]) { long(it, "$path.priceMicros") },
            currency = optionalString(raw["currency"], "$path.currency"),
        )
    }

    private fun nonSubscriptionFrom(value: JsonElement?, path: String): NonSubscriptionTransaction {
        val raw = obj(value, path)
        return NonSubscriptionTransaction(
            productId = string(raw["productId"], "$path.productId"),
            store = Store.fromValue(lenientString(raw["store"])),
            purchasedAtMillis = optionalDate(raw["purchasedAt"], "$path.purchasedAt"),
            transactionId = optionalString(raw["transactionId"], "$path.transactionId"),
            isSandbox = boolean(raw["isSandbox"], "$path.isSandbox", false),
        )
    }

    private fun offeringFrom(value: JsonElement?, path: String): Offering {
        val raw = obj(value, path)
        val identifier = string(raw["identifier"], "$path.identifier")
        return Offering(
            identifier = identifier,
            description = optionalString(raw["description"], "$path.description"),
            metadata = (raw["metadata"] as? JsonObject)?.let(::plainMap) ?: emptyMap(),
            availablePackages = array(raw["availablePackages"], "$path.availablePackages")
                .mapIndexed { index, item -> packageFrom(item, identifier, "$path.availablePackages[$index]") },
        )
    }

    private fun packageFrom(value: JsonElement?, offeringIdentifier: String, path: String): Package {
        val raw = obj(value, path)
        val productPath = "$path.product"
        val product = obj(raw["product"], productPath)
        return Package(
            identifier = string(raw["identifier"], "$path.identifier"),
            offeringIdentifier = offeringIdentifier,
            product = StoreProduct(
                identifier = string(product["identifier"], "$productPath.identifier"),
                title = optionalString(product["title"], "$productPath.title") ?: "",
                description = optionalString(product["description"], "$productPath.description") ?: "",
                price = double(product["price"], "$productPath.price"),
                priceString = string(product["priceString"], "$productPath.priceString"),
                priceMicros = long(product["priceMicros"], "$productPath.priceMicros"),
                currencyCode = optionalString(product["currencyCode"], "$productPath.currencyCode"),
                subscriptionPeriod = optionalString(product["subscriptionPeriod"], "$productPath.subscriptionPeriod"),
                basePlanId = optionalString(product["basePlanId"], "$productPath.basePlanId"),
                isTestStoreProduct = boolean(product["isTestStoreProduct"], "$productPath.isTestStoreProduct", false),
            ),
        )
    }

    private fun offerFrom(value: JsonElement?, path: String): StoreOffer {
        val raw = obj(value, path)
        val rawStore = string(raw["store"], "$path.store")
        val rawKind = string(raw["kind"], "$path.kind")
        return StoreOffer(
            store = Store.fromValue(rawStore),
            rawStore = rawStore,
            kind = StoreOfferKind.fromValue(rawKind),
            rawKind = rawKind,
            productId = string(raw["productId"], "$path.productId"),
            offerIdentifier = string(raw["offerIdentifier"], "$path.offerIdentifier"),
            displayName = optionalString(raw["displayName"], "$path.displayName") ?: "",
            isEligible = boolean(raw["eligible"], "$path.eligible", false),
            requiresSignature = boolean(raw["requiresSignature"], "$path.requiresSignature", false),
            code = optionalString(raw["code"], "$path.code")?.takeIf { it.isNotEmpty() },
            redemptionUrl = optionalString(raw["redemptionUrl"], "$path.redemptionUrl")?.takeIf { it.isNotEmpty() },
        )
    }

    /** JSON nesnesini düz Kotlin değerlerine çevirir (metadata). */
    private fun plainMap(value: JsonObject): Map<String, Any?> = value.mapValues { (_, item) -> plain(item) }

    private fun plain(value: JsonElement): Any? = when (value) {
        is JsonNull -> null
        is JsonObject -> plainMap(value)
        is JsonArray -> value.map(::plain)
        is JsonPrimitive -> when {
            value.isString -> value.content
            else -> value.booleanOrNull ?: value.longOrNull ?: value.doubleOrNull ?: value.content
        }
    }

    // Temel okuyucular

    private class PayloadException(message: String) : Exception(message)

    private fun <T> decode(json: String, what: String, build: (JsonElement) -> T): T {
        val value = try {
            Json.parseToJsonElement(json)
        } catch (error: SerializationException) {
            throw unexpected(what, "geçerli JSON değil", error)
        }
        return try {
            build(value)
        } catch (error: PayloadException) {
            throw unexpected(what, error.message ?: "geçersiz yük", error)
        }
    }

    private fun unexpected(what: String, reason: String, cause: Throwable): MonaryoException =
        MonaryoException(MonaryoErrorCode.UNEXPECTED_RESPONSE, "Monaryo: $what çözülemedi ($reason).", cause = cause)

    private fun fail(path: String, expected: String): PayloadException = PayloadException("$path: $expected bekleniyordu")

    private fun obj(value: JsonElement?, path: String): JsonObject = value as? JsonObject ?: throw fail(path, "nesne")

    private fun array(value: JsonElement?, path: String): List<JsonElement> = when (value) {
        null, is JsonNull -> emptyList()
        is JsonArray -> value
        else -> throw fail(path, "dizi")
    }

    private fun string(value: JsonElement?, path: String): String =
        (value as? JsonPrimitive)?.takeIf { it.isString }?.content ?: throw fail(path, "metin")

    private fun optionalString(value: JsonElement?, path: String): String? = optional(value) { string(it, path) }

    /** Tür uyuşmazlığında hata yerine `null` (enum ve hata yükleri gibi ileriye uyumlu alanlar). */
    private fun lenientString(value: JsonElement?): String? = (value as? JsonPrimitive)?.takeIf { it.isString }?.content

    private fun boolean(value: JsonElement?, path: String, fallback: Boolean? = null): Boolean {
        if (value == null || value is JsonNull) return fallback ?: throw fail(path, "mantıksal değer")
        return (value as? JsonPrimitive)?.takeIf { !it.isString }?.booleanOrNull ?: throw fail(path, "mantıksal değer")
    }

    private fun long(value: JsonElement?, path: String): Long {
        val primitive = (value as? JsonPrimitive)?.takeIf { it !is JsonNull && !it.isString } ?: throw fail(path, "sayı")
        return primitive.longOrNull
            ?: primitive.doubleOrNull?.takeIf { it.isFinite() }?.roundToLong()
            ?: throw fail(path, "sayı")
    }

    /** Bakiyede yalnız gerçek 64 bit tamsayı kabul edilir; kesirli ya da aralık dışı değer yuvarlanmaz. */
    private fun strictLong(value: JsonElement?, path: String): Long =
        (value as? JsonPrimitive)?.takeIf { it !is JsonNull && !it.isString }?.longOrNull ?: throw fail(path, "64 bit tamsayı")

    private fun requiredArray(value: JsonElement?, path: String): List<JsonElement> =
        value as? JsonArray ?: throw fail(path, "dizi")

    private fun double(value: JsonElement?, path: String): Double =
        (value as? JsonPrimitive)?.takeIf { it !is JsonNull && !it.isString }?.doubleOrNull?.takeIf { it.isFinite() }
            ?: throw fail(path, "sayı")

    private fun optionalDate(value: JsonElement?, path: String): Long? =
        optional(value) { IsoDate.parseMillis(string(it, path)) ?: throw fail(path, "ISO 8601 zaman") }

    private inline fun <T> optional(value: JsonElement?, read: (JsonElement) -> T): T? =
        if (value == null || value is JsonNull) null else read(value)
}
