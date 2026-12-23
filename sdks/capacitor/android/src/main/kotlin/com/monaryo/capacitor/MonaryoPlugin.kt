package com.monaryo.capacitor

import android.os.Handler
import android.os.Looper
import com.getcapacitor.JSObject
import com.getcapacitor.Plugin
import com.getcapacitor.PluginCall
import com.getcapacitor.PluginMethod
import com.getcapacitor.annotation.CapacitorPlugin
import com.monaryo.CustomerCenterOptions
import com.monaryo.EntitlementVerificationMode
import com.monaryo.FlowNotificationCompletion
import com.monaryo.FlowOptions
import com.monaryo.LogLevel
import com.monaryo.Monaryo
import com.monaryo.MonaryoException
import com.monaryo.Offering
import com.monaryo.Offerings
import com.monaryo.Package
import com.monaryo.Store
import com.monaryo.StoreOffer
import com.monaryo.SubscriptionReplacementMode
import java.util.Locale
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.launch
import org.json.JSONObject

/**
 * Monaryo Capacitor eklentisinin Android yüzü. Bütün iş com.monaryo (Play Billing 8) SDK'sında yapılır;
 * bu sınıf çağrıları iletir, modelleri JS'in beklediği JSON'a çevirir ([BridgeJson]) ve hataları
 * `call.reject(message, code, cause, data{code, status, traceId, fields, failureReason, storeCode})` biçiminde döndürür.
 * Yanıtlar `{ value: <JSON metni | değer> }` biçimindedir.
 */
@CapacitorPlugin(name = "Monaryo")
class MonaryoPlugin : Plugin() {
    // Monaryo'nun askıya alınan işlevleri ana iş parçacığı açısından güvenlidir (ağ IO'da, Billing akışı Main'de).
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    @Volatile
    private var monaryo: Monaryo? = null

    @Volatile
    private var offerings: Offerings? = null

    /** Yerleşimle okunan teklifler; geçerli teklif listesinin yerini almaz, yalnız paketlerin bulunması için tutulur. */
    @Volatile
    private var placementOfferings: Map<String, Offering> = emptyMap()

    @Volatile
    private var offers: List<StoreOffer> = emptyList()

    private var observeJob: Job? = null

    /** Açık akışın yanıt bekleyen bildirim izni istekleri: istek kimliği → akışa sonuç bildiren geri çağrı. */
    private val flowNotificationRequests = ConcurrentHashMap<String, FlowNotificationCompletion>()

    @PluginMethod
    fun configure(call: PluginCall) {
        try {
            val apiKey = call.getString("apiKey")
                ?: throw MonaryoException(CONFIGURATION_ERROR, "apiKey zorunludur.")
            val consumables = call.getArray("consumableProductIds")?.toList<Any?>()
                ?.filterIsInstance<String>()
                ?.toSet()
                ?: emptySet()
            val mode = verificationMode(call.getString("entitlementVerification"))
            val keys = call.getArray("signingPublicKeys")?.toList<Any?>()?.filterIsInstance<String>() ?: emptyList()
            val instance = Monaryo.configure(
                context = context,
                apiKey = apiKey,
                appUserId = call.getString("appUserId"),
                baseUrl = call.getString("baseUrl"),
                consumableProductIds = consumables,
                entitlementVerification = mode,
                signingPublicKeys = keys,
                useTestStore = call.getBoolean("useTestStore", false) ?: false,
                observerMode = call.getBoolean("observerMode", false) ?: false,
                store = Store.fromValue(call.getString("androidStore") ?: Store.GOOGLE.value),
                offlinePurchaseAccess = call.getBoolean("offlinePurchaseAccess"),
            )
            synchronized(this) {
                monaryo = instance
                offerings = null
                placementOfferings = emptyMap()
                offers = emptyList()
                observeJob?.cancel()
                observeJob = scope.launch {
                    instance.customerInfoFlow.filterNotNull().collect { info ->
                        notifyListeners(CUSTOMER_INFO_EVENT, JSObject().put("value", BridgeJson.customerInfo(info).toString()))
                    }
                }
            }
            call.resolve()
        } catch (e: Throwable) {
            reject(call, e)
        }
    }

    @PluginMethod
    fun getAppUserId(call: PluginCall) {
        run(call) { it.appUserId }
    }

