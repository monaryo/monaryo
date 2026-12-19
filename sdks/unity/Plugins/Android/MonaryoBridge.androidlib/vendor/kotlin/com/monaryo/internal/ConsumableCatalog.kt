package com.monaryo.internal

import org.json.JSONException
import org.json.JSONObject

/**
 * Sunucunun bildirdiği Google Play tüketilebilir ürünleri (sözleşme 3.4.5) ve uygulamanın verdiği liste. Liste
 * `/offerings` yanıtından alınır ve cihazda saklanır; böylece açılışta yarım kalan satın alma da teklifler alınmadan tüketilir.
 */
internal class ConsumableCatalog(
    private val store: KeyValueStore,
    private val logger: Logger,
    private val configured: Set<String>,
) {
    @Volatile
    private var fromServer: Set<String>? = null

    /** İmzası doğrulanan ya da doğrulaması kapalı yanıtla çağrılır; yanıtta alan yoksa eski liste silinir. */
    fun save(offeringsJson: String) {
        val ids = try {
            JSONObject(offeringsJson).optJSONObject("consumableProducts")?.optJSONArray("google")?.let { list ->
                (0 until list.length()).mapNotNull { list.optString(it).takeIf(String::isNotBlank) }.toSet()
            }
        } catch (e: JSONException) {
            logger.warn("Tüketilebilir ürün listesi okunamadı.", e)
            return
        }
        if (ids.isNullOrEmpty()) {
            store.remove(KEY)
            fromServer = emptySet()
        } else {
            store.putString(KEY, ids.joinToString("\n"))
            fromServer = ids
        }
    }

    fun contains(productId: String): Boolean = productId in configured || productId in serverIds()

    private fun serverIds(): Set<String> = fromServer ?: (
        store.getString(KEY)?.split("\n")?.filter(String::isNotBlank)?.toSet() ?: emptySet()
        ).also { fromServer = it }

    private companion object {
        const val KEY = "monaryo.consumableProducts"
    }
}
