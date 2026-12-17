package com.monaryo.kmp.internal

import com.monaryo.kmp.cinterop.monaryo_kmp_invoke
import com.monaryo.kmp.cinterop.monaryo_kmp_set_callbacks
import com.monaryo.kmp.cinterop.monaryo_kmp_set_flow_notifications_callback
import com.monaryo.kmp.cinterop.monaryo_kmp_set_purchase_intent_callback
import kotlinx.atomicfu.locks.SynchronizedObject
import kotlinx.atomicfu.locks.synchronized
import kotlinx.cinterop.ByteVar
import kotlinx.cinterop.CPointer
import kotlinx.cinterop.ExperimentalForeignApi
import kotlinx.cinterop.staticCFunction
import kotlinx.cinterop.toKString

internal actual fun platformNativeBridge(): NativeBridge = IosNativeBridge

/**
 * Ortak kod ile MonaryoSwift (StoreKit 2) arasındaki köprü. Çağrılar cinterop ile MonaryoKMPBridge Swift paketinin
 * `@_cdecl` C arayüzüne (`monaryo_kmp_invoke`) gider; sonuçlar C geri çağrılarıyla döner. Simgeler tüketici
 * uygulamanın bağlama aşamasında Swift paketinden gelir.
 */
@OptIn(ExperimentalForeignApi::class)
internal object IosNativeBridge : NativeBridge {
    private val lock = SynchronizedObject()
    private var onResult: ((Int, Boolean, String) -> Unit)? = null
    private var onCustomerInfo: ((String) -> Unit)? = null
    private var onFlowNotifications: ((String) -> Unit)? = null
    private var onPurchaseIntent: ((String) -> Unit)? = null

    override val platformName: String = "ios"

    override fun setHandlers(onResult: (requestId: Int, success: Boolean, json: String) -> Unit, onCustomerInfo: (json: String) -> Unit) {
        synchronized(lock) {
            this.onResult = onResult
            this.onCustomerInfo = onCustomerInfo
        }
        // C geri çağrıları durum yakalayamaz; bu tekil nesne üzerinden iletilir. Yeniden kayıt zararsızdır.
        monaryo_kmp_set_callbacks(
            staticCFunction { requestId: Int, success: Int, json: CPointer<ByteVar>? ->
                IosNativeBridge.deliverResult(requestId, success != 0, json?.toKString() ?: "null")
            },
            staticCFunction { json: CPointer<ByteVar>? ->
                IosNativeBridge.deliverCustomerInfo(json?.toKString() ?: "")
            },
        )
    }

    override fun setFlowNotificationsHandler(handler: ((requestId: String) -> Unit)?) {
        synchronized(lock) { onFlowNotifications = handler }
        if (handler == null) {
            // Kayıt kalkınca Swift tarafı izni beklemez; akış hemen sürer.
            monaryo_kmp_set_flow_notifications_callback(null)
        } else {
            monaryo_kmp_set_flow_notifications_callback(
                staticCFunction { requestId: CPointer<ByteVar>? ->
                    IosNativeBridge.deliverFlowNotifications(requestId?.toKString() ?: "")
                },
            )
        }
    }

    override fun setPurchaseIntentHandler(handler: ((json: String) -> Unit)?) {
        synchronized(lock) { onPurchaseIntent = handler }
        if (handler == null) {
            monaryo_kmp_set_purchase_intent_callback(null)
        } else {
            monaryo_kmp_set_purchase_intent_callback(
                staticCFunction { json: CPointer<ByteVar>? ->
                    IosNativeBridge.deliverPurchaseIntent(json?.toKString() ?: "")
                },
            )
        }
    }

    override fun invoke(requestId: Int, method: String, argsJson: String) {
        // Metinler çağrı süresince geçerli C metnine çevrilir; Swift tarafı hemen kopyalar.
        monaryo_kmp_invoke(requestId, method, argsJson)
    }

    private fun deliverResult(requestId: Int, success: Boolean, json: String) {
        synchronized(lock) { onResult }?.invoke(requestId, success, json)
    }

    private fun deliverFlowNotifications(requestId: String) {
        synchronized(lock) { onFlowNotifications }?.invoke(requestId)
    }

    private fun deliverPurchaseIntent(json: String) {
        synchronized(lock) { onPurchaseIntent }?.invoke(json)
    }

    private fun deliverCustomerInfo(json: String) {
        synchronized(lock) { onCustomerInfo }?.invoke(json)
    }
}
