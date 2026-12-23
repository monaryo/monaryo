package com.monaryo.internal

import com.monaryo.CustomerInfo
import com.monaryo.EntitlementInfo
import com.monaryo.Experiment
import com.monaryo.MonaryoException
import com.monaryo.NonSubscriptionTransaction
import com.monaryo.OfferKind
import com.monaryo.OfferingPaywall
import com.monaryo.PaywallExitOfferFrequency
import com.monaryo.PeriodType
import com.monaryo.SetAttributesResult
import com.monaryo.Store
import com.monaryo.StoreOffer
import com.monaryo.SubscriptionInfo
import com.monaryo.SubscriptionStatus
import com.monaryo.Wallet
import com.monaryo.WalletBalance
import com.monaryo.WalletOperation
import com.monaryo.WalletTransaction
import com.monaryo.WalletTransactionPage
import com.monaryo.WebCheckoutInApp
import com.monaryo.WebProduct
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.util.Calendar
import java.util.Date
import java.util.TimeZone

/** Sunucudan gelen ham teklif yapısı (fiyatsız). */
internal data class RawOfferings(
    val currentOfferingId: String?,
    val offerings: List<RawOffering>,
    val experiment: Experiment? = null,
    /** Uygulamadan web ödemesi ayarı (sözleşme 3.11.7); eski sunucularda `null`. */
    val webCheckoutInApp: WebCheckoutInApp? = null,
)

internal data class RawOffering(
    val identifier: String,
    val description: String?,
    val metadata: Map<String, Any?>,
    val packages: List<RawPackage>,
    /** Teklife bağlı paywall; alan yoksa `null` (geriye uyum). */
    val paywall: OfferingPaywall? = null,
    /** Paywall'un çıkış teklifi; öteki tekliflere [PaywallOfferingLinker] bağlar. */
    val exitOffer: RawExitOffer? = null,
)

internal data class RawExitOffer(
    val offeringId: String,
    val frequency: PaywallExitOfferFrequency,
    /** İkinci ekranın ayrı belgesi; `null` ise ana paywall'un belgesi kullanılır. */
    val paywall: OfferingPaywall?,
)

internal data class RawPackage(
    val identifier: String,
    /** Google ürün kimliği; tanımlı değilse `null`. */
    val googleProductId: String?,
    /** Apple ürün kimliği; tanımlı değilse `null` (Test Store ürün kimliği için yedek). */
    val appleProductId: String? = null,
    /** Amazon SKU'su (abonelikte dönem SKU'su); tanımlı değilse `null`. */
    val amazonProductId: String? = null,
    /** Web ödemesi ürünü (sözleşme 3.11.1); tanımlı değilse `null`. */
    val webProduct: WebProduct? = null,
)

/** Sözleşmedeki JSON gövdelerini modellere çeviren yardımcılar. */
internal object JsonParser {

    /** `{ "subscriber": … , "created"?, "transferred"? }` gövdesini çözer. */
    fun parseSubscriberResponse(body: String): Pair<CustomerInfo, Boolean?> {
        try {
            val root = JSONObject(body)
            val subscriber = root.getJSONObject("subscriber")
            val transferred = root.optBooleanOrNull("transferred") ?: subscriber.optBooleanOrNull("transferred")
            val info = parseSubscriber(subscriber).copy(transferred = transferred)
            return info to root.optBooleanOrNull("created")
        } catch (e: JSONException) {
            throw invalidResponse(e)
        }
    }