    @PluginMethod
    fun isAnonymous(call: PluginCall) {
        run(call) { it.isAnonymous }
    }

    @PluginMethod
    fun getCustomerInfo(call: PluginCall) {
        val forceRefresh = call.getBoolean("forceRefresh", false) ?: false
        run(call) { BridgeJson.customerInfo(it.getCustomerInfo(forceRefresh)).toString() }
    }

    @PluginMethod
    fun getOfferings(call: PluginCall) {
        val placement = call.getString("placement")
        run(call) { BridgeJson.offerings(loadOfferings(it, placement)).toString() }
    }

    /** Teklifleri okur ve paketlerin sonradan bulunabilmesi için saklar. */
    private suspend fun loadOfferings(instance: Monaryo, placement: String? = null): Offerings {
        val result = instance.getOfferings(placement)
        if (placement == null) offerings = result else placementOfferings = placementOfferings + result.all
        return result
    }

    /** Paket JS'ten gelen ürün kimliğiyle değil, yerel teklif listesinden bulunur. */
    private suspend fun findPackage(instance: Monaryo, offeringIdentifier: String, packageIdentifier: String): Package =
        (offerings?.get(offeringIdentifier) ?: placementOfferings[offeringIdentifier])?.getPackage(packageIdentifier)
            ?: loadOfferings(instance)[offeringIdentifier]?.getPackage(packageIdentifier)
            ?: throw MonaryoException(
                MonaryoException.PRODUCT_NOT_AVAILABLE,
                "Paket bulunamadı: $offeringIdentifier/$packageIdentifier",
            )

    @PluginMethod
    fun purchasePackage(call: PluginCall) {
        val offeringIdentifier = call.getString("offeringIdentifier")
        val packageIdentifier = call.getString("packageIdentifier")
        if (offeringIdentifier == null || packageIdentifier == null) {
            reject(call, MonaryoException(MonaryoException.PRODUCT_NOT_AVAILABLE, "offeringIdentifier ve packageIdentifier zorunludur."))
            return
        }
        val offerReference = offerReference(call.getObject("offer"))
        run(call) { instance ->
            val pkg = findPackage(instance, offeringIdentifier, packageIdentifier)
            val currentActivity = activity
                ?: throw MonaryoException(MonaryoException.STORE_PROBLEM, "Satın alma için etkin bir Activity yok.")
            val result = if (offerReference != null) {
                instance.purchase(currentActivity, pkg, findOffer(instance, offerReference))
            } else {
                instance.purchase(currentActivity, pkg)
            }
            BridgeJson.purchaseResult(result, pkg).toString()
        }
    }

    @PluginMethod
    fun changeSubscription(call: PluginCall) {
        val offeringIdentifier = call.getString("offeringIdentifier")
        val packageIdentifier = call.getString("packageIdentifier")
        if (offeringIdentifier == null || packageIdentifier == null) {
            reject(call, MonaryoException(MonaryoException.PRODUCT_NOT_AVAILABLE, "offeringIdentifier ve packageIdentifier zorunludur."))
            return
        }
        val replacementMode = call.getString("replacementMode")
        val oldProductId = call.getString("oldProductId")
        run(call) { instance ->
            val mode = SubscriptionReplacementMode.fromValue(replacementMode)
            val pkg = findPackage(instance, offeringIdentifier, packageIdentifier)
            val currentActivity = activity
                ?: throw MonaryoException(MonaryoException.STORE_PROBLEM, "Satın alma için etkin bir Activity yok.")
            BridgeJson.purchaseResult(instance.changeSubscription(currentActivity, pkg, mode, oldProductId), pkg).toString()
        }
    }

    /** Gözlemci kipinde uygulamanın kendi satın almasını bildirir. */
    @PluginMethod
    fun recordPurchase(call: PluginCall) {
        val productId = call.getString("productId")
        val purchaseToken = call.getString("purchaseToken")
        if (productId == null || purchaseToken == null) {
            reject(call, MonaryoException(MonaryoException.VALIDATION_FAILED, "Android'de recordPurchase productId ve purchaseToken ister."))
            return
        }
        val isSubscription = call.getBoolean("isSubscription")
        val presentedOfferingId = call.getString("presentedOfferingId")
        run(call) { BridgeJson.customerInfo(it.recordPurchase(productId, purchaseToken, isSubscription, presentedOfferingId)).toString() }
    }

