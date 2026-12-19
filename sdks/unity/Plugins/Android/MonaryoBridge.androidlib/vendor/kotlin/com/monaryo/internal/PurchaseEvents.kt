package com.monaryo.internal

import com.monaryo.MonaryoException
import com.monaryo.Offering
import com.monaryo.Package
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.security.MessageDigest

/** Satın alma denemesi olay türleri (sözleşme 3.6.1). */
internal enum class PurchaseEventType(val value: String) {
    PURCHASE_COMPLETED("purchase_completed"),
    PURCHASE_CANCELLED("purchase_cancelled"),
    PURCHASE_PENDING("purchase_pending"),
    PURCHASE_FAILED("purchase_failed"),
    RESTORE_COMPLETED("restore_completed"),
    RESTORE_FAILED("restore_failed");

    val isFailure: Boolean get() = this == PURCHASE_FAILED || this == RESTORE_FAILED
    val isRestore: Boolean get() = this == RESTORE_COMPLETED || this == RESTORE_FAILED
}

/** Satın almanın başladığı paket ve varsa paywall; paywall dışı satın almada paywall alanları boştur. */
internal data class PurchaseContext(
    val offeringId: String? = null,
    val packageId: String? = null,
    val paywallId: String? = null,
    val paywallVersion: Int? = null,
    val experimentId: String? = null,
    val variant: String? = null,
    val placement: String? = null,
    val locale: String? = null,
) {
    fun writeTo(json: JSONObject) {
        offeringId?.let { json.put("offeringId", it) }
        packageId?.let { json.put("packageId", it) }
        paywallId?.let { json.put("paywallId", it) }
        paywallVersion?.let { json.put("paywallVersion", it) }
        // Sözleşme 3.6: deney kimliği ile varyant birlikte gider ya da hiç gitmez.
        if (experimentId != null && variant != null) {
            json.put("experimentId", experimentId)
            json.put("variant", variant)
        }
        placement?.let { json.put("placement", it) }
        locale?.let { json.put("locale", it) }
    }

    companion object {
        val NONE = PurchaseContext()

        /** [paywallOffering] yalnız satın alma hazır paywall'dan başladıysa verilir. */
        fun of(pkg: Package, paywallOffering: Offering? = null, locale: String? = null): PurchaseContext {
            val paywall = paywallOffering?.paywall
            return PurchaseContext(
                offeringId = pkg.offeringIdentifier.takeIf { it.isNotEmpty() },
                packageId = pkg.identifier.takeIf { it.isNotEmpty() },
                paywallId = paywall?.id,
                paywallVersion = paywall?.version,
                experimentId = paywall?.experimentId,
                variant = paywall?.variant,
                placement = paywall?.placement,
                locale = locale?.takeIf { paywall != null },
            )
        }

        fun readFrom(json: JSONObject): PurchaseContext = PurchaseContext(
            offeringId = json.stringOrNull("offeringId"),
            packageId = json.stringOrNull("packageId"),
            paywallId = json.stringOrNull("paywallId"),
            paywallVersion = if (json.has("paywallVersion")) json.optInt("paywallVersion") else null,
            experimentId = json.stringOrNull("experimentId"),
            variant = json.stringOrNull("variant"),
            placement = json.stringOrNull("placement"),
            locale = json.stringOrNull("locale"),
        )
    }
}

