@file:OptIn(InternalMonaryoApi::class)

package com.monaryo.flutter.amazon

import android.content.Context
import com.monaryo.amazon.AmazonBillingClient
import com.monaryo.amazon.AmazonBillingClientFactory
import com.monaryo.amazon.AmazonBillingException
import com.monaryo.amazon.AmazonPrice
import com.monaryo.amazon.AmazonProductType
import com.monaryo.amazon.AmazonPurchaseOutcome
import com.monaryo.amazon.AmazonPurchases
import com.monaryo.amazon.InternalMonaryoApi
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch

/**
 * Dart katmanı (`AmazonAppstore`) ile Amazon Appstore SDK'sı arasındaki ince köprü: doğrulama, teslim sırası ve abone
 * bilgisi Dart SDK'sında kalır. Amazon dinleyicisi ilk çağrıda kurulur; gözlemci kipinde Dart katmanı hiç çağırmadığından
 * uygulamanın kendi dinleyicisi etkilenmez.
 */
class MonaryoAmazonPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var channel: MethodChannel
    private lateinit var context: Context
    private var scope: CoroutineScope? = null
    private var client: AmazonBillingClient? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
        channel = MethodChannel(binding.binaryMessenger, CHANNEL).also { it.setMethodCallHandler(this) }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        scope?.cancel()
        scope = null
        client = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getProducts" -> run(result) { products(it, call.argument<List<String>>("skus").orEmpty().toSet()) }
            "purchase" -> run(result) { outcome(it.purchase(call.sku())) }
            "modifySubscription" -> run(result) {
                outcome(it.modifySubscription(call.sku(), call.argument<Boolean>("immediate") ?: true))
            }
            "getPurchases" -> run(result) { purchases(it.getPurchases(call.argument<Boolean>("all") ?: false)) }
            "notifyFulfilled" -> run(result) {
                it.notifyFulfilled(requireNotNull(call.argument<String>("receiptId")) { "receiptId zorunludur." })
                null
            }
            else -> result.notImplemented()
        }
    }

    private fun MethodCall.sku(): String = requireNotNull(argument<String>("sku")) { "sku zorunludur." }

    private fun run(result: MethodChannel.Result, block: suspend (AmazonBillingClient) -> Any?) {
        val active = scope ?: return result.error("store", "Flutter motoru kapatıldı.", null)
        active.launch {
            try {
                result.success(block(requireClient()))
            } catch (e: CancellationException) {
                throw e
            } catch (e: PurchaseFailed) {
                result.error(e.reason, null, null)
            } catch (e: ModuleMissing) {
                result.error("module_missing", e.message, null)
            } catch (e: AmazonBillingException) {
                result.error(if (e.notSupported) "not_supported" else "store", e.message, null)
            } catch (e: RuntimeException) {
                result.error("store", e.message ?: e.javaClass.simpleName, null)
            }
        }
    }

    private fun requireClient(): AmazonBillingClient = client ?: factory().create(context) {
        scope?.launch { channel.invokeMethod("unclaimedPurchases", null) }
    }.also { client = it }

    /** Uygulama yalnız `monaryoAmazon=true` iken derlenir; bu yüzden adıyla aranır. */
    private fun factory(): AmazonBillingClientFactory = try {
        Class.forName(AmazonBillingClientFactory.IMPLEMENTATION).getDeclaredConstructor().newInstance() as AmazonBillingClientFactory
    } catch (e: ReflectiveOperationException) {
        throw ModuleMissing(e)
    } catch (e: LinkageError) {
        throw ModuleMissing(e)
    }

    private suspend fun products(client: AmazonBillingClient, skus: Set<String>): List<Map<String, Any?>> {
        if (skus.isEmpty()) return emptyList()
        val products = client.getProducts(skus)
        // Amazon sayısal fiyat vermez; tutar, müşterinin pazarıyla birlikte metinden çıkarılır.
        val marketplace = client.getUser().marketplace
        return products.map { product ->
            val price = AmazonPrice.parse(product.formattedPrice, marketplace)
            mapOf(
                "sku" to product.sku,
                "title" to product.title,
                "description" to product.description,
                "price" to product.formattedPrice,
                "priceMicros" to price?.micros,
                "currency" to price?.currency,
                "subscriptionPeriod" to product.subscriptionPeriod,
                "freeTrialPeriod" to product.freeTrialPeriod,
            )
        }
    }

    private fun outcome(outcome: AmazonPurchaseOutcome): Map<String, Any?> = when (outcome) {
        is AmazonPurchaseOutcome.Completed -> purchases(outcome.purchases)
        is AmazonPurchaseOutcome.Failed -> throw PurchaseFailed(outcome.reason.name.lowercase())
    }

    private fun purchases(purchases: AmazonPurchases): Map<String, Any?> = mapOf(
        "userId" to purchases.user.userId,
        "receipts" to purchases.receipts.map {
            mapOf(
                "receiptId" to it.receiptId,
                "sku" to it.sku,
                "termSku" to it.termSku,
                "isSubscription" to (it.type == AmazonProductType.SUBSCRIPTION),
                "isCanceled" to it.isCanceled,
            )
        },
    )

    private class PurchaseFailed(val reason: String) : RuntimeException()

    private class ModuleMissing(cause: Throwable) : RuntimeException(
        "Amazon Appstore desteği derlenmemiş: android/gradle.properties dosyasına monaryoAmazon=true ekleyin.",
        cause,
    )

    private companion object {
        const val CHANNEL = "com.monaryo/amazon"
    }
}