    /** Gözlemci kipinde uygulamanın Amazon Appstore SDK ile yaptığı satın almayı bildirir. */
    @PluginMethod
    fun recordAmazonPurchase(call: PluginCall) {
        val receiptId = call.getString("receiptId")
        val amazonUserId = call.getString("amazonUserId")
        if (receiptId == null || amazonUserId == null) {
            reject(call, MonaryoException(MonaryoException.VALIDATION_FAILED, "recordAmazonPurchase receiptId ve amazonUserId ister."))
            return
        }
        // JS sayıları köprüden Integer, Long ya da Double olarak gelebilir.
        val priceMicros = (call.data.opt("priceMicros") as? Number)?.toLong()
        val currency = call.getString("currency")
        val presentedOfferingId = call.getString("presentedOfferingId")
        run(call) {
            BridgeJson.customerInfo(it.recordAmazonPurchase(receiptId, amazonUserId, priceMicros, currency, presentedOfferingId)).toString()
        }
    }

    @PluginMethod
    fun getOffers(call: PluginCall) {
        val productId = call.getString("productId")
        run(call) { instance ->
            val result = instance.getOffers(productId)
            offers = result
            BridgeJson.offers(result).toString()
        }
    }

    /** Google teklif kodunun kullanım adresini Play/tarayıcıda açar; teklif sunucu listesinden yeniden bulunur. */
    @PluginMethod
    fun presentOfferCodeRedemption(call: PluginCall) {
        val reference = offerReference(call.getObject("offer"))
        if (reference == null) {
            reject(call, MonaryoException(MonaryoException.VALIDATION_FAILED, "Android'de teklif kodu kullanımı bir offer_code teklifi ister."))
            return
        }
        runVoid(call) { instance ->
            val offer = findOffer(instance, reference)
            val currentActivity = activity
                ?: throw MonaryoException(PRESENTATION_UNAVAILABLE, "Teklif kodu adresini açmak için etkin bir Activity yok.")
            onMain { instance.redeemOfferCode(currentActivity, offer) }
        }
    }

    /**
     * Paywall'u modal gösterir (`Monaryo.presentPaywall`). Ekran gösterilemezse çağrı reddedilmez;
     * `{ result: "error", error }` döner.
     */
    @PluginMethod
    fun presentPaywall(call: PluginCall) {
        val offeringId = call.getString("offeringId")
        val placement = call.getString("placement")
        val instance = monaryo
        if (instance == null) {
            reject(call, MonaryoException(NOT_CONFIGURED, "Önce Monaryo.configure({ apiKey }) çağrılmalıdır."))
            return
        }
        scope.launch {
            val offering: Offering? = try {
                offeringId?.let { id -> findOffering(instance, id, placement) }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                call.resolve(JSObject().put("value", BridgeJson.presentationError(BridgeErrors.describe(e)).toString()))
                return@launch
            }
            if (offeringId != null && offering == null) {
                val failure = BridgeFailure(MonaryoException.PAYWALL_NOT_AVAILABLE, "'$offeringId' teklifi bulunamadı.")
                call.resolve(JSObject().put("value", BridgeJson.presentationError(failure).toString()))
                return@launch
            }
            present(call) { currentActivity, listener ->
                if (offering == null && placement != null) {
                    instance.presentPaywallForPlacement(currentActivity, placement, listener)
                } else {
                    instance.presentPaywall(currentActivity, offering, listener)
                }
            }
        }
    }

    @PluginMethod
    fun presentCustomerCenter(call: PluginCall) {
        val instance = monaryo
        if (instance == null) {
            reject(call, MonaryoException(NOT_CONFIGURED, "Önce Monaryo.configure({ apiKey }) çağrılmalıdır."))
            return
        }
        val options = CustomerCenterOptions(
            supportEmail = call.getString("supportEmail"),
            supportUrl = call.getString("supportUrl"),
            localeOverride = call.getString("locale")?.let(Locale::forLanguageTag),
        )
        present(call) { currentActivity, listener -> instance.presentCustomerCenter(currentActivity, options, listener) }
    }

