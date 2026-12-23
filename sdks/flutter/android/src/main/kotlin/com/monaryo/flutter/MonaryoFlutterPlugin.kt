package com.monaryo.flutter

import android.app.Activity
import android.content.Context
import android.os.Handler
import android.os.Looper
import com.android.billingclient.api.BillingClient
import com.android.billingclient.api.BillingClient.BillingResponseCode
import com.android.billingclient.api.BillingClientStateListener
import com.android.billingclient.api.BillingResult
import com.android.billingclient.api.InAppMessageParams
import com.android.billingclient.api.InAppMessageParams.InAppMessageCategoryId
import com.android.billingclient.api.InAppMessageResult
import com.android.billingclient.api.PendingPurchasesParams
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Monaryo Flutter SDK'sının Android katmanı.
 *
 * `com.monaryo.flutter/in_app_messages` kanalındaki `show` çağrısı Google Play'in işlemsel uygulama içi iletilerini
 * (ör. alınamayan ödeme) geçerli etkinlikte gösterir (sözleşme 7.2, "Mağaza iletileri"). Satın almalar
 * `in_app_purchase` eklentisinin bağlantısıyla yapılır; buradaki bağlantı yalnız iletiler içindir.
 */
class MonaryoFlutterPlugin : FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler {
    private var channel: MethodChannel? = null
    private var context: Context? = null
    private var activity: Activity? = null
    private var billing: BillingClient? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    /** Bağlantı kurulurken gelen çağrılar; bağlantı sonuçlanınca sırayla yanıtlanır. */
    private val waiting = mutableListOf<(BillingResult) -> Unit>()
    private var connecting = false

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, CHANNEL).also { it.setMethodCallHandler(this) }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
        billing?.endConnection()
        billing = null
        failWaiting(BillingResponseCode.SERVICE_DISCONNECTED, "Eklenti motordan ayrıldı.")
        context = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onDetachedFromActivityForConfigChanges() {
        activity = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onDetachedFromActivity() {
        activity = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "show" -> showInAppMessages(result)
            else -> result.notImplemented()
        }
    }

    private fun showInAppMessages(result: MethodChannel.Result) {
        if (activity == null) {
            result.error(
                PRESENTATION_UNAVAILABLE,
                "Google Play iletisi için etkin bir etkinlik (Activity) yok.",
                null,
            )
            return
        }
        withConnection { connection ->
            if (connection.responseCode != BillingResponseCode.OK) {
                result.error(
                    STORE_ERROR,
                    "Google Play Billing'e bağlanılamadı (${connection.responseCode}).",
                    connection.responseCode,
                )
                return@withConnection
            }
            // Bağlantı beklenirken etkinlik kapanmış ya da yenilenmiş olabilir.
            val current = activity
            val client = billing
            if (current == null || current.isFinishing || client == null) {
                result.error(
                    PRESENTATION_UNAVAILABLE,
                    "Google Play iletisi için etkin bir etkinlik (Activity) yok.",
                    null,
                )
                return@withConnection
            }
            val params = InAppMessageParams.newBuilder()
                .addInAppMessageCategoryToShow(InAppMessageCategoryId.TRANSACTIONAL)
                .build()
            var answered = false
            val launch = client.showInAppMessages(current, params) { message ->
                mainHandler.post {
                    if (answered) return@post
                    answered = true
                    result.success(
                        mapOf(
                            "subscriptionStatusUpdated" to
                                (message.responseCode == InAppMessageResult.InAppMessageResponseCode.SUBSCRIPTION_STATUS_UPDATED),
                            "purchaseToken" to message.purchaseToken?.takeIf { it.isNotBlank() },
                        ),
                    )
                }
            }
            // Play isteği kabul etmediyse dinleyici çağrılmayabilir; Dart çağrısı askıda kalmamalı.
            if (launch.responseCode != BillingResponseCode.OK) {
                mainHandler.post {
                    if (answered) return@post
                    answered = true
                    result.error(
                        STORE_ERROR,
                        "Google Play iletisi gösterilemedi (${launch.responseCode}): ${launch.debugMessage}",
                        launch.responseCode,
                    )
                }
            }
        }
    }

    /** Bağlantı hazırsa işlemi hemen, değilse bağlantı sonuçlanınca ana iş parçacığında çalıştırır. */
    private fun withConnection(block: (BillingResult) -> Unit) {
        val appContext = context ?: run {
            block(result(BillingResponseCode.SERVICE_DISCONNECTED, "Eklenti motora bağlı değil."))
            return
        }
        val client = billing ?: BillingClient.newBuilder(appContext)
            // Bu bağlantı satın alma başlatmaz; satın alma güncellemeleri `in_app_purchase` eklentisinde işlenir.
            .setListener { _, _ -> }
            .enablePendingPurchases(PendingPurchasesParams.newBuilder().enableOneTimeProducts().build())
            .build()
            .also { billing = it }
        if (client.isReady) {
            block(result(BillingResponseCode.OK, ""))
            return
        }
        waiting.add(block)
        if (connecting) return
        connecting = true
        client.startConnection(object : BillingClientStateListener {
            override fun onBillingSetupFinished(billingResult: BillingResult) {
                mainHandler.post {
                    connecting = false
                    val pending = waiting.toList()
                    waiting.clear()
                    pending.forEach { it(billingResult) }
                }
            }

            override fun onBillingServiceDisconnected() {
                // Bir sonraki çağrı yeniden bağlanır.
                mainHandler.post { connecting = false }
            }
        })
    }

    private fun failWaiting(code: Int, message: String) {
        val pending = waiting.toList()
        waiting.clear()
        connecting = false
        pending.forEach { it(result(code, message)) }
    }

    private fun result(code: Int, message: String): BillingResult =
        BillingResult.newBuilder().setResponseCode(code).setDebugMessage(message).build()

    private companion object {
        const val CHANNEL = "com.monaryo.flutter/in_app_messages"
        const val PRESENTATION_UNAVAILABLE = "presentation_unavailable"
        const val STORE_ERROR = "store_error"
    }
}
