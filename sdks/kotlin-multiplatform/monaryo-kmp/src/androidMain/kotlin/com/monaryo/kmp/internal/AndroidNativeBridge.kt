package com.monaryo.kmp.internal

import android.app.Activity
import com.monaryo.EntitlementVerificationMode
import com.monaryo.FlowNotificationCompletion
import com.monaryo.FlowOptions
import com.monaryo.FlowPresentationResult
import com.monaryo.LogLevel
import com.monaryo.Monaryo
import com.monaryo.Offering
import com.monaryo.Offerings
import com.monaryo.Package
import com.monaryo.PresentationResult
import com.monaryo.Store
import com.monaryo.SubscriptionReplacementMode
import com.monaryo.kmp.internal.BridgeJson.boolean
import com.monaryo.kmp.internal.BridgeJson.long
import com.monaryo.kmp.internal.BridgeJson.string
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.launch
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.put
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import com.monaryo.MonaryoException as NativeMonaryoException

internal actual fun platformNativeBridge(): NativeBridge = AndroidNativeBridge

/**
 * Ortak kod ile com.monaryo (Play Billing) SDK'sı arasındaki köprü. Protokol iOS köprüsüyle (ve Unity
 * sarmalayıcısıyla) aynıdır; bütün iş yerel SDK'da yapılır, bu nesne yalnız iletir, modelleri JSON'a çevirir
 * ([BridgeJson]) ve hataları ayrıştırır ([BridgeErrors]). Uygulama bağlamı ve etkin `Activity` [AndroidRuntime]'dan
 * gelir.
 */
internal object AndroidNativeBridge : NativeBridge {
    // Yerel SDK'nın askıya alınan işlevleri ana iş parçacığı açısından güvenlidir (ağ IO'da, Billing akışı Main'de).
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    @Volatile
    private var onResult: ((Int, Boolean, String) -> Unit)? = null

    @Volatile
    private var onCustomerInfo: ((String) -> Unit)? = null

    @Volatile
    private var monaryo: Monaryo? = null

    @Volatile
    private var offerings: Offerings? = null

    /** Yerleşimle okunan teklifler; geçerli teklif listesinin yerini almaz, yalnız paketlerin bulunması için tutulur. */
    @Volatile
    private var placementOfferings: Map<String, Offering> = emptyMap()

    private var observeJob: Job? = null

    @Volatile
    private var onFlowNotifications: ((String) -> Unit)? = null

    /** Açık akışın, ortak koddaki geri çağrıdan yanıt bekleyen bildirim izni istekleri. */
    private val flowNotificationRequests = ConcurrentHashMap<String, FlowNotificationCompletion>()

    override val platformName: String = "android"

    override fun setHandlers(onResult: (requestId: Int, success: Boolean, json: String) -> Unit, onCustomerInfo: (json: String) -> Unit) {
        this.onResult = onResult
        this.onCustomerInfo = onCustomerInfo
    }

    override fun setFlowNotificationsHandler(handler: ((requestId: String) -> Unit)?) {
        onFlowNotifications = handler
    }

    /** App Store'dan başlatılan satın alma yalnız iOS'ta vardır; Android'de bildirim üretilmez. */
    override fun setPurchaseIntentHandler(handler: ((json: String) -> Unit)?) = Unit