/** `POST /sdk/v1/events` gövdesindeki satın alma denemesi olayı (sözleşme 3.6.1). */
internal data class PurchaseEvent(
    override val id: String,
    val type: PurchaseEventType,
    val appUserId: String,
    override val occurredAtMillis: Long,
    /** `google`, `amazon` ya da `test`. */
    val store: String,
    /** Mağaza ürün kimliği; geri yükleme olaylarında `null`. */
    val productId: String? = null,
    /** Yalnız başarısızlık olaylarında: 7.5'teki neden ya da sunucunun hata kodu. */
    val errorCode: String? = null,
    val storeCode: String? = null,
    val context: PurchaseContext = PurchaseContext.NONE,
) : QueuedEvent {
    override fun toJson(): JSONObject = JSONObject().apply {
        put("id", id)
        put("type", type.value)
        put("appUserId", appUserId)
        put("occurredAt", Iso8601.format(occurredAtMillis))
        put("store", store)
        if (!type.isRestore) productId?.let { put("productId", it) }
        if (type.isFailure) {
            put("errorCode", errorCode ?: MonaryoException.UNKNOWN_ERROR)
            storeCode?.let { put("storeCode", it) }
        }
        if (!type.isRestore) context.writeTo(this)
    }

    companion object {
        private val ERROR_CODE = Regex("^[a-z][a-z0-9_]{1,47}$")
        private const val MAX_PRODUCT_ID = 255
        private const val MAX_STORE_CODE = 80

        /** Olaydaki `errorCode`: mağaza hatasında 7.5'teki neden, aksi halde SDK ya da sunucu hata kodu. */
        fun errorCode(error: MonaryoException): String =
            (error.failureReason ?: error.code).takeIf(ERROR_CODE::matches) ?: MonaryoException.UNKNOWN_ERROR

        /** Sunucu en çok 80 yazdırılabilir ASCII karakter kabul eder; uymayan karakterler atılır. */
        fun storeCode(raw: String?): String? =
            raw?.filter { it in ' '..'~' }?.trim()?.take(MAX_STORE_CODE)?.takeIf { it.isNotEmpty() }

        fun productId(raw: String?): String? = raw?.take(MAX_PRODUCT_ID)?.takeIf { it.isNotEmpty() }

        fun fromJson(json: JSONObject): PurchaseEvent? {
            val typeName = json.stringOrNull("type")
            val type = PurchaseEventType.entries.firstOrNull { it.value == typeName } ?: return null
            return PurchaseEvent(
                id = json.stringOrNull("id") ?: return null,
                type = type,
                appUserId = json.stringOrNull("appUserId") ?: return null,
                occurredAtMillis = json.stringOrNull("occurredAt")?.let(Iso8601::parse)?.time ?: return null,
                store = json.stringOrNull("store") ?: return null,
                productId = json.stringOrNull("productId"),
                errorCode = json.stringOrNull("errorCode"),
                storeCode = json.stringOrNull("storeCode"),
                context = PurchaseContext.readFrom(json),
            )
        }
    }
}

/**
 * Sonucu henüz belli olmayan satın almaların bağlamını saklar: ödeme sonradan (uygulama kapalıyken bile) tamamlanınca
 * `purchase_completed` olayı aynı paket ve paywall bilgisiyle gönderilir (sözleşme 3.6.1).
 *
 * Anahtarda jetonun kendisi değil özeti tutulur; bu kayıt jetona ihtiyaç duymaz.
 */
internal class PendingPurchaseStore(
    private val store: KeyValueStore,
    private val clock: () -> Long,
    private val logger: Logger,
) {
    data class Entry(val key: String, val productId: String, val context: PurchaseContext, val createdAtMillis: Long)

    private val lock = Any()

    /** Aynı anahtarın kaydı varsa korunur: ilk kayıt satın almanın başladığı bağlamı taşır. */
    fun put(key: String, productId: String, context: PurchaseContext) = synchronized(lock) {
        val entries = load()
        if (entries.any { it.key == key }) return@synchronized
        save((entries + Entry(key, productId, context, clock())).takeLast(MAX_SIZE))
    }

    /** Kaydı siler ve döndürür; yoksa `null`. */
    fun take(key: String): Entry? = synchronized(lock) {
        val entries = load()
        val entry = entries.firstOrNull { it.key == key } ?: return@synchronized null
        save(entries - entry)
        entry
    }

    private fun load(): List<Entry> {
        val raw = store.getString(KEY) ?: return emptyList()
        val now = clock()
        return try {
            JSONArray(raw).objects().mapNotNull { json ->
                Entry(
                    key = json.stringOrNull("key") ?: return@mapNotNull null,
                    productId = json.stringOrNull("productId") ?: return@mapNotNull null,
                    context = PurchaseContext.readFrom(json),
                    createdAtMillis = json.optLong("createdAt"),
                )
            }.filter { now - it.createdAtMillis < MAX_AGE_MILLIS }
        } catch (e: JSONException) {
            logger.warn("Bozuk bekleyen satın alma listesi silindi.", e)
            store.remove(KEY)
            emptyList()
        }
    }

    private fun save(entries: List<Entry>) {
        if (entries.isEmpty()) {
            store.remove(KEY)
            return
        }
        val array = JSONArray()
        entries.forEach { entry ->
            array.put(
                JSONObject().apply {
                    put("key", entry.key)
                    put("productId", entry.productId)
                    put("createdAt", entry.createdAtMillis)
                    entry.context.writeTo(this)
                },
            )
        }
        store.putString(KEY, array.toString())
    }

    companion object {
        const val MAX_SIZE: Int = 20

        /** Play bekleyen ödemeyi en geç birkaç hafta içinde sonuçlandırır ya da iptal eder. */
        const val MAX_AGE_MILLIS: Long = 30L * 24 * 60 * 60 * 1000
        private const val KEY = "monaryo.purchases.pending"

        fun googleKey(purchaseToken: String): String = "google:" + sha256(purchaseToken)

        /** Amazon bekleyen satın almada makbuz vermez; eşleştirme SKU ile yapılır. */
        fun amazonKey(sku: String): String = "amazon:$sku"

        internal fun sha256(value: String): String =
            MessageDigest.getInstance("SHA-256").digest(value.toByteArray(Charsets.UTF_8)).joinToString("") { "%02x".format(it) }
    }
}

