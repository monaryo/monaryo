package com.monaryo.internal

import com.monaryo.MonaryoException
import com.monaryo.PaywallEventType
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.UUID

/** `POST /sdk/v1/events` kuyruğundaki olay: [PaywallEvent], [FlowEvent], [PurchaseEvent] ya da [CustomerCenterEvent]. */
internal sealed interface QueuedEvent {
    val id: String
    val occurredAtMillis: Long

    fun toJson(): JSONObject

    companion object {
        /** Saklanan olayı çözer; tanınmayan tür ya da eksik alan `null` verir. */
        fun fromJson(json: JSONObject): QueuedEvent? =
            PaywallEvent.fromJson(json) ?: FlowEvent.fromJson(json) ?: PurchaseEvent.fromJson(json) ?: CustomerCenterEvent.fromJson(json)
    }
}

/** `POST /sdk/v1/events` gövdesindeki paywall olayı. [id] istemcide üretilen UUID v4'tür ve yeniden denemede değişmez. */
internal data class PaywallEvent(
    override val id: String,
    val type: PaywallEventType,
    val appUserId: String,
    override val occurredAtMillis: Long,
    val offeringId: String,
    val paywallId: String,
    val paywallVersion: Int? = null,
    val experimentId: String? = null,
    val variant: String? = null,
    val packageId: String? = null,
    val locale: String? = null,
    val placement: String? = null,
    /** Olay çıkış teklifi ekranından geliyorsa `true`. */
    val exitOffer: Boolean = false,
    /** Yalnız `paywall_survey_response` olayında: seçilen anket seçeneğinin kimliği. */
    val surveyOption: String? = null,
) : QueuedEvent {
    override fun toJson(): JSONObject = JSONObject().apply {
        put("id", id)
        put("type", type.value)
        put("appUserId", appUserId)
        put("occurredAt", Iso8601.format(occurredAtMillis))
        put("offeringId", offeringId)
        put("paywallId", paywallId)
        paywallVersion?.let { put("paywallVersion", it) }
        experimentId?.let { put("experimentId", it) }
        variant?.let { put("variant", it) }
        packageId?.let { put("packageId", it) }
        locale?.let { put("locale", it) }
        placement?.let { put("placement", it) }
        // Yalnız `true` iken yazılır: alanı tanımayan eski sunucu öteki olayları reddetmez.
        if (exitOffer) put("exitOffer", true)
        surveyOption?.let { put("surveyOption", it) }
    }

    companion object {
        fun newId(): String = UUID.randomUUID().toString()

        fun fromJson(json: JSONObject): PaywallEvent? {
            val type = PaywallEventType.fromValue(json.stringOrNull("type")) ?: return null
            val occurredAt = json.stringOrNull("occurredAt")?.let(Iso8601::parse) ?: return null
            return PaywallEvent(
                id = json.stringOrNull("id") ?: return null,
                type = type,
                appUserId = json.stringOrNull("appUserId") ?: return null,
                occurredAtMillis = occurredAt.time,
                offeringId = json.stringOrNull("offeringId") ?: return null,
                paywallId = json.stringOrNull("paywallId") ?: return null,
                paywallVersion = if (json.has("paywallVersion")) json.optInt("paywallVersion") else null,
                experimentId = json.stringOrNull("experimentId"),
                variant = json.stringOrNull("variant"),
                packageId = json.stringOrNull("packageId"),
                locale = json.stringOrNull("locale"),
                placement = json.stringOrNull("placement"),
                exitOffer = json.optBoolean("exitOffer", false),
                surveyOption = json.stringOrNull("surveyOption"),
            )
        }
    }
}

/** Gönderilmeyi bekleyen olayların kalıcı kuyruğu (en çok [MAX_SIZE]; taşarsa en eskiler düşer). */
internal class EventQueue(private val store: KeyValueStore, private val logger: Logger) {
    private val lock = Any()