    /**
     * Karşılama akışını indirir ve tam ekran gösterir (`Monaryo.presentFlow`, sözleşme 7.4). Akış kapanınca
     * `{ status, answers, lastScreenId }` döner; akış indirilemez ya da gösterilemezse çağrı reddedilmez,
     * `{ status: "error", error }` döner. `handlesNotifications` doğruysa bildirim izni JS'teki geri çağrıya
     * bırakılır; değilse akış hemen sürer.
     */
    @PluginMethod
    fun presentFlow(call: PluginCall) {
        val flowId = call.getString("flowId")
        if (flowId == null) {
            reject(call, MonaryoException(MonaryoException.VALIDATION_FAILED, "flowId zorunludur."))
            return
        }
        val instance = monaryo
        if (instance == null) {
            reject(call, MonaryoException(NOT_CONFIGURED, "Önce Monaryo.configure({ apiKey }) çağrılmalıdır."))
            return
        }
        val options = if (call.getBoolean("handlesNotifications", false) == true) {
            FlowOptions(onRequestNotifications = { _, completion -> requestFlowNotifications(completion) })
        } else {
            FlowOptions()
        }
        mainHandler.post {
            val currentActivity = activity
            if (currentActivity == null || currentActivity.isFinishing) {
                val failure = BridgeFailure(PRESENTATION_UNAVAILABLE, "Akışı göstermek için etkin bir Activity yok.")
                call.resolve(JSObject().put("value", BridgeJson.flowError(failure).toString()))
                return@post
            }
            try {
                instance.presentFlow(currentActivity, flowId, options) { result ->
                    // Akış izin beklenirken kapandıysa yanıtsız kalan istek bırakılır.
                    flowNotificationRequests.clear()
                    call.resolve(JSObject().put("value", BridgeJson.flow(result).toString()))
                }
            } catch (e: Throwable) {
                call.resolve(JSObject().put("value", BridgeJson.flowError(BridgeErrors.describe(e)).toString()))
            }
        }
    }

    /** JS'teki `onRequestNotifications` geri çağrısının sonucunu bekleyen akışa iletir. */
    @PluginMethod
    fun resolveFlowNotifications(call: PluginCall) {
        val requestId = call.getString("requestId")
        if (requestId == null) {
            reject(call, MonaryoException(MonaryoException.VALIDATION_FAILED, "requestId zorunludur."))
            return
        }
        flowNotificationRequests.remove(requestId)?.complete(call.getBoolean("granted", false) == true)
        call.resolve()
    }

    /** Bildirim iznini JS'e olayla sorar; yanıt [resolveFlowNotifications] ile gelir. Dinleyen yoksa akış hemen sürer. */
    private fun requestFlowNotifications(completion: FlowNotificationCompletion) {
        if (!hasListeners(FLOW_NOTIFICATIONS_EVENT)) {
            completion.complete(false)
            return
        }
        val requestId = UUID.randomUUID().toString()
        flowNotificationRequests[requestId] = completion
        notifyListeners(FLOW_NOTIFICATIONS_EVENT, JSObject().put("value", requestId))
    }

    /**
     * JS'ten gelen `syncWithAppStore` yalnız iOS'ta anlamlıdır (`AppStore.sync()`) ve burada okunmaz; Play'de geri
     * yükleme zaten cihazdaki satın almaları tarar.
     */
    @PluginMethod
    fun restorePurchases(call: PluginCall) {
        run(call) { BridgeJson.customerInfo(it.restorePurchases()).toString() }
    }

    /** `Monaryo.logLevel` değerini ayarlar; `configure` çağrısından önce de kullanılabilir. */
    @PluginMethod
    fun setLogLevel(call: PluginCall) {
        val level = call.getString("level")
        val logLevel = LogLevel.fromValue(level)
        if (logLevel == null) {
            reject(call, MonaryoException(MonaryoException.VALIDATION_FAILED, "Geçersiz günlük düzeyi: $level", fields = mapOf("level" to "invalid_value")))
            return
        }
        Monaryo.logLevel = logLevel
        call.resolve()
    }

    /** Yayındaki akışı indirir (sözleşme 3.13.1): `{ id, version, document }`; belge sunucunun gönderdiği haliyle. */
    @PluginMethod
    fun getFlow(call: PluginCall) {
        val flowId = call.getString("flowId")
        if (flowId == null) {
            reject(call, MonaryoException(MonaryoException.VALIDATION_FAILED, "flowId zorunludur."))
            return
        }
        run(call) { instance ->
            val flow = instance.getFlow(flowId)
            JSONObject()
                .put("id", flow.id)
                .put("version", flow.version)
                .put("document", JSONObject(flow.documentJson))
                .toString()
        }
    }

