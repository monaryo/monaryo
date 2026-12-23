package com.monaryo.unity

import android.app.Activity
import android.util.Log
import com.monaryo.EntitlementVerificationMode
import com.monaryo.FlowNotificationCompletion
import com.monaryo.FlowOptions
import com.monaryo.FlowPresentationResult
import com.monaryo.LogLevel
import com.monaryo.Monaryo
import com.monaryo.MonaryoException
import com.monaryo.Offering
import com.monaryo.PresentationResult
import com.monaryo.Offerings
import com.monaryo.Package
import com.monaryo.Store
import com.monaryo.SubscriptionReplacementMode
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.launch
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

/**
 * Unity C# katmanı (Runtime/Unity/AndroidBridge.cs) ile com.monaryo (Play Billing 8) SDK'sı arasındaki köprü.
 *
 * Protokol iOS köprüsüyle aynıdır: C# her çağrıyı `invoke(activity, requestId, method, argsJson)` ile yapar,
 * sonuç [MonaryoUnityCallback.onResult] ile aynı `requestId` için döner. Bütün iş Kotlin SDK'sında yapılır;
 * bu nesne yalnız iletir, modelleri JSON'a çevirir ([BridgeJson]) ve hataları ayrıştırır ([BridgeErrors]).
 * Satın alma denemesi olaylarını (sözleşme 3.6.1) da Kotlin SDK'sı gönderir; köprü ayrıca olay üretmez.
 */
object MonaryoUnityBridge {
    // Monaryo'nun askıya alınan işlevleri ana iş parçacığı açısından güvenlidir (ağ IO'da, Billing akışı Main'de).
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    @Volatile
    private var callback: MonaryoUnityCallback? = null

    @Volatile
    private var monaryo: Monaryo? = null

    @Volatile
    private var offerings: Offerings? = null

    /** Yerleşimle okunan teklifler; geçerli teklif listesinin yerini almaz, yalnız paketlerin bulunması için tutulur. */
    @Volatile
    private var placementOfferings: Map<String, Offering> = emptyMap()

    private var observeJob: Job? = null

    /** Açık akışın, C#'taki geri çağrıdan yanıt bekleyen bildirim izni istekleri. */
    private val flowNotificationRequests = ConcurrentHashMap<String, FlowNotificationCompletion>()

    /** C# geri çağrı nesnesini kaydeder; `Monaryo.Configure` öncesinde bir kez çağrılır. */
    @JvmStatic
    fun setCallback(callback: MonaryoUnityCallback?) {
        this.callback = callback
    }