    /** Bir köprü çağrısını başlatır; sonuç geri çağrıyla döner. Hiçbir zaman istisna fırlatmaz. */
    override fun invoke(requestId: Int, method: String, argsJson: String) {
        val args = try {
            Json.parseToJsonElement(argsJson) as? JsonObject
        } catch (_: SerializationException) {
            null
        } ?: return fail(requestId, BridgeFailure(BridgeErrors.VALIDATION_FAILED, "Köprü argümanları JSON nesnesi değil."))
        when (method) {
            "configure" -> configure(requestId, args)
            "setLogLevel" -> {
                // Yapılandırmadan bağımsızdır: düzey yerel SDK'da süreç genelinde tutulur.
                val level = LogLevel.fromValue(args.string("level"))
                    ?: return fail(requestId, BridgeFailure(BridgeErrors.VALIDATION_FAILED, "level geçersiz: ${args.string("level")}"))
                Monaryo.logLevel = level
                succeed(requestId, JsonNull)
            }
            "showInAppMessages" -> showInAppMessages(requestId)
            "getAppUserId" -> run(requestId) { JsonPrimitive(it.appUserId) }
            "isAnonymous" -> run(requestId) { JsonPrimitive(it.isAnonymous) }
            "getCustomerInfo" -> run(requestId) { text(BridgeJson.customerInfo(it.getCustomerInfo(args.boolean("forceRefresh")))) }
            "getOfferings" -> run(requestId) { text(BridgeJson.offerings(loadOfferings(it, args.string("placement")))) }
            "purchasePackage" -> purchase(requestId, args, withOffer = false)
            "purchasePackageWithOffer" -> purchase(requestId, args, withOffer = true)
            "changeSubscription" -> changeSubscription(requestId, args)
            "recordPurchase" -> recordPurchase(requestId, args)
            "recordAmazonPurchase" -> recordAmazonPurchase(requestId, args)
            "getOffers" -> run(requestId) { text(BridgeJson.offers(it.getOffers(args.string("productId")))) }
            "presentOfferCodeRedemption" -> redeemOfferCode(requestId, args)
            "setPaywallVariables" -> run(requestId) { instance ->
                val variables = args["variables"] as? JsonObject ?: JsonObject(emptyMap())
                instance.setPaywallVariables(
                    variables.mapNotNull { (name, value) -> (value as? JsonPrimitive)?.contentOrNull?.let { name to it } }.toMap(),
                )
                JsonNull
            }
            "presentPaywall" -> presentPaywall(requestId, args)
            "presentCustomerCenter" -> presentCustomerCenter(requestId, args)
            "presentFlow" -> presentFlow(requestId, args)
            "getFlow" -> {
                val flowId = args.string("flowId")
                    ?: return fail(requestId, BridgeFailure(BridgeErrors.VALIDATION_FAILED, "flowId zorunludur."))
                run(requestId) { text(BridgeJson.flow(it.getFlow(flowId))) }
            }
            "resolveFlowNotifications" -> {
                val flowRequestId = args.string("requestId")
                    ?: return fail(requestId, BridgeFailure(BridgeErrors.VALIDATION_FAILED, "requestId zorunludur."))
                flowNotificationRequests.remove(flowRequestId)?.complete(args.boolean("granted"))
                succeed(requestId, JsonNull)
            }
            // App Store'dan başlatılan satın alma (PurchaseIntent) Android'de yoktur; ortak kod bu çağrıyı göndermez.
            "purchaseIntent" -> fail(
                requestId,
                BridgeFailure(BridgeErrors.UNSUPPORTED_PLATFORM, "App Store'dan başlatılan satın alma yalnız iOS'ta kullanılır."),
            )
            // Play Billing'de geri yükleme kullanıcıya arayüz göstermez; sessiz eşitleme aynı akıştır. iOS'a özgü
            // `syncWithAppStore` argümanı yok sayılır.
            "restorePurchases", "syncPurchases" -> run(requestId) { text(BridgeJson.customerInfo(it.restorePurchases())) }
            "logIn" -> {
                val appUserId = args.string("appUserId")
                    ?: return fail(requestId, BridgeFailure(NativeMonaryoException.INVALID_APP_USER_ID, "appUserId zorunludur."))
                run(requestId) { text(BridgeJson.logInResult(it.logIn(appUserId))) }
            }
            "logOut" -> run(requestId) { instance ->
                offerings = null
                placementOfferings = emptyMap()
                text(BridgeJson.customerInfo(instance.logOut()))
            }
            "redeemWebPurchase" -> run(requestId) {
                text(BridgeJson.customerInfo(it.redeemWebPurchase(args.string("codeOrUrl").orEmpty())))
            }
            "purchaseOnWeb" -> withPackage(requestId, args) { instance, pkg ->
                val activity = AndroidRuntime.currentActivity
                    ?: throw BridgeFailure(NativeMonaryoException.STORE_PROBLEM, "Web ödemesi için etkin bir Activity yok.")
                text(BridgeJson.customerInfo(instance.purchaseOnWeb(activity, pkg, args.string("couponCode"))))
            }
            "isWebPurchaseAvailable" -> withPackage(requestId, args) { instance, pkg ->
                JsonPrimitive(instance.isWebPurchaseAvailable(pkg))
            }
            "getWallet" -> run(requestId) { text(BridgeJson.wallet(it.getWallet())) }
            "getWalletTransactions" -> run(requestId) { instance ->
                text(
                    BridgeJson.walletTransactionPage(
                        instance.getWalletTransactions(args.string("currency"), args.long("limit")?.toInt(), args.string("cursor")),
                    ),
                )
            }
            "spendCurrency" -> {
                val currency = args.string("currency")
                val amount = args.long("amount")
                // Anahtar ortak kodda üretilir; hata durumunda oradan okunur.
                val idempotencyKey = args.string("idempotencyKey")
                if (currency == null || amount == null || idempotencyKey == null) {
                    return fail(
                        requestId,
                        BridgeFailure(BridgeErrors.VALIDATION_FAILED, "currency, amount ve idempotencyKey zorunludur."),
                    )
                }
                run(requestId) { text(BridgeJson.walletOperation(it.spendCurrency(currency, amount, args.string("reference"), idempotencyKey))) }
            }
            "setAttributes" -> {
                val json = args.string("attributesJson")
                    ?: return fail(requestId, BridgeFailure(BridgeErrors.VALIDATION_FAILED, "attributesJson zorunludur."))
                run(requestId) { text(BridgeJson.setAttributesResult(it.setAttributes(BridgeJson.attributes(json)))) }
            }
            else -> fail(requestId, BridgeFailure(BridgeErrors.UNKNOWN_ERROR, "Bilinmeyen köprü yöntemi: $method"))
        }
    }