/**
 * Sunucunun kesin olarak reddettiği (4xx, geçici olmayan) Play jetonları. Play onaylanmamış satın almayı her taramada yeniden
 * verdiği için ret uygulama yeniden açıldığında da hatırlanır; jetonun kendisi değil özeti saklanır. Kayıt [MAX_AGE_MILLIS]
 * sonra düşer: o sürede Play onaylanmayan satın almayı zaten iade eder.
 */
internal class RejectedPurchaseStore(
    private val store: KeyValueStore,
    private val clock: () -> Long,
    private val logger: Logger,
) {
    private val lock = Any()

    fun add(purchaseToken: String) = synchronized(lock) {
        val hash = PendingPurchaseStore.sha256(purchaseToken)
        val entries = load().filterKeys { it != hash } + (hash to clock())
        save(entries.entries.sortedBy { it.value }.takeLast(MAX_SIZE).associate { it.key to it.value })
    }

    fun contains(purchaseToken: String): Boolean = synchronized(lock) {
        PendingPurchaseStore.sha256(purchaseToken) in load()
    }

    private fun load(): Map<String, Long> {
        val raw = store.getString(KEY) ?: return emptyMap()
        val now = clock()
        return try {
            val json = JSONObject(raw)
            json.keys().asSequence().associateWith { json.optLong(it) }.filterValues { now - it < MAX_AGE_MILLIS }
        } catch (e: JSONException) {
            logger.warn("Bozuk reddedilen satın alma listesi silindi.", e)
            store.remove(KEY)
            emptyMap()
        }
    }

    private fun save(entries: Map<String, Long>) {
        if (entries.isEmpty()) store.remove(KEY) else store.putString(KEY, JSONObject(entries).toString())
    }

    companion object {
        const val MAX_SIZE: Int = 100
        const val MAX_AGE_MILLIS: Long = 7L * 24 * 60 * 60 * 1000
        private const val KEY = "monaryo.purchases.rejected"
    }
}

/** Monaryo'ya bildirilemeyen satın alma; istek aynı gövdeyle yeniden gönderilebilsin diye bütün alanlarıyla saklanır. */
internal data class UnreportedPurchase(
    /** `google` ya da `amazon`. */
    val store: String,
    /** Satın almanın yapıldığı kimlik; kimlik sonradan değişse de bildirim bu aboneye yazılır. */
    val appUserId: String,
    /** Google satın alma jetonu ya da Amazon `receiptId`. */
    val token: String,
    /** Yalnız Google. */
    val productId: String? = null,
    /** Yalnız Google. */
    val isSubscription: Boolean = false,
    /** Yalnız Amazon. */
    val amazonUserId: String? = null,
    val presentedOfferingId: String? = null,
    val priceMicros: Long? = null,
    val currency: String? = null,
    val observerMode: Boolean = false,
    val createdAtMillis: Long = 0L,
) {
    val id: String get() = "$store:$token"

    fun toJson(): JSONObject = JSONObject().apply {
        put("store", store)
        put("appUserId", appUserId)
        put("token", token)
        productId?.let { put("productId", it) }
        put("isSubscription", isSubscription)
        amazonUserId?.let { put("amazonUserId", it) }
        presentedOfferingId?.let { put("presentedOfferingId", it) }
        priceMicros?.let { put("priceMicros", it) }
        currency?.let { put("currency", it) }
        put("observerMode", observerMode)
        put("createdAt", createdAtMillis)
    }

    fun toGoogleRequest(): GooglePurchaseRequest? {
        if (store != STORE_GOOGLE) return null
        return GooglePurchaseRequest(
            appUserId = appUserId,
            productId = productId ?: return null,
            purchaseToken = token,
            isSubscription = isSubscription,
            presentedOfferingId = presentedOfferingId,
            priceMicros = priceMicros,
            currency = currency,
            observerMode = observerMode,
        )
    }

    fun toAmazonRequest(): AmazonPurchaseRequest? {
        if (store != STORE_AMAZON) return null
        return AmazonPurchaseRequest(appUserId, token, amazonUserId ?: return null, presentedOfferingId, priceMicros, currency)
    }

    companion object {
        const val STORE_GOOGLE = "google"
        const val STORE_AMAZON = "amazon"

        fun of(request: GooglePurchaseRequest, now: Long) = UnreportedPurchase(
            store = STORE_GOOGLE,
            appUserId = request.appUserId,
            token = request.purchaseToken,
            productId = request.productId,
            isSubscription = request.isSubscription,
            presentedOfferingId = request.presentedOfferingId,
            priceMicros = request.priceMicros,
            currency = request.currency,
            observerMode = request.observerMode,
            createdAtMillis = now,
        )

        fun of(request: AmazonPurchaseRequest, now: Long) = UnreportedPurchase(
            store = STORE_AMAZON,
            appUserId = request.appUserId,
            token = request.receiptId,
            amazonUserId = request.amazonUserId,
            presentedOfferingId = request.presentedOfferingId,
            priceMicros = request.priceMicros,
            currency = request.currency,
            createdAtMillis = now,
        )

        fun fromJson(json: JSONObject): UnreportedPurchase? {
            return UnreportedPurchase(
                store = json.stringOrNull("store") ?: return null,
                appUserId = json.stringOrNull("appUserId") ?: return null,
                token = json.stringOrNull("token") ?: return null,
                productId = json.stringOrNull("productId"),
                isSubscription = json.optBoolean("isSubscription"),
                amazonUserId = json.stringOrNull("amazonUserId"),
                presentedOfferingId = json.stringOrNull("presentedOfferingId"),
                priceMicros = if (json.has("priceMicros")) json.optLong("priceMicros") else null,
                currency = json.stringOrNull("currency"),
                observerMode = json.optBoolean("observerMode"),
                createdAtMillis = json.optLong("createdAt"),
            )
        }
    }
}

