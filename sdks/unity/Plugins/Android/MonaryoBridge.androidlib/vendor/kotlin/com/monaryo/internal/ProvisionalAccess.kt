package com.monaryo.internal

import com.android.billingclient.api.Purchase
import com.monaryo.CustomerInfo
import com.monaryo.EntitlementInfo
import com.monaryo.MonaryoException
import com.monaryo.PeriodType
import com.monaryo.Store
import com.monaryo.VerificationResult
import java.util.Date
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

/** Satın alma bildiriminin isteğe bağlı alanları; yineleme aynı anahtarla farklı gövde göndermemelidir. */
internal data class PurchaseReport(
    val presentedOfferingId: String? = null,
    val priceMicros: Long? = null,
    val currency: String? = null,
)

/** Sunucuya ulaşılamazken Play'in tamamladığı satın almanın açtığı süreli hak (sözleşme 7.7). */
internal data class ProvisionalGrant(
    val token: String,
    val productId: String,
    val entitlements: List<String>,
    val isSandbox: Boolean,
    val purchasedAt: Long,
    val expiresAt: Long,
    val report: PurchaseReport,
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("token", token)
        put("productId", productId)
        put("entitlements", JSONArray(entitlements))
        put("isSandbox", isSandbox)
        put("purchasedAt", purchasedAt)
        put("expiresAt", expiresAt)
        report.presentedOfferingId?.let { put("presentedOfferingId", it) }
        report.priceMicros?.let { put("priceMicros", it) }
        report.currency?.let { put("currency", it) }
    }

    companion object {
        fun fromJson(json: JSONObject): ProvisionalGrant = ProvisionalGrant(
            token = json.getString("token"),
            productId = json.getString("productId"),
            entitlements = json.getJSONArray("entitlements").strings(),
            isSandbox = json.getBoolean("isSandbox"),
            purchasedAt = json.getLong("purchasedAt"),
            expiresAt = json.getLong("expiresAt"),
            report = PurchaseReport(
                presentedOfferingId = json.stringOrNull("presentedOfferingId"),
                priceMicros = if (json.has("priceMicros")) json.getLong("priceMicros") else null,
                currency = json.stringOrNull("currency"),
            ),
        )
    }
}

/**
 * Geçici hakların kuralları ve kalıcı kaydı. Ürün → hak eşlemesi imzalı `/offerings` yanıtından gelir (sözleşme 3.4.4);
 * eşlemede olmayan ürün hak açmaz.
 */
