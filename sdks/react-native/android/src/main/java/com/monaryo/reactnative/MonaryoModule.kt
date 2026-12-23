package com.monaryo.reactnative

import com.facebook.react.bridge.Arguments
import com.facebook.react.bridge.Promise
import com.facebook.react.bridge.ReactApplicationContext
import com.facebook.react.bridge.ReadableArray
import com.facebook.react.module.annotations.ReactModule
import com.monaryo.EntitlementVerificationMode
import com.monaryo.FlowNotificationCompletion
import com.monaryo.FlowOptions
import com.monaryo.FlowPresentationResult
import com.monaryo.LogLevel
import com.monaryo.Monaryo
import com.monaryo.MonaryoException
import com.monaryo.Offering
import com.monaryo.Offerings
import com.monaryo.Package
import com.monaryo.PresentationResult
import com.monaryo.PresentationResultListener
import com.monaryo.Store
import com.monaryo.SubscriptionReplacementMode
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import kotlin.coroutines.resume

/**
 * Monaryo Turbo Module'ü. Bütün iş com.monaryo (Play Billing 8) SDK'sında yapılır; bu sınıf çağrıları
 * iletir, modelleri JS'in beklediği JSON'a çevirir ([BridgeJson]) ve hataları
 * `reject(code, message, userInfo{code, status, traceId, fields, failureReason, storeCode})` biçiminde döndürür.
 */
@ReactModule(name = MonaryoModule.NAME)
class MonaryoModule(reactContext: ReactApplicationContext) : NativeMonaryoReactNativeSpec(reactContext) {
    // Monaryo'nun askıya alınan işlevleri ana iş parçacığı açısından güvenlidir (ağ IO'da, Billing akışı Main'de).
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    @Volatile
    private var monaryo: Monaryo? = null

    @Volatile
    private var offerings: Offerings? = null

    /** Yerleşimle okunan teklifler; geçerli teklif listesinin yerini almaz, yalnız paketlerin bulunması için tutulur. */
    @Volatile
    private var placementOfferings: Map<String, Offering> = emptyMap()

    private var observeJob: Job? = null

    /** Açık akışın yanıt bekleyen bildirim izni istekleri: istek kimliği → akışa sonuç bildiren geri çağrı. */
    private val flowNotificationRequests = ConcurrentHashMap<String, FlowNotificationCompletion>()

    override fun getName(): String = NAME

    override fun configure(
        apiKey: String,
        appUserId: String?,
        baseUrl: String?,
        consumableProductIds: ReadableArray,
        entitlementVerification: String,
        signingPublicKeys: ReadableArray,
        useTestStore: Boolean,
        observerMode: Boolean,
        androidStore: String,
        // App Store'dan başlatılan satın alma yalnız iOS'tadır.
        handlesPurchaseIntents: Boolean,
        offlinePurchaseAccess: Boolean?,
        promise: Promise,
    ) {
        try {
            val consumables = (0 until consumableProductIds.size())
                .mapNotNull { consumableProductIds.getString(it) }
                .toSet()
            val keys = (0 until signingPublicKeys.size()).mapNotNull { signingPublicKeys.getString(it) }
            val verificationMode = when (entitlementVerification) {
                "disabled" -> EntitlementVerificationMode.DISABLED
                "informational" -> EntitlementVerificationMode.INFORMATIONAL
                "enforced" -> EntitlementVerificationMode.ENFORCED
                else -> throw IllegalArgumentException("entitlementVerification geçersiz: $entitlementVerification")
            }
            val instance = Monaryo.configure(
                context = reactApplicationContext,
                apiKey = apiKey,
                appUserId = appUserId,
                baseUrl = baseUrl,
                consumableProductIds = consumables,
                entitlementVerification = verificationMode,
                signingPublicKeys = keys,
                useTestStore = useTestStore,
                observerMode = observerMode,
                store = Store.fromValue(androidStore),
                offlinePurchaseAccess = offlinePurchaseAccess,
            )
            synchronized(this) {
                monaryo = instance
                offerings = null
                placementOfferings = emptyMap()
                observeJob?.cancel()
                observeJob = scope.launch {
                    instance.customerInfoFlow.filterNotNull().collect { info ->
                        emitOnCustomerInfoUpdated(BridgeJson.customerInfo(info).toString())
                    }
                }
            }
            promise.resolve(null)
        } catch (e: Throwable) {
            reject(promise, e)
        }
    }

