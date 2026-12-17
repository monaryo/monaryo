@file:OptIn(InternalMonaryoApi::class)

package com.monaryo.internal

import android.app.Activity
import android.app.Application
import android.content.Context
import android.os.Bundle
import com.android.billingclient.api.ProductDetails
import com.android.billingclient.api.Purchase
import com.monaryo.MonaryoException
import com.monaryo.amazon.AmazonBillingClientFactory
import com.monaryo.amazon.InternalMonaryoApi
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emptyFlow

/** İsteğe bağlı Amazon modülünü bulur; çekirdek SDK'nın Amazon'a derleme bağımlılığı yoktur. */
internal object AmazonModule {
    fun load(className: String = AmazonBillingClientFactory.IMPLEMENTATION): AmazonBillingClientFactory = try {
        Class.forName(className).getDeclaredConstructor().newInstance() as AmazonBillingClientFactory
    } catch (e: ReflectiveOperationException) {
        throw missing(e)
    } catch (e: LinkageError) {
        throw missing(e)
    }

    private fun missing(cause: Throwable) = MonaryoException(
        MonaryoException.BILLING_UNAVAILABLE,
        "Amazon Appstore desteği uygulamaya eklenmemiş: com.monaryo:monaryo-android-amazon bağımlılığını " +
            "(React Native, Capacitor ve Unity'de monaryoAmazon ayarını) ekleyin.",
        cause = cause,
    )
}

/** Amazon kipinde Play Billing'in yerini tutar; Play istemcisi hiç kurulmaz. */
internal object NoPlayBilling : BillingGateway {
    override val purchaseUpdates: Flow<List<Purchase>> = emptyFlow()

    override suspend fun queryProductDetails(productIds: List<String>, type: ProductType): List<ProductDetails> = unavailable()

    override suspend fun launchPurchaseFlow(
        activity: Activity,
        productDetails: ProductDetails,
        offerToken: String?,
        obfuscatedAccountId: String?,
        replacement: SubscriptionReplacement?,
    ): PurchaseFlowResult = unavailable()

    override suspend fun queryPurchases(type: ProductType): List<Purchase> = unavailable()

    override suspend fun consume(purchaseToken: String): Unit = unavailable()

    override suspend fun showInAppMessages(activity: Activity): InAppMessageResponse = unavailable()

    override fun endConnection() = Unit

    private fun unavailable(): Nothing =
        throw MonaryoException(MonaryoException.BILLING_UNAVAILABLE, "SDK Amazon Appstore ile yapılandırıldı; Play Billing kullanılmaz.")
}

/** Uygulama öne her geldiğinde [onResume] çağrılır. */
internal class ResumeObserver private constructor(
    private val application: Application,
    private val onResume: () -> Unit,
) : Application.ActivityLifecycleCallbacks {
    override fun onActivityResumed(activity: Activity) = onResume()
    override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) = Unit
    override fun onActivityStarted(activity: Activity) = Unit
    override fun onActivityPaused(activity: Activity) = Unit
    override fun onActivityStopped(activity: Activity) = Unit
    override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) = Unit
    override fun onActivityDestroyed(activity: Activity) = Unit

    fun stop() = application.unregisterActivityLifecycleCallbacks(this)

    companion object {
        /** Uygulama bağlamı [Application] değilse (sarmalanmış bağlam) `null`; bu durumda yalnız açılışta eşitlenir. */
        fun start(context: Context, onResume: () -> Unit): ResumeObserver? {
            val application = context.applicationContext as? Application ?: return null
            return ResumeObserver(application, onResume).also(application::registerActivityLifecycleCallbacks)
        }
    }
}