    private fun configure(requestId: Int, args: JsonObject) {
        try {
            val context = AndroidRuntime.applicationContext
                ?: throw BridgeFailure(
                    BridgeErrors.CONFIGURATION_ERROR,
                    "Uygulama bağlamı yakalanamadı; MonaryoKmpInitProvider manifestten kaldırılmış olabilir.",
                )
            val apiKey = args.string("apiKey") ?: throw BridgeFailure(BridgeErrors.CONFIGURATION_ERROR, "apiKey zorunludur.")
            val verification = when (val mode = args.string("entitlementVerification") ?: "informational") {
                "disabled" -> EntitlementVerificationMode.DISABLED
                "informational" -> EntitlementVerificationMode.INFORMATIONAL
                "enforced" -> EntitlementVerificationMode.ENFORCED
                else -> throw BridgeFailure(BridgeErrors.CONFIGURATION_ERROR, "entitlementVerification geçersiz: $mode")
            }
            // Düzey yerel SDK başlatılmadan önce uygulanır; yapılandırma günlükleri de buna uyar.
            args.string("logLevel")?.let { name ->
                Monaryo.logLevel = LogLevel.fromValue(name)
                    ?: throw BridgeFailure(BridgeErrors.CONFIGURATION_ERROR, "logLevel geçersiz: $name")
            }
            // Geçersiz baseUrl ya da gömülü imza anahtarı IllegalArgumentException fırlatır (BridgeErrors eşler).
            val instance = Monaryo.configure(
                context = context,
                apiKey = apiKey,
                appUserId = args.string("appUserId"),
                baseUrl = args.string("baseUrl"),
                consumableProductIds = args.strings("consumableProductIds").toSet(),
                entitlementVerification = verification,
                signingPublicKeys = args.strings("signingPublicKeys"),
                useTestStore = args.boolean("useTestStore"),
                observerMode = args.boolean("observerMode"),
                store = if (args.string("androidStore") == Store.AMAZON.value) Store.AMAZON else Store.GOOGLE,
                offlinePurchaseAccess = (args["offlinePurchaseAccess"] as? JsonPrimitive)?.booleanOrNull,
            )
            synchronized(this) {
                monaryo = instance
                offerings = null
                placementOfferings = emptyMap()
                observeJob?.cancel()
                observeJob = scope.launch {
                    instance.customerInfoFlow.filterNotNull().collect { info ->
                        onCustomerInfo?.invoke(BridgeJson.customerInfo(info).toString())
                    }
                }
            }
            succeed(requestId, JsonNull)
        } catch (e: Throwable) {
            fail(requestId, e)
        }
    }