/**
 * Ağ ya da sunucu sorunu yüzünden Monaryo'ya bildirilemeyen satın almaların kalıcı listesi. Gözlemci kipinde uygulama
 * satın almayı kendisi onayladığı için işlem mağazanın bekleyen listesinde kalmaz; bu liste olmadan bildirim kaybolurdu.
 *
 * En çok [MAX_SIZE] kayıt tutulur (taşarsa en eskiler düşer) ve [MAX_AGE_MILLIS] süresini aşan kayıtlar silinir.
 */
internal class UnreportedPurchaseStore(
    private val store: KeyValueStore,
    private val clock: () -> Long,
    private val logger: Logger,
) {
    private val lock = Any()

    /** Aynı satın almanın kaydı varsa ilk kayıt zamanı korunur; böylece yaşlanma her denemede sıfırlanmaz. */
    fun add(purchase: UnreportedPurchase) = synchronized(lock) {
        val entries = load()
        val existing = entries.firstOrNull { it.id == purchase.id }
        val entry = if (existing == null) purchase else purchase.copy(createdAtMillis = existing.createdAtMillis)
        val updated = entries.filterNot { it.id == purchase.id } + entry
        val overflow = updated.size - MAX_SIZE
        if (overflow > 0) logger.warn("Bildirilemeyen satın alma listesi dolu; en eski $overflow kayıt düşürüldü.")
        save(updated.takeLast(MAX_SIZE))
    }

    fun remove(id: String) = synchronized(lock) {
        val entries = load()
        if (entries.any { it.id == id }) save(entries.filterNot { it.id == id })
    }

    /** [from] kimliğiyle bekleyen bildirimleri [to] kimliğine çevirir (anonim kimlik gerçek kimliğe bağlandığında). */
    fun reassign(from: String, to: String) = synchronized(lock) {
        val entries = load()
        if (entries.any { it.appUserId == from }) save(entries.map { if (it.appUserId == from) it.copy(appUserId = to) else it })
    }

    /** Süresi dolmamış kayıtlar, en eskiden en yeniye. */
    fun all(): List<UnreportedPurchase> = synchronized(lock) {
        val entries = load()
        val now = clock()
        val alive = entries.filter { now - it.createdAtMillis < MAX_AGE_MILLIS }
        if (alive.size != entries.size) {
            logger.warn("${entries.size - alive.size} bildirilemeyen satın alma süresi dolduğu için silindi.")
            save(alive)
        }
        alive
    }

    private fun load(): List<UnreportedPurchase> {
        val raw = store.getString(KEY) ?: return emptyList()
        return try {
            JSONArray(raw).objects().mapNotNull(UnreportedPurchase::fromJson)
        } catch (e: JSONException) {
            logger.warn("Bozuk bildirilemeyen satın alma listesi silindi.", e)
            store.remove(KEY)
            emptyList()
        }
    }

    private fun save(entries: List<UnreportedPurchase>) {
        if (entries.isEmpty()) {
            store.remove(KEY)
            return
        }
        val array = JSONArray()
        entries.forEach { array.put(it.toJson()) }
        store.putString(KEY, array.toString())
    }

    companion object {
        const val MAX_SIZE: Int = 50

        /** Sunucu bu süreden eski bir jetonu mağazada büyük olasılıkla doğrulayamaz. */
        const val MAX_AGE_MILLIS: Long = 30L * 24 * 60 * 60 * 1000
        private const val KEY = "monaryo.purchases.unreported"
    }
}