    /** Bir köprü çağrısını başlatır; sonuç geri çağrıyla döner. Hiçbir zaman istisna fırlatmaz. */
    @JvmStatic
    fun invoke(activity: Activity?, requestId: Int, method: String, argsJson: String) {
        val args = try {
            JSONObject(argsJson)
        } catch (e: JSONException) {
            fail(requestId, MonaryoException(MonaryoException.VALIDATION_FAILED, "Köprü argümanları JSON nesnesi değil.", cause = e))
            return
        }
        when (method) {
            "configure" -> configure(activity, requestId, args)
            "setLogLevel" -> {
                val level = LogLevel.fromValue(args.optStringOrNull("logLevel"))
                    ?: return fail(requestId, MonaryoException(MonaryoException.VALIDATION_FAILED, "logLevel geçersiz."))
                Monaryo.logLevel = level
                succeed(requestId, null)
            }
            "getAppUserId" -> run(requestId) { it.appUserId }
            "isAnonymous" -> run(requestId) { it.isAnonymous }
            "getCustomerInfo" -> run(requestId) {
                BridgeJson.customerInfo(it.getCustomerInfo(args.optBoolean("forceRefresh", false))).toString()
            }
            "getOfferings" -> run(requestId) { BridgeJson.offerings(loadOfferings(it, args.optStringOrNull("placement"))).toString() }
            "purchasePackage" -> purchase(activity, requestId, args, withOffer = false)
            "purchasePackageWithOffer" -> purchase(activity, requestId, args, withOffer = true)
            "purchaseOnWeb" -> withPackage(requestId, args) { instance, pkg ->
                val currentActivity = activity
                    ?: throw MonaryoException(MonaryoException.STORE_PROBLEM, "Web ödemesi için etkin bir Activity yok.")
                BridgeJson.customerInfo(instance.purchaseOnWeb(currentActivity, pkg, args.optStringOrNull("couponCode"))).toString()
            }
            "isWebPurchaseAvailable" -> withPackage(requestId, args) { instance, pkg -> instance.isWebPurchaseAvailable(pkg) }
            "changeSubscription" -> changeSubscription(activity, requestId, args)
            "recordPurchase" -> recordPurchase(requestId, args)
            "recordAmazonPurchase" -> recordAmazonPurchase(requestId, args)
            "getOffers" -> run(requestId) { BridgeJson.offers(it.getOffers(args.optStringOrNull("productId"))).toString() }
            "presentOfferCodeRedemption" -> redeemOfferCode(activity, requestId, args)
            "presentPaywall" -> presentPaywall(activity, requestId, args)
            "presentCustomerCenter" -> presentCustomerCenter(activity, requestId, args)
            "presentFlow" -> presentFlow(activity, requestId, args)
            "getFlow" -> {
                val flowId = args.optStringOrNull("flowId")
                    ?: return fail(requestId, MonaryoException(MonaryoException.VALIDATION_FAILED, "flowId zorunludur."))
                run(requestId) { instance ->
                    val flow = instance.getFlow(flowId)
                    JSONObject()
                        .put("id", flow.id)
                        .put("version", flow.version)
                        .put("document", JSONObject(flow.documentJson))
                        .toString()
                }
            }
            "resolveFlowNotifications" -> {
                val flowRequestId = args.optStringOrNull("requestId")
                    ?: return fail(requestId, MonaryoException(MonaryoException.VALIDATION_FAILED, "requestId zorunludur."))
                flowNotificationRequests.remove(flowRequestId)?.complete(args.optBoolean("granted", false))
                succeed(requestId, null)
            }
            // Play Billing'de geri yükleme kullanıcıya arayüz göstermez; sessiz eşitleme aynı akıştır. `syncWithAppStore`
            // yalnız iOS'ta anlamlıdır ve burada yok sayılır.
            "restorePurchases", "syncPurchases" -> run(requestId) { BridgeJson.customerInfo(it.restorePurchases()).toString() }
            "showInAppMessages" -> showInAppMessages(activity, requestId)
            // App Store iletilerini bekletmek yalnız iOS'ta vardır; C# katmanı bu çağrıyı Android'de zaten yapmaz.
            "deferStoreMessages" -> succeed(requestId, null)
            // App Store'dan başlatılan satın alma yalnız iOS'ta vardır; C# katmanı bu çağrıyı Android'de zaten yapmaz.
            "purchaseIntent" -> fail(
                requestId,
                MonaryoException(UNSUPPORTED_PLATFORM, "App Store'dan başlatılan satın alma yalnız iOS'ta vardır."),
            )
            "logIn" -> {
                val appUserId = args.optStringOrNull("appUserId")
                    ?: return fail(requestId, MonaryoException(MonaryoException.INVALID_APP_USER_ID, "appUserId zorunludur."))
                run(requestId) { BridgeJson.logInResult(it.logIn(appUserId)).toString() }
            }
            "logOut" -> run(requestId) { instance ->
                offerings = null
                placementOfferings = emptyMap()
                BridgeJson.customerInfo(instance.logOut()).toString()
            }
            "redeemWebPurchase" -> run(requestId) {
                BridgeJson.customerInfo(it.redeemWebPurchase(args.optStringOrNull("codeOrUrl").orEmpty())).toString()
            }
            "getWallet" -> run(requestId) { BridgeJson.wallet(it.getWallet()).toString() }
            "getWalletTransactions" -> run(requestId) { instance ->
                BridgeJson.walletTransactionPage(
                    instance.getWalletTransactions(
                        currency = args.optStringOrNull("currency"),
                        limit = if (args.isNull("limit")) null else args.getInt("limit"),
                        cursor = args.optStringOrNull("cursor"),
                    ),
                ).toString()
            }
            "spendCurrency" -> {
                val currency = args.optStringOrNull("currency")
                // Anahtar C# katmanında üretilir; hata durumunda oradan okunur.
                val idempotencyKey = args.optStringOrNull("idempotencyKey")
                if (currency == null || idempotencyKey == null || args.isNull("amount")) {
                    return fail(
                        requestId,
                        MonaryoException(MonaryoException.VALIDATION_FAILED, "currency, amount ve idempotencyKey zorunludur."),
                    )
                }
                run(requestId) { instance ->
                    BridgeJson.walletOperation(
                        instance.spendCurrency(currency, args.getLong("amount"), args.optStringOrNull("reference"), idempotencyKey),
                    ).toString()
                }
            }
            "setAttributes" -> {
                val json = args.optStringOrNull("attributesJson")
                    ?: return fail(requestId, MonaryoException(MonaryoException.VALIDATION_FAILED, "attributesJson zorunludur."))
                run(requestId) { BridgeJson.setAttributesResult(it.setAttributes(BridgeJson.attributes(json))).toString() }
            }
            "setPaywallVariables" -> {
                val json = args.optStringOrNull("variablesJson")
                    ?: return fail(requestId, MonaryoException(MonaryoException.VALIDATION_FAILED, "variablesJson zorunludur."))
                run(requestId) {
                    it.setPaywallVariables(BridgeJson.paywallVariables(json))
                    null
                }
            }
            else -> fail(requestId, MonaryoException(UNKNOWN_ERROR, "Bilinmeyen köprü yöntemi: $method"))
        }
    }