    private fun purchase(requestId: Int, args: JsonObject, withOffer: Boolean) {
        val offeringIdentifier = args.string("offeringIdentifier")
        val packageIdentifier = args.string("packageIdentifier")
        if (offeringIdentifier == null || packageIdentifier == null) {
            fail(
                requestId,
                BridgeFailure(NativeMonaryoException.PRODUCT_NOT_AVAILABLE, "offeringIdentifier ve packageIdentifier zorunludur."),
            )
            return
        }
        val offer = if (withOffer) {
            try {
                BridgeJson.offer(
                    args["offer"] as? JsonObject ?: throw BridgeFailure(BridgeErrors.VALIDATION_FAILED, "offer zorunludur."),
                )
            } catch (e: BridgeFailure) {
                fail(requestId, e)
                return
            }
        } else {
            null
        }
        run(requestId) { instance ->
            val pkg = findPackage(instance, offeringIdentifier, packageIdentifier)
            val activity = AndroidRuntime.currentActivity
                ?: throw BridgeFailure(NativeMonaryoException.STORE_PROBLEM, "Satın alma için etkin bir Activity yok.")
            val result = if (offer == null) instance.purchase(activity, pkg) else instance.purchase(activity, pkg, offer)
            text(BridgeJson.purchaseResult(result, pkg))
        }
    }