internal class ProvisionalAccess(
    val isEnabled: Boolean,
    private val store: KeyValueStore,
    private val clock: () -> Long,
    private val logger: Logger,
    private val consumableProductIds: Set<String>,
    private val deviceInfo: DeviceInfo,
    private val obfuscate: (String) -> String,
) {
    private class State(
        var appUserId: String = "",
        var grants: List<ProvisionalGrant> = emptyList(),
        /** Sunucunun açıkça reddettiği jetonlar; sunucu sonra kapansa da hak açmaz. */
        var rejected: List<String> = emptyList(),
        var latestClock: Long = 0L,
    )

    private val lock = Any()

    /** Yalnız imzası doğrulanan `/offerings` yanıtıyla çağrılır; yanıtta eşleme yoksa eskisi silinir. */
    fun saveMap(offeringsJson: String) {
        if (!isEnabled) return
        val map = try {
            JSONObject(offeringsJson).optJSONObject("productEntitlements")
        } catch (e: JSONException) {
            logger.warn("Ürün-hak eşlemesi okunamadı.", e)
            return
        }
        if (map == null) store.remove(KEY_MAP) else store.putString(KEY_MAP, map.toString())
    }

    fun grant(token: String, appUserId: String): ProvisionalGrant? = grants(appUserId).firstOrNull { it.token == token }

    fun grants(appUserId: String): List<ProvisionalGrant> = synchronized(lock) {
        if (!isEnabled) return emptyList()
        val state = load()
        if (state.appUserId == appUserId) state.grants else emptyList()
    }

    fun activeGrants(appUserId: String): List<ProvisionalGrant> = synchronized(lock) {
        val grants = grants(appUserId)
        if (grants.isEmpty()) return emptyList()
        val now = effectiveNow()
        grants.filter { it.expiresAt > now }
    }

    /**
     * Satın alma koşulları sağlıyorsa süreli hak açar. Aynı jetonun hakkı uzamaz: bitiş, Play'in bildirdiği satın alma
     * anından hesaplanır.
     *
     * @return Satın almanın şu anda etkin bir geçici hakkı varsa `true`.
     */
    fun open(purchase: Purchase, appUserId: String, report: PurchaseReport): Boolean = synchronized(lock) {
        if (!isEnabled) return false
        val now = effectiveNow()
        val state = load()
        if (state.appUserId != appUserId) {
            state.appUserId = appUserId
            state.grants = emptyList()
        }
        state.grants.firstOrNull { it.token == purchase.purchaseToken }?.let { return it.expiresAt > now }
        val productId = purchase.products.firstOrNull() ?: return false
        if (purchase.purchaseState != Purchase.PurchaseState.PURCHASED || purchase.isAcknowledged ||
            purchase.products.any { it in consumableProductIds } ||
            purchase.accountIdentifiers?.obfuscatedAccountId != obfuscate(appUserId) ||
            purchase.purchaseToken in state.rejected
        ) {
            return false
        }
        val (isSandbox, entitlements, window) = mapped(productId) ?: return false
        val expiresAt = minOf(purchase.purchaseTime + window.first, now + window.second)
        if (expiresAt <= now) return false
        state.grants = (
            state.grants + ProvisionalGrant(
                purchase.purchaseToken, productId, entitlements, isSandbox, purchase.purchaseTime, expiresAt, report,
            )
            ).takeLast(MAX_GRANTS)
        save(state)
        true
    }

    /** Ürünün eşlemesi: sandbox mı, hakları ve (ürünün erişim süresi, en uzun geçici süre). */
    private fun mapped(productId: String): Triple<Boolean, List<String>, Pair<Long, Long>>? {
        val raw = store.getString(KEY_MAP) ?: return null
        return try {
            val map = JSONObject(raw)
            val environment = map.getString("environment")
            if (environment != PRODUCTION && environment != SANDBOX) return null
            // Cihaz, lisans testi satın almasını gerçeğinden ayıramaz; geliştirme derlemesi canlı ortamda hak açmaz.
            if (environment == PRODUCTION && deviceInfo.isDebuggable) return null
            val window = minOf((map.getDouble("maxAccessSeconds") * 1000).toLong(), MAX_DURATION_MILLIS)
            val product = map.optJSONArray("products").objects().firstOrNull {
                it.optString("store") == Store.GOOGLE.value && it.optString("productId") == productId
            } ?: return null
            val entitlements = product.getJSONArray("entitlements").strings()
            if (entitlements.isEmpty()) return null
            val access = if (product.isNull("accessSeconds")) window else (product.getDouble("accessSeconds") * 1000).toLong()
            Triple(environment == SANDBOX, entitlements, minOf(access, window) to window)
        } catch (e: JSONException) {
            logger.warn("Ürün-hak eşlemesi çözülemedi.", e)
            null
        }
    }

    /** Sunucu satın almayı yanıtladı ya da Play geri aldı: geçici hak biter. */
    fun close(token: String, rejected: Boolean = false): Boolean = synchronized(lock) {
        if (!isEnabled) return false
        val state = load()
        val remaining = state.grants.filterNot { it.token == token }
        val closed = remaining.size != state.grants.size
        val newlyRejected = rejected && token !in state.rejected
        if (!closed && !newlyRejected) return false
        state.grants = remaining
        if (newlyRejected) state.rejected = (state.rejected + token).takeLast(MAX_REJECTED)
        save(state)
        closed
    }

    /** Kullanıcı değişti. Anonim kullanıcı giriş yaptıysa hakları yeni kimliğe geçer, öteki durumda silinir. */
    fun switchUser(appUserId: String, keepsGrants: Boolean) = synchronized(lock) {
        if (!isEnabled) return
        val state = load()
        if (state.grants.isEmpty()) return
        state.appUserId = appUserId
        if (!keepsGrants) state.grants = emptyList()
        save(state)
    }

    /** Etkin geçici hakları sunucunun bilgisine ekler. Sunucuda etkin olan hak değişmez. */
    fun applyTo(info: CustomerInfo, appUserId: String): CustomerInfo {
        val entitlements = info.entitlements.toMutableMap()
        var changed = false
        for (grant in activeGrants(appUserId)) {
            for (identifier in grant.entitlements) {
                val current = entitlements[identifier]
                if (current != null && current.isActive &&
                    (!current.isProvisional || (current.expiresAt?.time ?: Long.MAX_VALUE) >= grant.expiresAt)
                ) {
                    continue
                }
                entitlements[identifier] = EntitlementInfo(
                    identifier = identifier,
                    isActive = true,
                    productId = grant.productId,
                    store = Store.GOOGLE,
                    periodType = PeriodType.UNKNOWN,
                    purchasedAt = Date(grant.purchasedAt),
                    expiresAt = Date(grant.expiresAt),
                    willRenew = false,
                    isSandbox = grant.isSandbox,
                    billingIssueDetectedAt = null,
                    unsubscribeDetectedAt = null,
                    isProvisional = true,
                )
                changed = true
            }
        }
        if (!changed) return info
        // Geçici hak sunucunun imzasını taşımaz; başarısız doğrulama ise gizlenmez.
        val verification = if (info.verification == VerificationResult.VERIFIED) VerificationResult.NOT_REQUESTED else info.verification
        return info.copy(entitlements = entitlements, verification = verification)
    }

    /** Cihaz saati geri alınırsa süre yeniden başlamasın diye görülen en ileri an kullanılır. */
    private fun effectiveNow(): Long {
        val now = clock()
        val state = load()
        if (now - state.latestClock >= CLOCK_WRITE_INTERVAL_MILLIS) {
            val latest = state.latestClock
            state.latestClock = now
            save(state)
            return maxOf(now, latest)
        }
        return maxOf(now, state.latestClock)
    }

    private fun load(): State {
        val raw = store.getString(KEY_STATE) ?: return State()
        return try {
            val json = JSONObject(raw)
            State(
                appUserId = json.getString("appUserId"),
                grants = json.optJSONArray("grants").objects().map(ProvisionalGrant::fromJson),
                rejected = json.getJSONArray("rejected").strings(),
                latestClock = json.getLong("latestClock"),
            )
        } catch (e: JSONException) {
            logger.warn("Bozuk geçici hak kaydı silindi.", e)
            store.remove(KEY_STATE)
            State()
        }
    }

    private fun save(state: State) {
        val json = JSONObject()
            .put("appUserId", state.appUserId)
            .put("grants", JSONArray(state.grants.map { it.toJson() }))
            .put("rejected", JSONArray(state.rejected))
            .put("latestClock", state.latestClock)
        store.putString(KEY_STATE, json.toString())
    }

    internal companion object {
        /** Sunucu daha uzununu bildirse de aşılmayan süre: 3 gün. */
        const val MAX_DURATION_MILLIS: Long = 3L * 24 * 60 * 60 * 1000
        const val MAX_GRANTS = 20
        const val MAX_REJECTED = 50
        private const val CLOCK_WRITE_INTERVAL_MILLIS = 60_000L
        private const val PRODUCTION = "production"
        private const val SANDBOX = "sandbox"
        private const val KEY_MAP = "monaryo.productEntitlements"
        private const val KEY_STATE = "monaryo.provisionalAccess"
    }
}

private fun JSONArray.strings(): List<String> = (0 until length()).map(::getString)

/** Yalnız ağ hatası ve 5xx: sunucunun açık yanıtı (4xx, 429 dahil), imza ve çözümleme hatası geçici hak açmaz. */
internal val MonaryoException.allowsProvisionalAccess: Boolean
    get() = this is MonaryoException.NetworkError || (status ?: 0) >= 500

/** Sunucu işlemi açıkça reddetti mi? 408 ve 429 işlem hakkında bir yanıt değildir. */
internal val MonaryoException.rejectsTransaction: Boolean
    get() = status != null && status in 400..499 && status != 408 && status != 429