    /** App Store iletilerini bekletmek iOS'a özgüdür; Play iletileri zaten yalnız istendiğinde gösterilir. */
    @PluginMethod
    fun deferStoreMessages(call: PluginCall) {
        call.resolve()
    }

    /** Play'in işlemle ilgili uygulama içi iletilerini etkin Activity ile gösterir; sonucu SDK kendisi işler. */
    @PluginMethod
    fun showInAppMessages(call: PluginCall) {
        runVoid(call) { instance ->
            val currentActivity = activity
                ?: throw MonaryoException(PRESENTATION_UNAVAILABLE, "Uygulama içi iletileri göstermek için etkin bir Activity yok.")
            instance.showInAppMessages(currentActivity)
        }
    }

    /** App Store'dan başlatılan satın alma yalnız iOS'tadır; Android'de bekleyen karar olmaz. */
    @PluginMethod
    fun resolvePurchaseIntent(call: PluginCall) {
        call.resolve()
    }

    @PluginMethod
    fun purchaseIntent(call: PluginCall) {
        reject(call, MonaryoException(UNSUPPORTED_PLATFORM, "purchaseIntent yalnız iOS'ta kullanılır."))
    }

    /** Play Billing'de geri yükleme kullanıcıya arayüz göstermez; sessiz eşitleme aynı akıştır. */
    @PluginMethod
    fun syncPurchases(call: PluginCall) {
        run(call) { BridgeJson.customerInfo(it.restorePurchases()).toString() }
    }

    @PluginMethod
    fun logIn(call: PluginCall) {
        val appUserId = call.getString("appUserId")
        if (appUserId == null) {
            reject(call, MonaryoException(MonaryoException.INVALID_APP_USER_ID, "appUserId zorunludur."))
            return
        }
        run(call) { BridgeJson.logInResult(it.logIn(appUserId)).toString() }
    }

    @PluginMethod
    fun logOut(call: PluginCall) {
        run(call) { instance ->
            offerings = null
            placementOfferings = emptyMap()
            offers = emptyList()
            BridgeJson.customerInfo(instance.logOut()).toString()
        }
    }

    @PluginMethod
    fun redeemWebPurchase(call: PluginCall) {
        val codeOrUrl = call.getString("codeOrUrl").orEmpty()
        run(call) { BridgeJson.customerInfo(it.redeemWebPurchase(codeOrUrl)).toString() }
    }

    @PluginMethod
    fun purchaseOnWeb(call: PluginCall) {
        val offeringIdentifier = call.getString("offeringIdentifier")
        val packageIdentifier = call.getString("packageIdentifier")
        if (offeringIdentifier == null || packageIdentifier == null) {
            reject(call, MonaryoException(MonaryoException.PRODUCT_NOT_AVAILABLE, "offeringIdentifier ve packageIdentifier zorunludur."))
            return
        }
        val couponCode = call.getString("couponCode")
        run(call) { instance ->
            val pkg = findPackage(instance, offeringIdentifier, packageIdentifier)
            val currentActivity = activity
                ?: throw MonaryoException(MonaryoException.STORE_PROBLEM, "Web ödemesi için etkin bir Activity yok.")
            BridgeJson.customerInfo(instance.purchaseOnWeb(currentActivity, pkg, couponCode)).toString()
        }
    }

    @PluginMethod
    fun isWebPurchaseAvailable(call: PluginCall) {
        val offeringIdentifier = call.getString("offeringIdentifier")
        val packageIdentifier = call.getString("packageIdentifier")
        if (offeringIdentifier == null || packageIdentifier == null) {
            reject(call, MonaryoException(MonaryoException.PRODUCT_NOT_AVAILABLE, "offeringIdentifier ve packageIdentifier zorunludur."))
            return
        }
        run(call) { instance -> instance.isWebPurchaseAvailable(findPackage(instance, offeringIdentifier, packageIdentifier)) }
    }

    @PluginMethod
    fun getWallet(call: PluginCall) {
        run(call) { BridgeJson.wallet(it.getWallet()).toString() }
    }