    fun parseSubscriber(json: JSONObject): CustomerInfo {
        val entitlements = LinkedHashMap<String, EntitlementInfo>()
        json.optJSONObject("entitlements")?.let { map ->
            val keys = map.keys()
            while (keys.hasNext()) {
                val key = keys.next()
                val e = map.optJSONObject(key) ?: continue
                entitlements[key] = EntitlementInfo(
                    identifier = e.stringOrNull("identifier") ?: key,
                    isActive = e.optBoolean("isActive", false),
                    productId = e.stringOrNull("productId").orEmpty(),
                    store = Store.fromValue(e.stringOrNull("store")),
                    periodType = PeriodType.fromValue(e.stringOrNull("periodType")),
                    purchasedAt = e.dateOrNull("purchasedAt"),
                    expiresAt = e.dateOrNull("expiresAt"),
                    willRenew = e.optBoolean("willRenew", false),
                    isSandbox = e.optBoolean("isSandbox", false),
                    billingIssueDetectedAt = e.dateOrNull("billingIssueDetectedAt"),
                    unsubscribeDetectedAt = e.dateOrNull("unsubscribeDetectedAt"),
                )
            }
        }
        val subscriptions = json.optJSONArray("subscriptions").objects().map { s ->
            SubscriptionInfo(
                productId = s.stringOrNull("productId").orEmpty(),
                store = Store.fromValue(s.stringOrNull("store")),
                status = SubscriptionStatus.fromValue(s.stringOrNull("status")),
                periodType = PeriodType.fromValue(s.stringOrNull("periodType")),
                purchasedAt = s.dateOrNull("purchasedAt"),
                originalPurchasedAt = s.dateOrNull("originalPurchasedAt"),
                expiresAt = s.dateOrNull("expiresAt"),
                willRenew = s.optBoolean("willRenew", false),
                isSandbox = s.optBoolean("isSandbox", false),
                priceMicros = if (s.has("priceMicros") && !s.isNull("priceMicros")) s.getLong("priceMicros") else null,
                currency = s.stringOrNull("currency"),
            )
        }
        val nonSubscriptions = json.optJSONArray("nonSubscriptions").objects().map { n ->
            NonSubscriptionTransaction(
                productId = n.stringOrNull("productId").orEmpty(),
                store = Store.fromValue(n.stringOrNull("store")),
                purchasedAt = n.dateOrNull("purchasedAt"),
                transactionId = n.stringOrNull("transactionId"),
                isSandbox = n.optBoolean("isSandbox", false),
            )
        }
        return CustomerInfo(
            appUserId = json.getString("appUserId"),
            originalAppUserId = json.stringOrNull("originalAppUserId"),
            firstSeenAt = json.dateOrNull("firstSeenAt"),
            requestedAt = json.dateOrNull("requestedAt"),
            managementUrl = json.stringOrNull("managementUrl"),
            entitlements = entitlements,
            subscriptions = subscriptions,
            nonSubscriptions = nonSubscriptions,
        )
    }

    fun parseOfferings(body: String, logger: Logger? = null): RawOfferings {
        try {
            val root = JSONObject(body)
            val offerings = root.optJSONArray("offerings").objects().map { o ->
                RawOffering(
                    identifier = o.getString("identifier"),
                    description = o.stringOrNull("description"),
                    metadata = o.optJSONObject("metadata")?.toMap() ?: emptyMap(),
                    packages = o.optJSONArray("packages").objects().map { p ->
                        RawPackage(
                            identifier = p.getString("identifier"),
                            googleProductId = p.optJSONObject("platformProductIds")?.stringOrNull("google"),
                            appleProductId = p.optJSONObject("platformProductIds")?.stringOrNull("apple"),
                            amazonProductId = p.optJSONObject("platformProductIds")?.stringOrNull("amazon"),
                            webProduct = parseWebProduct(p.optJSONObject("products")?.optJSONObject("web")),
                        )
                    },
                    paywall = o.optJSONObject("paywall")?.let { PaywallParser.parsePaywall(it, logger) },
                    exitOffer = o.optJSONObject("paywall")?.let { PaywallParser.parseExitOffer(it, logger) },
                )
            }
            val experiment = root.optJSONObject("experiment")?.let { e ->
                val id = e.stringOrNull("id")
                val variant = e.stringOrNull("variant")
                if (id != null && variant != null) Experiment(id, variant) else null
            }
            val inApp = root.optJSONObject("webCheckout")?.optJSONObject("inApp")?.let { o ->
                val countries = o.optJSONArray("countries")
                WebCheckoutInApp(
                    enabled = o.optBoolean("enabled", false),
                    countries = List(countries?.length() ?: 0) { countries!!.optString(it) }.filter { it.length == 2 },
                )
            }
            return RawOfferings(root.stringOrNull("currentOfferingId"), offerings, experiment, inApp)
        } catch (e: JSONException) {
            throw invalidResponse(e)
        }
    }

    /** Alan eksik ya da bozuksa `null` döner; teklifler etkilenmez. */
    private fun parseWebProduct(json: JSONObject?): WebProduct? {
        if (json == null) return null
        val price = (json.opt("priceMicros") as? Number)?.toLong() ?: return null
        return WebProduct(
            productId = json.stringOrNull("productId")?.takeIf { it.isNotEmpty() } ?: return null,
            provider = json.stringOrNull("provider") ?: return null,
            priceMicros = price.takeIf { it >= 0 } ?: return null,
            currency = json.stringOrNull("currency")?.takeIf { it.isNotEmpty() } ?: return null,
            period = json.stringOrNull("period"),
            trialPeriod = json.stringOrNull("trialPeriod"),
        )
    }

