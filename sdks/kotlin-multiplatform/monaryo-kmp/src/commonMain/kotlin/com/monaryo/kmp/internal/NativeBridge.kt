package com.monaryo.kmp.internal

import com.monaryo.kmp.MonaryoErrorCode
import com.monaryo.kmp.MonaryoException
import kotlinx.atomicfu.locks.SynchronizedObject
import kotlinx.atomicfu.locks.synchronized
import kotlinx.coroutines.CompletableDeferred
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject

/**
 * Yerel SDK'ya (iOS: MonaryoSwift, Android: com.monaryo) giden tek yönlü çağrı kanalı. Protokol Unity, React Native
 * ve Capacitor sarmalayıcılarıyla aynıdır: her çağrı `(requestId, method, argsJson)` olarak gider; sonuç aynı
 * `requestId` ile `onResult(requestId, success, json)` olarak döner. Başarılı yük `{"value": metin | bool | null}`,
 * hata yükü `{code, message, status, traceId, detail, fields, failureReason, storeCode}` biçimindedir. `CustomerInfo` değişiklikleri
 * `onCustomerInfo(json)` ile ayrıca bildirilir. HTTP ve mağaza işlemlerini (X-Monaryo-SDK başlığı dahil) yerel
 * SDK yapar.
 */
internal interface NativeBridge {
    /** `ios` ya da `android`; platforma özgü öznitelik anahtarlarını seçer. */
    val platformName: String

    /** Geri çağrıları kaydeder; herhangi bir iş parçacığından çağrılabilirler. Yeni kayıt öncekinin yerini alır. */
    fun setHandlers(onResult: (requestId: Int, success: Boolean, json: String) -> Unit, onCustomerInfo: (json: String) -> Unit)

    /**
     * Açık akışın (`presentFlow`) bildirim izni isteklerini alacak geri çağrıyı kaydeder. Yerel köprü her istekte
     * bir istek kimliği verir; yanıt `resolveFlowNotifications` çağrısıyla (`requestId`, `granted`) döner. `null`
     * kaydı kaldırır.
     */
    fun setFlowNotificationsHandler(handler: ((requestId: String) -> Unit)?)

    /**
     * App Store'dan başlatılan satın almaları (iOS `PurchaseIntent`) alacak geri çağrıyı kaydeder. Yerel köprü, yapılandırma
     * `handlesPurchaseIntents` ile yapıldıysa niyeti saklar, satın almayı erteler ve `{productIdentifier,
     * winBackOfferIdentifier}` JSON'uyla bildirir; satın alma `purchaseIntent` çağrısıyla (`productIdentifier`) başlatılır.
     * `null` kaydı kaldırır. Android'de hiç çağrılmaz.
     */
    fun setPurchaseIntentHandler(handler: ((json: String) -> Unit)?)

    /** Çağrıyı başlatır; sonuç geri çağrıyla döner. */
    fun invoke(requestId: Int, method: String, argsJson: String)
}

/** Bu platformun köprü gerçeklemesi. */
internal expect fun platformNativeBridge(): NativeBridge

/**
 * [NativeBridge] protokolünü askıya alınan çağrılara çevirir: bekleyen çağrıları `requestId` ile eşler, yükleri
 * çözer ve hata yüklerini [MonaryoException]'a dönüştürür.
 */
internal class BridgeChannel(private val bridge: NativeBridge, onCustomerInfo: (String) -> Unit) {
    private val lock = SynchronizedObject()
    private val pending = HashMap<Int, CompletableDeferred<JsonElement>>()
    private var nextRequestId = 0

    val platformName: String get() = bridge.platformName

    /** Bekleyen çağrı sayısı (testler için). */
    val pendingCount: Int get() = synchronized(lock) { pending.size }

    init {
        bridge.setHandlers(::handleResult) { json -> if (json.isNotEmpty()) onCustomerInfo(json) }
    }

    /** Açık akışın bildirim izni isteklerini [handler]'a yönlendirir; `null` yönlendirmeyi kaldırır. */
    fun setFlowNotificationsHandler(handler: ((requestId: String) -> Unit)?) {
        bridge.setFlowNotificationsHandler(handler)
    }

    /** App Store'dan başlatılan satın alma bildirimlerini [handler]'a yönlendirir; `null` yönlendirmeyi kaldırır. */
    fun setPurchaseIntentHandler(handler: ((json: String) -> Unit)?) {
        bridge.setPurchaseIntentHandler(handler)
    }

    /**
     * Sonucu beklenmeyen bir çağrı gönderir (günlük düzeyi, uygulama içi iletiler). Bekleyen çağrılarla çakışmayan
     * [NO_REPLY_REQUEST_ID] kimliği kullanılır; dönen sonuç ve köprü hatası yok sayılır, çağıran hiçbir zaman hata görmez.
     */
    fun post(method: String, args: JsonObject = JsonObject(emptyMap())) {
        try {
            bridge.invoke(NO_REPLY_REQUEST_ID, method, args.toString())
        } catch (_: Throwable) {
            // Yerel köprü yoksa aynı sorun ilk askıya alınan çağrıda `native_module_unavailable` olarak görünür.
        }
    }

    /** Yöntemi çağırır ve `{"value": …}` yükündeki değeri döndürür (`null` değer [JsonNull]). */
    suspend fun call(method: String, args: JsonObject = JsonObject(emptyMap())): JsonElement {
        val completion = CompletableDeferred<JsonElement>()
        val requestId = synchronized(lock) {
            nextRequestId += 1
            pending[nextRequestId] = completion
            nextRequestId
        }
        try {
            try {
                bridge.invoke(requestId, method, args.toString())
            } catch (error: MonaryoException) {
                throw error
            } catch (error: Throwable) {
                throw MonaryoException(
                    MonaryoErrorCode.NATIVE_MODULE_UNAVAILABLE,
                    "Monaryo: yerel köprü çağrılamadı. iOS'ta MonaryoKMPBridge paketi uygulamaya eklendi mi?",
                    cause = error,
                )
            }
            return completion.await()
        } finally {
            // Bekleyen eşyordam iptal edilirse kayıt sızmaz; geç gelen sonuç yok sayılır.
            synchronized(lock) { pending.remove(requestId) }
        }
    }

    /** Yerel çağrının sonucunu bekleyen eşyordama iletir. Bilinmeyen kimlik yok sayılır. */
    private fun handleResult(requestId: Int, success: Boolean, json: String) {
        val completion = synchronized(lock) { pending.remove(requestId) } ?: return
        val payload = try {
            Json.parseToJsonElement(json) as? JsonObject
        } catch (error: SerializationException) {
            completion.completeExceptionally(
                MonaryoException(MonaryoErrorCode.UNEXPECTED_RESPONSE, "Monaryo: köprü yanıtı çözülemedi.", cause = error),
            )
            return
        }
        when {
            payload == null -> completion.completeExceptionally(
                MonaryoException(MonaryoErrorCode.UNEXPECTED_RESPONSE, "Monaryo: köprü yanıtı JSON nesnesi değil."),
            )
            success -> completion.complete(payload["value"] ?: JsonNull)
            else -> completion.completeExceptionally(ModelParser.exceptionFromPayload(payload))
        }
    }

    private companion object {
        /** Bekleyen çağrı kimlikleri 1'den başlar; bu kimliğin sonucu hiçbir zaman beklenmez. */
        const val NO_REPLY_REQUEST_ID = 0
    }
}