    @PluginMethod
    fun getWalletTransactions(call: PluginCall) {
        val queryJson = call.getString("queryJson")
        if (queryJson == null) {
            reject(call, MonaryoException(MonaryoException.VALIDATION_FAILED, "queryJson zorunludur."))
            return
        }
        run(call) { instance ->
            val query = JSONObject(queryJson)
            BridgeJson.walletTransactionPage(
                instance.getWalletTransactions(
                    currency = BridgeJson.optionalString(query, "currency"),
                    limit = if (query.isNull("limit")) null else query.getInt("limit"),
                    cursor = BridgeJson.optionalString(query, "cursor"),
                ),
            ).toString()
        }
    }

    /** `Idempotency-Key` JS katmanında üretilir; hata durumunda oradan okunur. */
    @PluginMethod
    fun spendCurrency(call: PluginCall) {
        val requestJson = call.getString("requestJson")
        if (requestJson == null) {
            reject(call, MonaryoException(MonaryoException.VALIDATION_FAILED, "requestJson zorunludur."))
            return
        }
        run(call) { instance ->
            val request = JSONObject(requestJson)
            BridgeJson.walletOperation(
                instance.spendCurrency(
                    currency = request.getString("currency"),
                    amount = request.getLong("amount"),
                    reference = BridgeJson.optionalString(request, "reference"),
                    idempotencyKey = request.getString("idempotencyKey"),
                ),
            ).toString()
        }
    }

    @PluginMethod
    fun setAttributes(call: PluginCall) {
        val json = call.getString("attributesJson")
        if (json == null) {
            reject(call, MonaryoException(MonaryoException.VALIDATION_FAILED, "attributesJson zorunludur."))
            return
        }
        run(call) { instance ->
            BridgeJson.setAttributesResult(instance.setAttributes(BridgeJson.attributes(json))).toString()
        }
    }

    @PluginMethod
    fun collectAppleAdsAttribution(call: PluginCall) {
        reject(call, MonaryoException(UNSUPPORTED_PLATFORM, "Apple Ads kaynağı yalnız iOS'ta okunur."))
    }

    /** Paywall metinlerindeki `{{custom.ad}}` değerleri; ad ve uzunluk denetimi yerel SDK'dadır. */
    @PluginMethod
    fun setPaywallVariables(call: PluginCall) {
        val json = call.getString("variablesJson")
        if (json == null) {
            reject(call, MonaryoException(MonaryoException.VALIDATION_FAILED, "variablesJson zorunludur."))
            return
        }
        runVoid(call) { instance -> instance.setPaywallVariables(BridgeJson.paywallVariables(json)) }
    }

    override fun handleOnDestroy() {
        flowNotificationRequests.clear()
        scope.cancel()
        super.handleOnDestroy()
    }

    /** Yapılandırılmış örnekle işlemi eşyordamda çalıştırır ve çağrıyı `{ value }` ile sonuçlandırır. */
    private fun run(call: PluginCall, operation: suspend (Monaryo) -> Any?) {
        val instance = monaryo
        if (instance == null) {
            reject(call, MonaryoException(NOT_CONFIGURED, "Önce Monaryo.configure({ apiKey }) çağrılmalıdır."))
            return
        }
        scope.launch {
            try {
                call.resolve(JSObject().put("value", operation(instance)))
            } catch (e: CancellationException) {
                reject(call, e)
                throw e
            } catch (e: Throwable) {
                reject(call, e)
            }
        }
    }

    /** `run` gibi, ancak çağrıyı değer taşımadan sonuçlandırır. */
    private fun runVoid(call: PluginCall, operation: suspend (Monaryo) -> Unit) {
        val instance = monaryo
        if (instance == null) {
            reject(call, MonaryoException(NOT_CONFIGURED, "Önce Monaryo.configure({ apiKey }) çağrılmalıdır."))
            return
        }
        scope.launch {
            try {
                operation(instance)
                call.resolve()
            } catch (e: CancellationException) {
                reject(call, e)
                throw e
            } catch (e: Throwable) {
                reject(call, e)
            }
        }
    }