    private fun configure(activity: Activity?, requestId: Int, args: JSONObject) {
        try {
            val context = activity?.applicationContext
                ?: throw MonaryoException(CONFIGURATION_ERROR, "Yapılandırma için etkin bir Activity yok.")
            val apiKey = args.optStringOrNull("apiKey")
                ?: throw MonaryoException(CONFIGURATION_ERROR, "apiKey zorunludur.")
            val consumables = args.optJSONArray("consumableProductIds").strings().toSet()
            val verification = when (val mode = args.optStringOrNull("entitlementVerification") ?: "informational") {
                "disabled" -> EntitlementVerificationMode.DISABLED
                "informational" -> EntitlementVerificationMode.INFORMATIONAL
                "enforced" -> EntitlementVerificationMode.ENFORCED
                else -> throw MonaryoException(CONFIGURATION_ERROR, "entitlementVerification geçersiz: $mode")
            }
            // Günlük düzeyi yapılandırmadan önce uygulanır ki başlatma iletileri de seçilen düzeyle yazılsın.
            args.optStringOrNull("logLevel")?.let { value ->
                Monaryo.logLevel = LogLevel.fromValue(value)
                    ?: throw MonaryoException(CONFIGURATION_ERROR, "logLevel geçersiz: $value")
            }
            // Geçersiz baseUrl ya da gömülü imza anahtarı IllegalArgumentException fırlatır (BridgeErrors eşler).
            val instance = Monaryo.configure(
                context = context,
                apiKey = apiKey,
                appUserId = args.optStringOrNull("appUserId"),
                baseUrl = args.optStringOrNull("baseUrl"),
                consumableProductIds = consumables,
                entitlementVerification = verification,
                signingPublicKeys = args.optJSONArray("signingPublicKeys").strings(),
                useTestStore = args.optBoolean("useTestStore", false),
                observerMode = args.optBoolean("observerMode", false),
                store = if (args.optStringOrNull("androidStore") == Store.AMAZON.value) Store.AMAZON else Store.GOOGLE,
                offlinePurchaseAccess = args.opt("offlinePurchaseAccess") as? Boolean,
            )
            synchronized(this) {
                monaryo = instance
                offerings = null
                placementOfferings = emptyMap()
                observeJob?.cancel()
                observeJob = scope.launch {
                    instance.customerInfoFlow.filterNotNull().collect { info ->
                        callback?.onCustomerInfo(BridgeJson.customerInfo(info).toString())
                    }
                }
            }
            succeed(requestId, null)
        } catch (e: Throwable) {
            fail(requestId, e)
        }
    }

    /**
     * Play'in uygulama içi iletilerini etkin Activity üzerinde gösterir (`Monaryo.showInAppMessages`). Hiçbir zaman hata
     * döndürmez: yapılandırma ya da Activity yoksa hiçbir şey yapılmaz, Play'in sorunlarını SDK günlüğe yazar.
     */
    private fun showInAppMessages(activity: Activity?, requestId: Int) {
        val instance = monaryo
        if (instance != null && activity != null) {
            try {
                instance.showInAppMessages(activity)
            } catch (e: Exception) {
                // SDK çağrısı hata fırlatmaz; beklenmeyen bir durum da C# tarafına hata olarak taşınmaz, yalnız günlüğe yazılır.
                if (Monaryo.logLevel >= LogLevel.WARN) {
                    Log.w("Monaryo", "Uygulama içi iletiler gösterilemedi (${e.javaClass.simpleName}).")
                }
            }
        }
        succeed(requestId, null)
    }