    /** `{ "offers": [...] }` gövdesini çözer (sözleşme 3.8.1). */
    fun parseOffers(body: String): List<StoreOffer> {
        try {
            return JSONObject(body).optJSONArray("offers").objects().map { o ->
                StoreOffer(
                    store = Store.fromValue(o.stringOrNull("store")),
                    kind = OfferKind.fromValue(o.stringOrNull("kind")),
                    productId = o.getString("productId"),
                    offerIdentifier = o.getString("offerIdentifier"),
                    displayName = o.stringOrNull("displayName").orEmpty(),
                    isEligible = o.optBoolean("eligible", false),
                    requiresSignature = o.optBoolean("requiresSignature", false),
                    code = o.stringOrNull("code"),
                    redemptionUrl = o.stringOrNull("redemptionUrl"),
                )
            }
        } catch (e: JSONException) {
            throw invalidResponse(e)
        }
    }

    /** Test Store satın alma yanıtındaki `transaction.transactionId` (sözleşme 3.9.1); yoksa `null`. */
    fun parseTestStoreTransactionId(body: String): String? = try {
        JSONObject(body).optJSONObject("transaction")?.stringOrNull("transactionId")
    } catch (_: JSONException) {
        null
    }

    /** `{ "updated": n, "deleted": n, "ignored": [...] }` gövdesini çözer. */
    fun parseSetAttributesResult(body: String): SetAttributesResult {
        try {
            val root = JSONObject(body)
            val ignored = root.optJSONArray("ignored")
            return SetAttributesResult(
                updated = root.getInt("updated"),
                deleted = root.getInt("deleted"),
                ignored = if (ignored == null) emptyList() else List(ignored.length()) { ignored.getString(it) },
            )
        } catch (e: JSONException) {
            throw invalidResponse(e)
        }
    }

    /** `{ "appUserId", "balances": [...] }` gövdesini çözer (sözleşme 3.10.1). */
    fun parseWallet(body: String): Wallet = parsing(body) { root ->
        val balances = root.getJSONArray("balances")
        Wallet(
            appUserId = root.getString("appUserId"),
            balances = List(balances.length()) { index ->
                val b = balances.getJSONObject(index)
                WalletBalance(
                    currency = b.getString("currency"),
                    name = b.getString("name"),
                    balance = b.strictLong("balance"),
                    updatedAt = b.dateOrNull("updatedAt"),
                )
            },
        )
    }

    /** `{ "transactions": [...], "nextCursor"? }` gövdesini çözer (sözleşme 3.10.3). */
    fun parseWalletPage(body: String): WalletTransactionPage = parsing(body) { root ->
        val transactions = root.getJSONArray("transactions")
        WalletTransactionPage(
            transactions = List(transactions.length()) { parseWalletTransaction(transactions.getJSONObject(it)) },
            nextCursor = root.stringOrNull("nextCursor"),
        )
    }

    /** `{ "appUserId", "transaction", "balance": { "balance" } }` gövdesini çözer (sözleşme 3.10.2). */
    fun parseWalletOperation(body: String): WalletOperation = parsing(body) { root ->
        WalletOperation(
            appUserId = root.getString("appUserId"),
            transaction = parseWalletTransaction(root.getJSONObject("transaction")),
            balance = root.getJSONObject("balance").strictLong("balance"),
        )
    }

    private fun parseWalletTransaction(t: JSONObject) = WalletTransaction(
        id = t.getString("id"),
        currency = t.getString("currency"),
        amount = t.strictLong("amount"),
        reason = t.getString("reason"),
        balanceAfter = t.strictLong("balanceAfter"),
        reference = t.stringOrNull("reference"),
        store = t.stringOrNull("store")?.let(Store::fromValue),
        storeTransactionId = t.stringOrNull("storeTransactionId"),
        createdAt = t.dateOrNull("createdAt") ?: throw JSONException("createdAt geçersiz"),
    )

    private inline fun <T> parsing(body: String, parse: (JSONObject) -> T): T = try {
        parse(JSONObject(body))
    } catch (e: JSONException) {
        throw invalidResponse(e)
    }