    /**
     * Modal sunumu ana iş parçacığında başlatır; SDK dinleyiciyi ana iş parçacığında bir kez çağırır ve çağrı
     * `{ value: <sonuç JSON> }` ile sonuçlanır. Etkin Activity yoksa sonuç `presentation_unavailable` hatasıdır.
     */
    private fun present(call: PluginCall, start: (android.app.Activity, com.monaryo.PresentationResultListener) -> Unit) {
        mainHandler.post {
            val currentActivity = activity
            if (currentActivity == null || currentActivity.isFinishing) {
                val failure = BridgeFailure(PRESENTATION_UNAVAILABLE, "Modal sunum için etkin bir Activity yok.")
                call.resolve(JSObject().put("value", BridgeJson.presentationError(failure).toString()))
                return@post
            }
            try {
                start(currentActivity) { result -> call.resolve(JSObject().put("value", BridgeJson.presentation(result).toString())) }
            } catch (e: Throwable) {
                call.resolve(JSObject().put("value", BridgeJson.presentationError(BridgeErrors.describe(e)).toString()))
            }
        }
    }

    private suspend fun onMain(block: () -> Unit) {
        kotlinx.coroutines.withContext(Dispatchers.Main) { block() }
    }

    /** Teklifi önce son `getOffers` listesinde, bulunamazsa ürünün tekliflerini yeniden okuyarak arar. */
    private suspend fun findOffer(instance: Monaryo, reference: OfferReference): StoreOffer =
        offers.firstOrNull(reference::matches)
            ?: instance.getOffers(reference.productId).firstOrNull(reference::matches)
            ?: throw MonaryoException(
                MonaryoException.OFFER_NOT_FOUND,
                "Teklif bulunamadı: ${reference.productId}/${reference.offerIdentifier}",
            )

    /** Teklifi önce son listeden, yoksa sunucudan okur; bulunamazsa `null`. */
    private suspend fun findOffering(instance: Monaryo, identifier: String, placement: String?): Offering? =
        offerings?.get(identifier)?.takeIf { placement == null } ?: loadOfferings(instance, placement)[identifier]

    private fun reject(call: PluginCall, error: Throwable) {
        val failure = BridgeErrors.describe(error)
        val data = JSObject().put("code", failure.code)
        failure.status?.let { data.put("status", it) }
        failure.traceId?.let { data.put("traceId", it) }
        if (failure.fields.isNotEmpty()) {
            data.put("fields", JSObject().apply { failure.fields.forEach { (key, value) -> put(key, value) } })
        }
        // Mağaza kaynaklı hatanın nedeni ve ham mağaza kodu (sözleşme 7.5); `code` değişmez.
        failure.failureReason?.let { data.put("failureReason", it) }
        failure.storeCode?.let { data.put("storeCode", it) }
        call.reject(failure.message, failure.code, error as? Exception, data)
    }

    private val mainHandler = Handler(Looper.getMainLooper())

    companion object {
        /** JS tarafındaki `CUSTOMER_INFO_EVENT` ile aynı olay adı. */
        const val CUSTOMER_INFO_EVENT: String = "customerInfoUpdated"

        /** JS tarafındaki `FLOW_NOTIFICATIONS_EVENT` ile aynı olay adı. */
        const val FLOW_NOTIFICATIONS_EVENT: String = "flowNotificationsRequested"
        private const val NOT_CONFIGURED = "not_configured"
        private const val CONFIGURATION_ERROR = "configuration_error"
        private const val PRESENTATION_UNAVAILABLE = "presentation_unavailable"
        private const val UNSUPPORTED_PLATFORM = "unsupported_platform"

        /** JS'teki kip adını SDK değerine çevirir; verilmezse `informational`. */
        internal fun verificationMode(value: String?): EntitlementVerificationMode = when (value) {
            null, "informational" -> EntitlementVerificationMode.INFORMATIONAL
            "disabled" -> EntitlementVerificationMode.DISABLED
            "enforced" -> EntitlementVerificationMode.ENFORCED
            else -> throw MonaryoException(CONFIGURATION_ERROR, "entitlementVerification geçersiz: $value")
        }

        /**
         * JS'teki `NativeOfferReference` nesnesini çözer. Eksik alanlı kimlik hiçbir teklifle eşleşmez ve
         * `offer_not_found` ile sonuçlanır (teklifsiz satın almaya düşülmez).
         */
        internal fun offerReference(obj: JSObject?): OfferReference? = obj?.let {
            OfferReference(
                store = it.optString("store"),
                kind = it.optString("kind"),
                productId = it.optString("productId"),
                offerIdentifier = it.optString("offerIdentifier"),
            )
        }
    }
}