    private fun purchase(activity: Activity?, requestId: Int, args: JSONObject, withOffer: Boolean) {
        val offeringIdentifier = args.optStringOrNull("offeringIdentifier")
        val packageIdentifier = args.optStringOrNull("packageIdentifier")
        if (offeringIdentifier == null || packageIdentifier == null) {
            fail(requestId, MonaryoException(MonaryoException.PRODUCT_NOT_AVAILABLE, "offeringIdentifier ve packageIdentifier zorunludur."))
            return
        }
        val offer = if (withOffer) {
            try {
                BridgeJson.offer(
                    args.optJSONObject("offer")
                        ?: throw MonaryoException(MonaryoException.VALIDATION_FAILED, "offer zorunludur."),
                )
            } catch (e: MonaryoException) {
                fail(requestId, e)
                return
            }
        } else {
            null
        }
        run(requestId) { instance ->
            val pkg = findPackage(instance, offeringIdentifier, packageIdentifier)
            val currentActivity = activity
                ?: throw MonaryoException(MonaryoException.STORE_PROBLEM, "Satın alma için etkin bir Activity yok.")
            val result = if (offer == null) instance.purchase(currentActivity, pkg) else instance.purchase(currentActivity, pkg, offer)
            BridgeJson.purchaseResult(result, pkg).toString()
        }
    }

    /** Paket kimliklerini doğrular, paketi yerel teklif listesinden bulur ve işlemi yürütür. */
    private fun withPackage(requestId: Int, args: JSONObject, operation: suspend (Monaryo, Package) -> Any?) {
        val offeringIdentifier = args.optStringOrNull("offeringIdentifier")
        val packageIdentifier = args.optStringOrNull("packageIdentifier")
        if (offeringIdentifier == null || packageIdentifier == null) {
            fail(requestId, MonaryoException(MonaryoException.PRODUCT_NOT_AVAILABLE, "offeringIdentifier ve packageIdentifier zorunludur."))
            return
        }
        run(requestId) { instance -> operation(instance, findPackage(instance, offeringIdentifier, packageIdentifier)) }
    }

    /** Teklifleri okur ve paketlerin sonradan bulunabilmesi için saklar. */
    private suspend fun loadOfferings(instance: Monaryo, placement: String? = null): Offerings {
        val result = instance.getOfferings(placement)
        if (placement == null) offerings = result else placementOfferings = placementOfferings + result.all
        return result
    }

    /** Paket C#'tan gelen ürün kimliğiyle değil, yerel teklif listesinden bulunur. */
    private suspend fun findPackage(instance: Monaryo, offeringIdentifier: String, packageIdentifier: String): Package =
        (offerings?.get(offeringIdentifier) ?: placementOfferings[offeringIdentifier])?.getPackage(packageIdentifier)
            ?: loadOfferings(instance)[offeringIdentifier]?.getPackage(packageIdentifier)
            ?: throw MonaryoException(
                MonaryoException.PRODUCT_NOT_AVAILABLE,
                "Paket bulunamadı: $offeringIdentifier/$packageIdentifier",
            )

    private fun changeSubscription(activity: Activity?, requestId: Int, args: JSONObject) {
        val offeringIdentifier = args.optStringOrNull("offeringIdentifier")
        val packageIdentifier = args.optStringOrNull("packageIdentifier")
        if (offeringIdentifier == null || packageIdentifier == null) {
            fail(
                requestId,
                MonaryoException(MonaryoException.PRODUCT_NOT_AVAILABLE, "offeringIdentifier ve packageIdentifier zorunludur."),
            )
            return
        }
        run(requestId) { instance ->
            val mode = SubscriptionReplacementMode.fromValue(args.optStringOrNull("replacementMode"))
            val pkg = findPackage(instance, offeringIdentifier, packageIdentifier)
            val currentActivity = activity
                ?: throw MonaryoException(MonaryoException.STORE_PROBLEM, "Satın alma için etkin bir Activity yok.")
            val result = instance.changeSubscription(currentActivity, pkg, mode, args.optStringOrNull("oldProductId"))
            BridgeJson.purchaseResult(result, pkg).toString()
        }
    }

    /** Gözlemci kipinde uygulamanın kendi satın almasını bildirir. */
    private fun recordPurchase(requestId: Int, args: JSONObject) {
        val productId = args.optStringOrNull("productId")
        val purchaseToken = args.optStringOrNull("purchaseToken")
        if (productId == null || purchaseToken == null) {
            fail(requestId, MonaryoException(MonaryoException.VALIDATION_FAILED, "Android'de recordPurchase productId ve purchaseToken ister."))
            return
        }
        run(requestId) { instance ->
            val info = instance.recordPurchase(
                productId = productId,
                purchaseToken = purchaseToken,
                isSubscription = if (args.isNull("isSubscription")) null else args.getBoolean("isSubscription"),
                presentedOfferingId = args.optStringOrNull("presentedOfferingId"),
            )
            BridgeJson.customerInfo(info).toString()
        }
    }