    fun add(event: QueuedEvent) = synchronized(lock) {
        val events = load().toMutableList()
        events += event
        val overflow = events.size - MAX_SIZE
        if (overflow > 0) {
            logger.warn("Olay kuyruğu dolu; en eski $overflow olay düşürüldü.")
            repeat(overflow) { events.removeAt(0) }
        }
        save(events)
    }

    fun peek(limit: Int): List<QueuedEvent> = synchronized(lock) { load().take(limit) }

    fun remove(ids: Set<String>) = synchronized(lock) {
        if (ids.isEmpty()) return@synchronized
        save(load().filterNot { it.id in ids })
    }

    fun all(): List<QueuedEvent> = synchronized(lock) { load() }

    private fun load(): List<QueuedEvent> {
        val raw = store.getString(KEY_QUEUE) ?: return emptyList()
        return try {
            JSONArray(raw).objects().mapNotNull(QueuedEvent::fromJson)
        } catch (e: JSONException) {
            logger.warn("Bozuk olay kuyruğu silindi.", e)
            store.remove(KEY_QUEUE)
            emptyList()
        }
    }

    private fun save(events: List<QueuedEvent>) {
        if (events.isEmpty()) {
            store.remove(KEY_QUEUE)
            return
        }
        val array = JSONArray()
        events.forEach { array.put(it.toJson()) }
        store.putString(KEY_QUEUE, array.toString())
    }

    companion object {
        /** Sözleşme 3.6: cihazda en çok 100 olay. */
        const val MAX_SIZE: Int = 100
        private const val KEY_QUEUE = "monaryo.events.queue"
    }
}

/**
 * Olayları kuyruktan sırayla gönderir: başarıda siler, kalıcı istemci hatasında (4xx, 429 hariç) düşürür,
 * geçici hatada (ağ, 429, 5xx) kuyrukta bırakıp aynı `id` ile sonra yeniden dener.
 */
internal class EventDispatcher(
    private val api: MonaryoApi,
    private val queue: EventQueue,
    private val clock: () -> Long,
    private val logger: Logger,
) {
    private val mutex = Mutex()

    suspend fun flush() {
        // Aynı anda tek gönderim; diğer çağrılar mevcut gönderimin bitmesini bekleyip kalanları gönderir.
        mutex.withLock {
            while (true) {
                val batch = queue.peek(BATCH_SIZE)
                if (batch.isEmpty()) return
                val now = clock()
                // Sunucu 30 günden eski ya da 5 dakikadan fazla gelecekteki olayı reddeder; bunlar hiç gönderilmez.
                val (valid, stale) = batch.partition { it.occurredAtMillis in (now - MAX_AGE_MILLIS)..(now + MAX_FUTURE_MILLIS) }
                if (stale.isNotEmpty()) {
                    logger.debug("${stale.size} geçersiz zamanlı olay düşürüldü.")
                    queue.remove(stale.map { it.id }.toSet())
                }
                if (valid.isEmpty()) continue
                try {
                    api.postEvents(valid)
                    queue.remove(valid.map { it.id }.toSet())
                } catch (e: CancellationException) {
                    throw e
                } catch (e: MonaryoException) {
                    if (e.isTransient) {
                        logger.debug("Olaylar gönderilemedi (${e.code}); sonra yeniden denenecek.")
                        return
                    }
                    logger.warn("Olaylar sunucu tarafından reddedildi (${e.code}); düşürüldü.", e)
                    queue.remove(valid.map { it.id }.toSet())
                }
            }
        }
    }

    companion object {
        /** Sözleşme 3.6: istek başına en çok 50 olay. */
        const val BATCH_SIZE: Int = 50
        const val MAX_AGE_MILLIS: Long = 30L * 24 * 60 * 60 * 1000
        const val MAX_FUTURE_MILLIS: Long = 5L * 60 * 1000
    }
}

/** ISO 8601 UTC biçimleyici (`2026-12-12T09:30:00Z`). */
internal fun Iso8601.format(millis: Long): String {
    val formatter = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US)
    formatter.timeZone = TimeZone.getTimeZone("UTC")
    return formatter.format(Date(millis))
}