    /** `getLong` kesirli ve aralık dışı değeri sessizce dönüştürür; bakiyede yalnız gerçek 64 bit tamsayı kabul edilir. */
    private fun JSONObject.strictLong(key: String): Long = when (val value = get(key)) {
        is Int -> value.toLong()
        is Long -> value
        else -> throw JSONException("$key 64 bit tamsayı değil")
    }

    /** Sözleşmedeki hata gövdesinden [MonaryoException] üretir; gövde çözülemezse genel hata döner. */
    fun parseError(status: Int, body: String?): MonaryoException {
        val json = try {
            if (body.isNullOrBlank()) null else JSONObject(body)
        } catch (_: JSONException) {
            null
        }
        val code = json?.stringOrNull("code") ?: defaultCodeFor(status)
        val title = json?.stringOrNull("title")
        val detail = json?.stringOrNull("detail")
        val message = listOfNotNull(title, detail?.takeIf { it.isNotBlank() }).joinToString(": ")
            .ifBlank { "Monaryo isteği başarısız oldu (HTTP $status)." }
        val fields = LinkedHashMap<String, String>()
        json?.optJSONObject("fields")?.let { f ->
            val keys = f.keys()
            while (keys.hasNext()) {
                val k = keys.next()
                fields[k] = f.optString(k)
            }
        }
        return MonaryoException(
            code = code,
            message = message,
            status = if (json != null && json.has("status")) json.optInt("status", status) else status,
            traceId = json?.stringOrNull("trace_id"),
            fields = fields,
        )
    }

    private fun defaultCodeFor(status: Int): String = when (status) {
        401 -> MonaryoException.INVALID_API_KEY
        429 -> MonaryoException.RATE_LIMITED
        else -> MonaryoException.UNKNOWN_ERROR
    }

    fun invalidResponse(e: Throwable) = MonaryoException(
        code = MonaryoException.INVALID_RESPONSE,
        message = "Monaryo yanıtı çözülemedi.",
        cause = e,
    )
}

internal fun JSONObject.stringOrNull(key: String): String? =
    if (has(key) && !isNull(key)) optString(key) else null

internal fun JSONObject.optBooleanOrNull(key: String): Boolean? =
    if (has(key) && !isNull(key)) optBoolean(key) else null

internal fun JSONObject.dateOrNull(key: String): Date? = stringOrNull(key)?.let(Iso8601::parse)

internal fun JSONArray?.objects(): List<JSONObject> {
    if (this == null) return emptyList()
    return (0 until length()).mapNotNull { optJSONObject(it) }
}

internal fun JSONObject.toMap(): Map<String, Any?> {
    val result = LinkedHashMap<String, Any?>()
    val keys = keys()
    while (keys.hasNext()) {
        val k = keys.next()
        result[k] = unwrap(opt(k))
    }
    return result
}

private fun unwrap(value: Any?): Any? = when (value) {
    null, JSONObject.NULL -> null
    is JSONObject -> value.toMap()
    is JSONArray -> (0 until value.length()).map { unwrap(value.opt(it)) }
    else -> value
}

/** ISO 8601 UTC zaman damgası ayrıştırıcı (API 24 uyumlu; `java.time` kullanmaz). */
internal object Iso8601 {
    private val pattern = Regex(
        """^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(?:\.(\d+))?(Z|[+-]\d{2}:?\d{2})$""",
    )

    fun parse(value: String): Date? {
        val m = pattern.matchEntire(value.trim()) ?: return null
        val g = m.groupValues
        val cal = Calendar.getInstance(TimeZone.getTimeZone("UTC"))
        cal.clear()
        cal.set(g[1].toInt(), g[2].toInt() - 1, g[3].toInt(), g[4].toInt(), g[5].toInt(), g[6].toInt())
        val millis = g[7].takeIf { it.isNotEmpty() }?.padEnd(3, '0')?.substring(0, 3)?.toInt() ?: 0
        cal.set(Calendar.MILLISECOND, millis)
        var time = cal.timeInMillis
        val zone = g[8]
        if (zone != "Z") {
            val sign = if (zone[0] == '-') -1 else 1
            val digits = zone.substring(1).replace(":", "")
            val offsetMinutes = digits.substring(0, 2).toInt() * 60 + digits.substring(2, 4).toInt()
            time -= sign * offsetMinutes * 60_000L
        }
        return Date(time)
    }
}