    /** Gözlemci kipinde uygulamanın Amazon satın almasını bildirir. */
    private fun recordAmazonPurchase(requestId: Int, args: JSONObject) {
        val receiptId = args.optStringOrNull("receiptId")
        val amazonUserId = args.optStringOrNull("amazonUserId")
        if (receiptId == null || amazonUserId == null) {
            fail(requestId, MonaryoException(MonaryoException.VALIDATION_FAILED, "recordAmazonPurchase receiptId ve amazonUserId ister."))
            return
        }
        run(requestId) { instance ->
            val info = instance.recordAmazonPurchase(
                receiptId = receiptId,
                amazonUserId = amazonUserId,
                priceMicros = if (args.isNull("priceMicros")) null else args.getLong("priceMicros"),
                currency = args.optStringOrNull("currency"),
                presentedOfferingId = args.optStringOrNull("presentedOfferingId"),
            )
            BridgeJson.customerInfo(info).toString()
        }
    }

    /** Teklif kodu adresini (Play kod kullanım sayfası) açar; teklif nesnesi zorunludur. */
    private fun redeemOfferCode(activity: Activity?, requestId: Int, args: JSONObject) {
        val instance = monaryo ?: return fail(requestId, MonaryoException(NOT_CONFIGURED, "Önce Monaryo.Configure çağrılmalıdır."))
        val currentActivity = activity
            ?: return fail(requestId, MonaryoException(PRESENTATION_UNAVAILABLE, "Teklif kodu için etkin bir Activity yok."))
        val offerJson = args.optJSONObject("offer")
            ?: return fail(
                requestId,
                MonaryoException(
                    PRESENTATION_UNAVAILABLE,
                    "Android'de sistem teklif kodu ekranı yok; GetOffersAsync ile alınan offer_code teklifini verin.",
                ),
            )
        currentActivity.runOnUiThread {
            try {
                instance.redeemOfferCode(currentActivity, BridgeJson.offer(offerJson))
                succeed(requestId, null)
            } catch (e: Throwable) {
                fail(requestId, e)
            }
        }
    }

    private fun presentPaywall(activity: Activity?, requestId: Int, args: JSONObject) {
        present(activity, requestId, customerCenter = false) { instance, currentActivity, listener ->
            val offeringIdentifier = args.optStringOrNull("offeringIdentifier")
            val placement = args.optStringOrNull("placement")
            if (offeringIdentifier == null && placement != null) {
                instance.presentPaywallForPlacement(currentActivity, placement, listener)
            } else if (offeringIdentifier == null) {
                instance.presentPaywall(currentActivity, null, listener)
            } else {
                // Belirli teklif için önce teklifler yüklenir; teklif yoksa sonuç `paywall_not_available` olur.
                scope.launch {
                    try {
                        val result = loadOfferings(instance, placement)
                        val offering = result[offeringIdentifier]
                            ?: throw MonaryoException(MonaryoException.PAYWALL_NOT_AVAILABLE, "Teklif bulunamadı: $offeringIdentifier")
                        currentActivity.runOnUiThread { instance.presentPaywall(currentActivity, offering, listener) }
                    } catch (e: CancellationException) {
                        fail(requestId, e)
                        throw e
                    } catch (e: Throwable) {
                        fail(requestId, e)
                    }
                }
            }
        }
    }

    private fun presentCustomerCenter(activity: Activity?, requestId: Int, args: JSONObject) {
        present(activity, requestId, customerCenter = true) { instance, currentActivity, listener ->
            instance.presentCustomerCenter(currentActivity, BridgeJson.customerCenterOptions(args.optJSONObject("options")), listener)
        }
    }