    /** Paket kimliklerini doğrular, paketi yerel teklif listesinden bulur ve işlemi yürütür. */
    private fun withPackage(requestId: Int, args: JsonObject, operation: suspend (Monaryo, Package) -> JsonElement) {
        val offeringIdentifier = args.string("offeringIdentifier")
        val packageIdentifier = args.string("packageIdentifier")
        if (offeringIdentifier == null || packageIdentifier == null) {
            fail(
                requestId,
                BridgeFailure(NativeMonaryoException.PRODUCT_NOT_AVAILABLE, "offeringIdentifier ve packageIdentifier zorunludur."),
            )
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

    /** Paket ortak koddan gelen ürün kimliğiyle değil, yerel teklif listesinden bulunur. */
    private suspend fun findPackage(instance: Monaryo, offeringIdentifier: String, packageIdentifier: String): Package =
        (offerings?.get(offeringIdentifier) ?: placementOfferings[offeringIdentifier])?.getPackage(packageIdentifier)
            ?: loadOfferings(instance)[offeringIdentifier]?.getPackage(packageIdentifier)
            ?: throw BridgeFailure(
                NativeMonaryoException.PRODUCT_NOT_AVAILABLE,
                "Paket bulunamadı: $offeringIdentifier/$packageIdentifier",
            )

    private fun changeSubscription(requestId: Int, args: JsonObject) {
        val offeringIdentifier = args.string("offeringIdentifier")
        val packageIdentifier = args.string("packageIdentifier")
        if (offeringIdentifier == null || packageIdentifier == null) {
            fail(
                requestId,
                BridgeFailure(NativeMonaryoException.PRODUCT_NOT_AVAILABLE, "offeringIdentifier ve packageIdentifier zorunludur."),
            )
            return
        }
        run(requestId) { instance ->
            val mode = SubscriptionReplacementMode.fromValue(args.string("replacementMode"))
            val pkg = findPackage(instance, offeringIdentifier, packageIdentifier)
            val activity = AndroidRuntime.currentActivity
                ?: throw BridgeFailure(NativeMonaryoException.STORE_PROBLEM, "Satın alma için etkin bir Activity yok.")
            val result = instance.changeSubscription(activity, pkg, mode, args.string("oldProductId"))
            text(BridgeJson.purchaseResult(result, pkg))
        }
    }

    /** Gözlemci kipinde uygulamanın kendi satın almasını bildirir. */
    private fun recordPurchase(requestId: Int, args: JsonObject) {
        val productId = args.string("productId")
        val purchaseToken = args.string("purchaseToken")
        if (productId == null || purchaseToken == null) {
            fail(requestId, BridgeFailure(BridgeErrors.VALIDATION_FAILED, "Android'de recordPurchase productId ve purchaseToken ister."))
            return
        }
        run(requestId) { instance ->
            val info = instance.recordPurchase(
                productId = productId,
                purchaseToken = purchaseToken,
                isSubscription = if (args["isSubscription"] is JsonPrimitive && args["isSubscription"] !is JsonNull) args.boolean("isSubscription") else null,
                presentedOfferingId = args.string("presentedOfferingId"),
            )
            text(BridgeJson.customerInfo(info))
        }
    }

    /** Gözlemci kipinde uygulamanın Amazon satın almasını bildirir. */
    private fun recordAmazonPurchase(requestId: Int, args: JsonObject) {
        val receiptId = args.string("receiptId")
        val amazonUserId = args.string("amazonUserId")
        if (receiptId == null || amazonUserId == null) {
            fail(requestId, BridgeFailure(BridgeErrors.VALIDATION_FAILED, "recordAmazonPurchase receiptId ve amazonUserId ister."))
            return
        }
        run(requestId) { instance ->
            text(
                BridgeJson.customerInfo(
                    instance.recordAmazonPurchase(
                        receiptId = receiptId,
                        amazonUserId = amazonUserId,
                        priceMicros = args.long("priceMicros"),
                        currency = args.string("currency"),
                        presentedOfferingId = args.string("presentedOfferingId"),
                    ),
                ),
            )
        }
    }

    /** Teklif kodu adresini (Play kod kullanım sayfası) açar; teklif nesnesi zorunludur. */
    private fun redeemOfferCode(requestId: Int, args: JsonObject) {
        val instance = monaryo ?: return fail(requestId, notConfigured())
        val activity = AndroidRuntime.currentActivity
            ?: return fail(requestId, BridgeFailure(BridgeErrors.PRESENTATION_UNAVAILABLE, "Teklif kodu için etkin bir Activity yok."))
        val offerJson = args["offer"] as? JsonObject
            ?: return fail(
                requestId,
                BridgeFailure(
                    BridgeErrors.PRESENTATION_UNAVAILABLE,
                    "Android'de sistem teklif kodu ekranı yok; getOffers ile alınan offer_code teklifini verin.",
                ),
            )
        activity.runOnUiThread {
            try {
                instance.redeemOfferCode(activity, BridgeJson.offer(offerJson))
                succeed(requestId, JsonNull)
            } catch (e: Throwable) {
                fail(requestId, e)
            }
        }
    }

    /**
     * Play'in işlemle ilgili uygulama içi iletilerini öndeki `Activity`'de gösterir (`Monaryo.showInAppMessages`). Yerel
     * çağrı hata fırlatmaz ve ana iş parçacığına kendisi geçer; ortak kod sonucu beklemez.
     */
    private fun showInAppMessages(requestId: Int) {
        val instance = monaryo ?: return fail(requestId, notConfigured())
        val activity = AndroidRuntime.currentActivity
            ?: return fail(requestId, BridgeFailure(BridgeErrors.PRESENTATION_UNAVAILABLE, "Uygulama içi ileti için etkin bir Activity yok."))
        try {
            instance.showInAppMessages(activity)
            succeed(requestId, JsonNull)
        } catch (e: Throwable) {
            fail(requestId, e)
        }
    }

    private fun presentPaywall(requestId: Int, args: JsonObject) {
        present(requestId, customerCenter = false) { instance, activity, listener ->
            val offeringIdentifier = args.string("offeringIdentifier")
            val placement = args.string("placement")
            if (offeringIdentifier == null && placement != null) {
                instance.presentPaywallForPlacement(activity, placement, listener)
            } else if (offeringIdentifier == null) {
                instance.presentPaywall(activity, null, listener)
            } else {
                // Belirli teklif için önce teklifler yüklenir; teklif yoksa sonuç `paywall_not_available` olur.
                scope.launch {
                    try {
                        val result = loadOfferings(instance, placement)
                        val offering = result[offeringIdentifier]
                            ?: throw BridgeFailure(
                                NativeMonaryoException.PAYWALL_NOT_AVAILABLE,
                                "Teklif bulunamadı: $offeringIdentifier",
                            )
                        activity.runOnUiThread {
                            try {
                                instance.presentPaywall(activity, offering, listener)
                            } catch (e: Throwable) {
                                fail(requestId, e)
                            }
                        }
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

    private fun presentCustomerCenter(requestId: Int, args: JsonObject) {
        present(requestId, customerCenter = true) { instance, activity, listener ->
            instance.presentCustomerCenter(activity, BridgeJson.customerCenterOptions(args["options"] as? JsonObject), listener)
        }
    }

    /**
     * Karşılama akışını indirir ve tam ekran gösterir (`Monaryo.presentFlow`, sözleşme 7.4). Akış kapanınca
     * `{type: completed|dismissed, answers, lastScreenId}` döner; indirme ve gösterim hataları reddedilir, ortak kod
     * bunları `FlowResult.Error` yapar. `handlesNotifications` doğruysa bildirim izni ortak koddaki geri çağrıya
     * bırakılır; değilse akış hemen sürer.
     */
    private fun presentFlow(requestId: Int, args: JsonObject) {
        val flowId = args.string("flowId")
            ?: return fail(requestId, BridgeFailure(BridgeErrors.VALIDATION_FAILED, "flowId zorunludur."))
        val instance = monaryo ?: return fail(requestId, notConfigured())
        val activity = AndroidRuntime.currentActivity
            ?: return fail(requestId, BridgeFailure(BridgeErrors.PRESENTATION_UNAVAILABLE, "Sunum için etkin bir Activity yok."))
        val options = if (args.boolean("handlesNotifications")) {
            FlowOptions(onRequestNotifications = { _, completion -> requestFlowNotifications(completion) })
        } else {
            FlowOptions()
        }
        activity.runOnUiThread {
            try {
                instance.presentFlow(activity, flowId, options) { result ->
                    // Akış izin beklenirken kapandıysa yanıtsız kalan istek bırakılır.
                    flowNotificationRequests.clear()
                    when (result) {
                        is FlowPresentationResult.Finished -> succeed(requestId, text(BridgeJson.flowResult(result.result)))
                        is FlowPresentationResult.Error -> fail(requestId, result.error)
                    }
                }
            } catch (e: Throwable) {
                fail(requestId, e)
            }
        }
    }

    /** Bildirim iznini ortak koda sorar; yanıt `resolveFlowNotifications` ile gelir. Dinleyen yoksa akış hemen sürer. */
    private fun requestFlowNotifications(completion: FlowNotificationCompletion) {
        val handler = onFlowNotifications ?: return completion.complete(false)
        val flowRequestId = UUID.randomUUID().toString()
        flowNotificationRequests[flowRequestId] = completion
        handler(flowRequestId)
    }

    /** Yerel modal sunumu ana iş parçacığında başlatır; sonuç kapandığında `{type, …}` JSON metni olarak döner. */
    private fun present(
        requestId: Int,
        customerCenter: Boolean,
        start: (Monaryo, Activity, (PresentationResult) -> Unit) -> Unit,
    ) {
        val instance = monaryo ?: return fail(requestId, notConfigured())
        val activity = AndroidRuntime.currentActivity
            ?: return fail(requestId, BridgeFailure(BridgeErrors.PRESENTATION_UNAVAILABLE, "Sunum için etkin bir Activity yok."))
        val listener: (PresentationResult) -> Unit = { result ->
            succeed(requestId, text(BridgeJson.presentationResult(result, customerCenter)))
        }
        activity.runOnUiThread {
            try {
                start(instance, activity, listener)
            } catch (e: Throwable) {
                fail(requestId, e)
            }
        }
    }

    /** Yapılandırılmış örnekle işlemi eşyordamda çalıştırır ve sonucu `{ value }` olarak bildirir. */
    private fun run(requestId: Int, operation: suspend (Monaryo) -> JsonElement) {
        val instance = monaryo ?: return fail(requestId, notConfigured())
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

    /** Model JSON'u, ortak kodun beklediği gibi `value` içinde metin olarak taşınır. */
    private fun text(json: JsonObject): JsonElement = JsonPrimitive(json.toString())

    private fun succeed(requestId: Int, value: JsonElement) {
        onResult?.invoke(requestId, true, buildJsonObject { put("value", value) }.toString())
    }

    private fun fail(requestId: Int, error: Throwable) {
        onResult?.invoke(requestId, false, BridgeErrors.describe(error).toJson().toString())
    }

    private fun notConfigured(): BridgeFailure =
        BridgeFailure(BridgeErrors.NOT_CONFIGURED, "Önce Monaryo.configure çağrılmalıdır.")

    private fun JsonObject.strings(key: String): List<String> =
        (this[key] as? JsonArray).orEmpty().mapNotNull { item ->
            (item as? JsonPrimitive)?.takeIf { it.isString }?.content?.takeIf { it.isNotBlank() }
        }
}