    override fun isConfigured(): Boolean = monaryo != null

    /** `Monaryo.logLevel` değerini ayarlar; `configure` çağrısından önce de kullanılabilir. */
    override fun setLogLevel(level: String, promise: Promise) {
        val logLevel = LogLevel.fromValue(level)
        if (logLevel == null) {
            promise.reject(
                VALIDATION_FAILED,
                "Geçersiz günlük düzeyi: $level",
                Arguments.createMap().apply { putString("code", VALIDATION_FAILED) },
            )
            return
        }
        Monaryo.logLevel = logLevel
        promise.resolve(null)
    }

    override fun getAppUserId(promise: Promise) {
        run(promise) { it.appUserId }
    }

    override fun isAnonymous(promise: Promise) {
        run(promise) { it.isAnonymous }
    }

    override fun getCustomerInfo(forceRefresh: Boolean, promise: Promise) {
        run(promise) { BridgeJson.customerInfo(it.getCustomerInfo(forceRefresh)).toString() }
    }

    override fun getOfferings(placement: String?, promise: Promise) {
        run(promise) { BridgeJson.offerings(loadOfferings(it, placement)).toString() }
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

    override fun purchasePackage(offeringIdentifier: String, packageIdentifier: String, offerJson: String?, promise: Promise) {
        run(promise) { instance ->
            val offer = offerJson?.let(BridgeJson::offer)
            val pkg = findPackage(instance, offeringIdentifier, packageIdentifier)
            val activity = reactApplicationContext.currentActivity
                ?: throw MonaryoException(MonaryoException.STORE_PROBLEM, "Satın alma için etkin bir Activity yok.")
            val result = if (offer != null) instance.purchase(activity, pkg, offer) else instance.purchase(activity, pkg)
            BridgeJson.purchaseResult(result, pkg).toString()
        }
    }

    override fun changeSubscription(
        offeringIdentifier: String,
        packageIdentifier: String,
        replacementMode: String,
        oldProductId: String?,
        promise: Promise,
    ) {
        run(promise) { instance ->
            val mode = SubscriptionReplacementMode.fromValue(replacementMode)
            val pkg = findPackage(instance, offeringIdentifier, packageIdentifier)
            val activity = reactApplicationContext.currentActivity
                ?: throw MonaryoException(MonaryoException.STORE_PROBLEM, "Satın alma için etkin bir Activity yok.")
            BridgeJson.purchaseResult(instance.changeSubscription(activity, pkg, mode, oldProductId), pkg).toString()
        }
    }

    override fun recordPurchase(requestJson: String, promise: Promise) {
        run(promise) { instance ->
            val request = JSONObject(requestJson)
            // Amazon satın alması makbuz kimliği ve Amazon kullanıcı kimliğiyle bildirilir (recordAmazonPurchase).
            if (request.has("receiptId")) {
                return@run BridgeJson.customerInfo(
                    instance.recordAmazonPurchase(
                        receiptId = request.getString("receiptId"),
                        amazonUserId = request.getString("amazonUserId"),
                        priceMicros = if (request.isNull("priceMicros")) null else request.getLong("priceMicros"),
                        currency = BridgeJson.optionalString(request, "currency"),
                        presentedOfferingId = BridgeJson.optionalString(request, "presentedOfferingId"),
                    ),
                ).toString()
            }
            BridgeJson.customerInfo(
                instance.recordPurchase(
                    productId = request.getString("productId"),
                    purchaseToken = BridgeJson.optionalString(request, "purchaseToken")
                        ?: throw MonaryoException(MonaryoException.VALIDATION_FAILED, "Android'de recordPurchase purchaseToken ister."),
                    isSubscription = if (request.isNull("isSubscription")) null else request.getBoolean("isSubscription"),
                    presentedOfferingId = BridgeJson.optionalString(request, "presentedOfferingId"),
                ),
            ).toString()
        }
    }

    override fun getOffers(productId: String?, promise: Promise) {
        run(promise) { BridgeJson.offers(it.getOffers(productId)).toString() }
    }

    override fun presentOfferCodeRedemption(offerJson: String?, promise: Promise) {
        run(promise) { instance ->
            val offer = offerJson?.let(BridgeJson::offer) ?: throw MonaryoException(
                MonaryoException.VALIDATION_FAILED,
                "Android'de teklif kodu için getOffers() sonucundaki bir offer_code teklifi gerekir.",
            )
            val activity = reactApplicationContext.currentActivity
                ?: throw MonaryoException(PRESENTATION_UNAVAILABLE, "Teklif kodu adresini açmak için etkin bir Activity yok.")
            withContext(Dispatchers.Main) { instance.redeemOfferCode(activity, offer) }
            null
        }
    }

    override fun presentPaywall(offeringIdentifier: String?, placement: String?, promise: Promise) {
        runPresentation(promise) { instance ->
            // Kimlik verilmezse SDK geçerli (current) ya da yerleşimin teklifini kendisi yükler.
            val offering: Offering? = offeringIdentifier?.let { id ->
                (offerings?.get(id)?.takeIf { placement == null } ?: loadOfferings(instance, placement)[id])
                    ?: return@runPresentation BridgeJson.presentationError(
                        PAYWALL_UNAVAILABLE,
                        "'$id' teklifi bulunamadı.",
                    )
            }
            val activity = reactApplicationContext.currentActivity
                ?: return@runPresentation noActivity()
            BridgeJson.presentation(
                awaitPresentation { listener ->
                    if (offering == null && placement != null) {
                        instance.presentPaywallForPlacement(activity, placement, listener)
                    } else {
                        instance.presentPaywall(activity, offering, listener)
                    }
                },
            )
        }
    }

    override fun presentCustomerCenter(optionsJson: String, promise: Promise) {
        runPresentation(promise) { instance ->
            val options = BridgeJson.customerCenterOptions(optionsJson)
            val activity = reactApplicationContext.currentActivity
                ?: return@runPresentation noActivity()
            BridgeJson.presentation(awaitPresentation { listener -> instance.presentCustomerCenter(activity, options, listener) })
        }
    }

    /**
     * Karşılama akışını indirir ve tam ekran gösterir (sözleşme 7.4). Akış kapanınca `{ status, answers, lastScreenId }`
     * ile çözülür; indirme ve gösterim hataları `status: "error"` olarak döner. [handlesNotifications] doğruysa bildirim
     * izni JS'teki geri çağrıya bırakılır; değilse akış hemen sürer.
     */
    override fun presentFlow(flowId: String, handlesNotifications: Boolean, promise: Promise) {
        run(promise) { instance ->
            val activity = reactApplicationContext.currentActivity
                ?: return@run BridgeJson.flowError(PRESENTATION_UNAVAILABLE, "Akışı göstermek için etkin bir Activity yok.").toString()
            val options = if (handlesNotifications) {
                FlowOptions(onRequestNotifications = { _, completion -> requestFlowNotifications(completion) })
            } else {
                FlowOptions()
            }
            val result = withContext(Dispatchers.Main) {
                suspendCancellableCoroutine<FlowPresentationResult> { continuation ->
                    instance.presentFlow(activity, flowId, options) { result ->
                        if (continuation.isActive) continuation.resume(result)
                    }
                }
            }
            // Akış izin beklenirken kapandıysa yanıtsız kalan istek bırakılır.
            flowNotificationRequests.clear()
            BridgeJson.flow(result).toString()
        }
    }

    /** Yayındaki akışı indirir (sözleşme 3.13.1): `{ id, version, document }`; belge sunucunun gönderdiği haliyle. */
    override fun getFlow(flowId: String, promise: Promise) {
        run(promise) { instance ->
            val flow = instance.getFlow(flowId)
            JSONObject()
                .put("id", flow.id)
                .put("version", flow.version)
                .put("document", JSONObject(flow.documentJson))
                .toString()
        }
    }

    override fun resolveFlowNotifications(requestId: String, granted: Boolean) {
        flowNotificationRequests.remove(requestId)?.complete(granted)
    }

    /** Bildirim iznini JS'teki `onRequestNotifications` geri çağrısına sorar; yanıt [resolveFlowNotifications] ile gelir. */
    private fun requestFlowNotifications(completion: FlowNotificationCompletion) {
        val requestId = UUID.randomUUID().toString()
        flowNotificationRequests[requestId] = completion
        emitOnFlowNotificationsRequested(requestId)
    }

    /** `syncWithAppStore` yalnız iOS'ta anlamlıdır (`AppStore.sync()`); Play'de geri yükleme zaten cihazdaki satın almaları tarar. */
    override fun restorePurchases(syncWithAppStore: Boolean, promise: Promise) {
        run(promise) { BridgeJson.customerInfo(it.restorePurchases()).toString() }
    }

    /** Play'in işlemle ilgili uygulama içi iletilerini etkin Activity ile gösterir; sonucu SDK kendisi işler. */
    override fun showInAppMessages(promise: Promise) {
        run(promise) { instance ->
            val activity = reactApplicationContext.currentActivity
                ?: throw MonaryoException(PRESENTATION_UNAVAILABLE, "Uygulama içi iletileri göstermek için etkin bir Activity yok.")
            instance.showInAppMessages(activity)
            null
        }
    }

    /** App Store iletilerini bekletmek iOS'a özgüdür; Play iletileri zaten yalnız istendiğinde gösterilir. */
    override fun deferStoreMessages(promise: Promise) {
        promise.resolve(null)
    }

    /** App Store'dan başlatılan satın alma yalnız iOS'tadır; Android'de bekleyen karar olmaz. */
    override fun resolvePurchaseIntent(requestId: String, decision: String) = Unit

    override fun purchaseIntent(productIdentifier: String, promise: Promise) {
        promise.reject(
            UNSUPPORTED_PLATFORM,
            "purchaseIntent yalnız iOS'ta kullanılır.",
            Arguments.createMap().apply { putString("code", UNSUPPORTED_PLATFORM) },
        )
    }

    override fun logIn(appUserId: String, promise: Promise) {
        run(promise) { BridgeJson.logInResult(it.logIn(appUserId)).toString() }
    }

    override fun logOut(promise: Promise) {
        run(promise) { instance ->
            offerings = null
            placementOfferings = emptyMap()
            BridgeJson.customerInfo(instance.logOut()).toString()
        }
    }

    override fun redeemWebPurchase(codeOrUrl: String, promise: Promise) {
        run(promise) { BridgeJson.customerInfo(it.redeemWebPurchase(codeOrUrl)).toString() }
    }

    override fun purchaseOnWeb(offeringIdentifier: String, packageIdentifier: String, couponCode: String?, promise: Promise) {
        run(promise) { instance ->
            val pkg = findPackage(instance, offeringIdentifier, packageIdentifier)
            val activity = reactApplicationContext.currentActivity
                ?: throw MonaryoException(MonaryoException.STORE_PROBLEM, "Web ödemesi için etkin bir Activity yok.")
            BridgeJson.customerInfo(instance.purchaseOnWeb(activity, pkg, couponCode)).toString()
        }
    }

    override fun isWebPurchaseAvailable(offeringIdentifier: String, packageIdentifier: String, promise: Promise) {
        run(promise) { instance -> instance.isWebPurchaseAvailable(findPackage(instance, offeringIdentifier, packageIdentifier)) }
    }

    override fun getWallet(promise: Promise) {
        run(promise) { BridgeJson.wallet(it.getWallet()).toString() }
    }

    override fun getWalletTransactions(queryJson: String, promise: Promise) {
        run(promise) { instance ->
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
    override fun spendCurrency(requestJson: String, promise: Promise) {
        run(promise) { instance ->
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

    override fun setAttributes(attributesJson: String, promise: Promise) {
        run(promise) { instance ->
            val attributes = BridgeJson.attributes(attributesJson)
            BridgeJson.setAttributesResult(instance.setAttributes(attributes)).toString()
        }
    }

    override fun collectAppleAdsAttribution(promise: Promise) {
        promise.reject(
            UNSUPPORTED_PLATFORM,
            "Apple Ads kaynağı yalnız iOS'ta okunur.",
            Arguments.createMap().apply { putString("code", UNSUPPORTED_PLATFORM) },
        )
    }

    /** Paywall metinlerindeki `{{custom.ad}}` değerleri; ad ve uzunluk denetimi yerel SDK'dadır. */
    override fun setPaywallVariables(variablesJson: String, promise: Promise) {
        run(promise) { instance ->
            instance.setPaywallVariables(BridgeJson.paywallVariables(variablesJson))
            null
        }
    }

    override fun invalidate() {
        flowNotificationRequests.clear()
        scope.cancel()
        super.invalidate()
    }

    /**
     * Hazır ekran işlemi: yapılandırılmamış SDK dışındaki bütün hatalar promise'i reddetmez, `error` sonucuyla
     * çözer (JS tarafı tek tip `PresentationResult` bekler).
     */
    private fun runPresentation(promise: Promise, operation: suspend (Monaryo) -> JSONObject) {
        run(promise) { instance ->
            try {
                operation(instance).toString()
            } catch (e: CancellationException) {
                throw e
            } catch (e: MonaryoException) {
                BridgeJson.presentationError(e.code, e.message, e.status, e.traceId).toString()
            } catch (e: Exception) {
                BridgeJson.presentationError(UNKNOWN_ERROR, e.message).toString()
            }
        }
    }

    /** Modal sunumu ana iş parçacığında başlatır ve dinleyici sonucu bildirene kadar bekler. */
    private suspend fun awaitPresentation(start: (PresentationResultListener) -> Unit): PresentationResult =
        withContext(Dispatchers.Main) {
            suspendCancellableCoroutine { continuation ->
                start { result -> if (continuation.isActive) continuation.resume(result) }
            }
        }

    private fun noActivity(): JSONObject =
        BridgeJson.presentationError(PRESENTATION_UNAVAILABLE, "Ekranı göstermek için etkin bir Activity yok.")

    /** Yapılandırılmış örnekle işlemi eşyordamda çalıştırır ve promise'i sonuçlandırır. */
    private fun run(promise: Promise, operation: suspend (Monaryo) -> Any?) {
        val instance = monaryo
        if (instance == null) {
            promise.reject(
                NOT_CONFIGURED,
                "Önce Monaryo.configure({ apiKey }) çağrılmalıdır.",
                Arguments.createMap().apply { putString("code", NOT_CONFIGURED) },
            )
            return
        }
        scope.launch {
            try {
                promise.resolve(operation(instance))
            } catch (e: CancellationException) {
                reject(promise, e)
                throw e
            } catch (e: Throwable) {
                reject(promise, e)
            }
        }
    }

    private fun reject(promise: Promise, error: Throwable) {
        val userInfo = Arguments.createMap()
        val code: String
        when (error) {
            is MonaryoException -> {
                code = error.code
                error.status?.let { userInfo.putInt("status", it) }
                error.traceId?.let { userInfo.putString("traceId", it) }
                if (error.fields.isNotEmpty()) {
                    userInfo.putMap("fields", Arguments.createMap().apply { error.fields.forEach { (k, v) -> putString(k, v) } })
                }
                // Mağaza kaynaklı hatanın nedeni ve ham mağaza kodu (sözleşme 7.5); `code` değişmez.
                error.failureReason?.let { userInfo.putString("failureReason", it) }
                error.storeCode?.let { userInfo.putString("storeCode", it) }
            }
            // `Monaryo.configure` geçersiz baseUrl için IllegalArgumentException fırlatır.
            is IllegalArgumentException -> code = CONFIGURATION_ERROR
            else -> code = UNKNOWN_ERROR
        }
        userInfo.putString("code", code)
        promise.reject(code, error.message ?: code, error, userInfo)
    }

    companion object {
        const val NAME: String = NativeMonaryoReactNativeSpec.NAME
        private const val NOT_CONFIGURED = "not_configured"
        private const val CONFIGURATION_ERROR = "configuration_error"
        private const val UNKNOWN_ERROR = "unknown_error"
        private const val VALIDATION_FAILED = "validation_failed"
        private const val UNSUPPORTED_PLATFORM = "unsupported_platform"
        private const val PRESENTATION_UNAVAILABLE = "presentation_unavailable"
        private const val PAYWALL_UNAVAILABLE = "paywall_unavailable"
    }
}