    /**
     * Karşılama akışını indirir ve tam ekran gösterir (`Monaryo.presentFlow`, sözleşme 7.4). Akış kapanınca
     * `{type: completed|dismissed, answers, lastScreenId}` döner; indirme ve gösterim hataları reddedilir, C# katmanı
     * bunları `FlowResultType.Error` yapar. `handlesNotifications` doğruysa bildirim izni C#'taki geri çağrıya
     * bırakılır; değilse akış hemen sürer.
     */
    private fun presentFlow(activity: Activity?, requestId: Int, args: JSONObject) {
        val flowId = args.optStringOrNull("flowId")
            ?: return fail(requestId, MonaryoException(MonaryoException.VALIDATION_FAILED, "flowId zorunludur."))
        val instance = monaryo ?: return fail(requestId, MonaryoException(NOT_CONFIGURED, "Önce Monaryo.Configure çağrılmalıdır."))
        val currentActivity = activity
            ?: return fail(requestId, MonaryoException(PRESENTATION_UNAVAILABLE, "Sunum için etkin bir Activity yok."))
        val options = if (args.optBoolean("handlesNotifications", false)) {
            FlowOptions(onRequestNotifications = { _, completion -> requestFlowNotifications(completion) })
        } else {
            FlowOptions()
        }
        currentActivity.runOnUiThread {
            try {
                instance.presentFlow(currentActivity, flowId, options) { result ->
                    // Akış izin beklenirken kapandıysa yanıtsız kalan istek bırakılır.
                    flowNotificationRequests.clear()
                    when (result) {
                        is FlowPresentationResult.Finished -> succeed(requestId, BridgeJson.flowResult(result.result).toString())
                        is FlowPresentationResult.Error -> fail(requestId, result.error)
                    }
                }
            } catch (e: Throwable) {
                fail(requestId, e)
            }
        }
    }

    /** Bildirim iznini C#'a sorar; yanıt `resolveFlowNotifications` ile gelir. Dinleyen yoksa akış hemen sürer. */
    private fun requestFlowNotifications(completion: FlowNotificationCompletion) {
        val listener = callback ?: return completion.complete(false)
        val flowRequestId = UUID.randomUUID().toString()
        flowNotificationRequests[flowRequestId] = completion
        listener.onFlowNotifications(flowRequestId)
    }

    /** Yerel modal sunumu ana iş parçacığında başlatır; sonuç kapandığında `{type, …}` JSON metni olarak döner. */
    private fun present(
        activity: Activity?,
        requestId: Int,
        customerCenter: Boolean,
        start: (Monaryo, Activity, (PresentationResult) -> Unit) -> Unit,
    ) {
        val instance = monaryo ?: return fail(requestId, MonaryoException(NOT_CONFIGURED, "Önce Monaryo.Configure çağrılmalıdır."))
        val currentActivity = activity
            ?: return fail(requestId, MonaryoException(PRESENTATION_UNAVAILABLE, "Sunum için etkin bir Activity yok."))
        val listener: (PresentationResult) -> Unit = { result ->
            succeed(requestId, BridgeJson.presentationResult(result, customerCenter).toString())
        }
        currentActivity.runOnUiThread {
            try {
                start(instance, currentActivity, listener)
            } catch (e: Throwable) {
                fail(requestId, e)
            }
        }
    }

    /** Yapılandırılmış örnekle işlemi eşyordamda çalıştırır ve sonucu `{ value }` olarak bildirir. */
    private fun run(requestId: Int, operation: suspend (Monaryo) -> Any?) {
        val instance = monaryo
        if (instance == null) {
            fail(requestId, MonaryoException(NOT_CONFIGURED, "Önce Monaryo.Configure çağrılmalıdır."))
            return
        }
        scope.launch {
            try {
                succeed(requestId, operation(instance))
            } catch (e: CancellationException) {
                fail(requestId, e)
                throw e
            } catch (e: Throwable) {
                fail(requestId, e)
            }
        }
    }

    private fun succeed(requestId: Int, value: Any?) {
        callback?.onResult(requestId, true, JSONObject().put("value", value ?: JSONObject.NULL).toString())
    }

    private fun fail(requestId: Int, error: Throwable) {
        callback?.onResult(requestId, false, BridgeErrors.describe(error).toJson().toString())
    }

    private fun JSONObject.optStringOrNull(key: String): String? =
        if (isNull(key)) null else optString(key).takeIf { has(key) }

    private fun JSONArray?.strings(): List<String> {
        if (this == null) return emptyList()
        return (0 until length()).mapNotNull { index -> optString(index).takeIf { !isNull(index) && it.isNotBlank() } }
    }

    private const val NOT_CONFIGURED = "not_configured"
    private const val CONFIGURATION_ERROR = "configuration_error"
    private const val UNKNOWN_ERROR = "unknown_error"
    private const val PRESENTATION_UNAVAILABLE = "presentation_unavailable"
    private const val UNSUPPORTED_PLATFORM = "unsupported_platform"
}
