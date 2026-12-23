package com.monaryo.kmp.internal

import com.monaryo.kmp.AndroidStore
import com.monaryo.kmp.AppleAdsAttributionStatus
import com.monaryo.kmp.AttConsentStatus
import com.monaryo.kmp.CustomerCenterOptions
import com.monaryo.kmp.CustomerCenterResult
import com.monaryo.kmp.CustomerInfo
import com.monaryo.kmp.EntitlementVerificationMode
import com.monaryo.kmp.FlowOptions
import com.monaryo.kmp.FlowResult
import com.monaryo.kmp.MonaryoFlow
import com.monaryo.kmp.LogInResult
import com.monaryo.kmp.LogLevel
import com.monaryo.kmp.MonaryoErrorCode
import com.monaryo.kmp.MonaryoException
import com.monaryo.kmp.Offerings
import com.monaryo.kmp.Package
import com.monaryo.kmp.PaywallResult
import com.monaryo.kmp.PurchaseResult
import com.monaryo.kmp.SetAttributesResult
import com.monaryo.kmp.StoreOffer
import com.monaryo.kmp.StorePurchaseIntent
import com.monaryo.kmp.SubscriptionReplacementMode
import com.monaryo.kmp.Wallet
import com.monaryo.kmp.WalletOperation
import com.monaryo.kmp.WalletTransactionPage
import kotlinx.atomicfu.locks.SynchronizedObject
import kotlinx.atomicfu.locks.synchronized
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.cancelChildren
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonObjectBuilder
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import kotlin.uuid.ExperimentalUuidApi
import kotlin.uuid.Uuid

/**
 * Platformdan bağımsız SDK çekirdeği: doğrulama, yapılandırma sırası, satın alma kilidi, önbellekteki
 * [CustomerInfo] ve tekilleştirilmiş değişiklik bildirimi. [com.monaryo.kmp.Monaryo] cephesi her yapılandırmada
 * yeni bir örnek oluşturur; testler sahte [NativeBridge] ile doğrudan örnek kurar.
 *
 * @param onCustomerInfoChanged İçerik değiştiğinde (yalnız `requestedAt` farkı sayılmaz) çağrılır.
 */
internal class MonaryoClient(bridge: NativeBridge, private val onCustomerInfoChanged: (CustomerInfo) -> Unit) {
    private val lock = SynchronizedObject()
    private val channel = BridgeChannel(bridge, ::onBridgeCustomerInfo)
    private var configuration: CompletableDeferred<Unit>? = null
    private var cached: CustomerInfo? = null
    private var purchaseInFlight = false
    private var flowInFlight = false
    private var detached = false

    val platformName: String get() = channel.platformName

    val isConfigured: Boolean get() = synchronized(lock) { configuration != null }

    /** Son bilinen abone bilgisi; henüz alınmadıysa `null`. */
    val cachedCustomerInfo: CustomerInfo? get() = synchronized(lock) { cached }

    /** Bekleyen köprü çağrısı sayısı (testler için). */
    val pendingCallCount: Int get() = channel.pendingCount

    /** Yeniden yapılandırmada eski örneği susturur; geç gelen bildirimleri yayımlamaz. */
    fun detach() {
        synchronized(lock) { detached = true }
    }

    // Yapılandırma

    /**
     * Yerel SDK'yı [configureArgs] ile doğrulanmış argümanlarla başlatır. Yapılandırma sürerken yapılan diğer
     * çağrılar bitmesini bekler.
     */
    suspend fun configure(args: JsonObject, purchaseIntentListener: ((StorePurchaseIntent) -> Unit)? = null) {
        val completion = CompletableDeferred<Unit>()
        synchronized(lock) {
            cached = null
            configuration = completion
        }
        // Dinleyici yerel yapılandırmadan önce kaydedilir: App Store niyeti yapılandırmanın hemen ardından gelebilir.
        channel.setPurchaseIntentHandler(purchaseIntentListener?.let { listener -> { json -> onBridgePurchaseIntent(json, listener) } })
        try {
            guard { channel.call("configure", args) }
            completion.complete(Unit)
        } catch (error: Throwable) {
            // Bekleyen çağrılar aynı hatayı görür; iptal de bekleyenlere hata olarak yansır.
            completion.completeExceptionally(
                error as? MonaryoException
                    ?: MonaryoException(MonaryoErrorCode.UNKNOWN_ERROR, "Monaryo: yapılandırma iptal edildi.", cause = error),
            )
            throw error
        }
    }

    // Kimlik

    suspend fun getAppUserId(): String = expectString(call("getAppUserId"), "getAppUserId")

    suspend fun isAnonymous(): Boolean =
        (call("isAnonymous") as? JsonPrimitive)?.takeIf { !it.isString }?.booleanOrNull
            ?: throw MonaryoException(MonaryoErrorCode.UNEXPECTED_RESPONSE, "Monaryo: isAnonymous mantıksal değer döndürmedi.")

    suspend fun logIn(appUserId: String): LogInResult {
        Validation.appUserId(appUserId)
        val result = ModelParser.parseLogInResult(callForString("logIn") { put("appUserId", appUserId) })
        remember(result.customerInfo)
        return result
    }

    suspend fun logOut(): CustomerInfo = remember(ModelParser.parseCustomerInfo(callForString("logOut")))

    suspend fun redeemWebPurchase(codeOrUrl: String): CustomerInfo {
        val code = Validation.webRedemptionCode(codeOrUrl)
        return remember(ModelParser.parseCustomerInfo(callForString("redeemWebPurchase") { put("codeOrUrl", code) }))
    }

    // Uygulamadan web ödemesi (sözleşme 3.11.7)

    suspend fun isWebPurchaseAvailable(pkg: Package): Boolean =
        (call("isWebPurchaseAvailable", packageArgs(pkg)) as? JsonPrimitive)?.takeIf { !it.isString }?.booleanOrNull
            ?: throw MonaryoException(MonaryoErrorCode.UNEXPECTED_RESPONSE, "Monaryo: isWebPurchaseAvailable mantıksal değer döndürmedi.")

    suspend fun purchaseOnWeb(pkg: Package, couponCode: String?): CustomerInfo {
        ready()
        synchronized(lock) {
            if (purchaseInFlight) {
                throw MonaryoException(MonaryoErrorCode.PURCHASE_IN_PROGRESS, "Monaryo: başka bir satın alma sürüyor.")
            }
            purchaseInFlight = true
        }
        try {
            // Kupon boşlukları kırpılarak, boşsa hiç gönderilmez (sözleşme 3.11.2); yerel SDK da aynı kuralı uygular.
            val args = buildJsonObject {
                packageArgs(pkg).forEach { (key, value) -> put(key, value) }
                couponCode?.trim()?.takeIf { it.isNotEmpty() }?.let { put("couponCode", it) }
            }
            return remember(ModelParser.parseCustomerInfo(expectString(call("purchaseOnWeb", args), "purchaseOnWeb")))
        } finally {
            synchronized(lock) { purchaseInFlight = false }
        }
    }

    private fun packageArgs(pkg: Package): JsonObject = buildJsonObject {
        put("offeringIdentifier", pkg.offeringIdentifier)
        put("packageIdentifier", pkg.identifier)
    }

    // Abone bilgisi, teklifler, satın alma

    suspend fun getCustomerInfo(forceRefresh: Boolean): CustomerInfo =
        remember(ModelParser.parseCustomerInfo(callForString("getCustomerInfo") { put("forceRefresh", forceRefresh) }))

    suspend fun getOfferings(placement: String?): Offerings {
        val key = Validation.placement(placement)
        return ModelParser.parseOfferings(callForString("getOfferings") { key?.let { put("placement", it) } })
    }

    suspend fun purchase(pkg: Package, offer: StoreOffer?): PurchaseResult =
        purchaseWith(if (offer == null) "purchasePackage" else "purchasePackageWithOffer", pkg) {
            offer?.let { put("offer", ModelParser.offerToJson(it)) }
        }

    suspend fun changeSubscription(pkg: Package, replacementMode: SubscriptionReplacementMode, oldProductId: String?): PurchaseResult =
        purchaseWith("changeSubscription", pkg) {
            put("replacementMode", replacementMode.value)
            oldProductId?.let { put("oldProductId", it) }
        }

    suspend fun recordPurchase(
        productId: String,
        transactionId: String?,
        purchaseToken: String?,
        isSubscription: Boolean?,
        presentedOfferingId: String?,
    ): CustomerInfo {
        Validation.recordPurchase(platformName, productId, transactionId, purchaseToken)
        val json = callForString("recordPurchase") {
            put("productId", productId)
            transactionId?.let { put("transactionId", it) }
            purchaseToken?.let { put("purchaseToken", it) }
            isSubscription?.let { put("isSubscription", it) }
            presentedOfferingId?.let { put("presentedOfferingId", it) }
        }
        return remember(ModelParser.parseCustomerInfo(json))
    }

    suspend fun recordAmazonPurchase(
        receiptId: String,
        amazonUserId: String,
        priceMicros: Long?,
        currency: String?,
        presentedOfferingId: String?,
    ): CustomerInfo {
        if (platformName == IOS) {
            throw MonaryoException(
                MonaryoErrorCode.UNSUPPORTED_PLATFORM,
                "Monaryo: recordAmazonPurchase yalnız Android'de kullanılır; Amazon Appstore iOS'ta yoktur.",
            )
        }
        Validation.recordAmazonPurchase(receiptId, amazonUserId, priceMicros, currency)
        val json = callForString("recordAmazonPurchase") {
            put("receiptId", receiptId)
            put("amazonUserId", amazonUserId)
            priceMicros?.let { put("priceMicros", it) }
            currency?.let { put("currency", it) }
            presentedOfferingId?.let { put("presentedOfferingId", it) }
        }
        return remember(ModelParser.parseCustomerInfo(json))
    }

    /**
     * Ertelenen App Store satın almasını (iOS `PurchaseIntent`) başlatır. Niyet yerel köprüde ürün kimliğiyle saklıdır;
     * başarılı satın almada silinir.
     */
    suspend fun purchase(intent: StorePurchaseIntent): PurchaseResult {
        if (platformName != IOS) {
            throw MonaryoException(
                MonaryoErrorCode.UNSUPPORTED_PLATFORM,
                "Monaryo: App Store'dan başlatılan satın alma (yalnız iOS) bu platformda ($platformName) desteklenmiyor.",
            )
        }
        return purchaseWith("purchaseIntent") { put("productIdentifier", intent.productIdentifier) }
    }

    private suspend fun purchaseWith(method: String, pkg: Package, build: JsonObjectBuilder.() -> Unit): PurchaseResult =
        purchaseWith(method) {
            put("offeringIdentifier", pkg.offeringIdentifier)
            put("packageIdentifier", pkg.identifier)
            build()
        }

    private suspend fun purchaseWith(method: String, build: JsonObjectBuilder.() -> Unit): PurchaseResult {
        ready()
        synchronized(lock) {
            if (purchaseInFlight) {
                throw MonaryoException(MonaryoErrorCode.PURCHASE_IN_PROGRESS, "Monaryo: başka bir satın alma sürüyor.")
            }
            purchaseInFlight = true
        }
        try {
            val result = ModelParser.parsePurchaseResult(callForString(method, build))
            remember(result.customerInfo)
            return result
        } finally {
            synchronized(lock) { purchaseInFlight = false }
        }
    }

    /** [syncWithAppStore] yalnız iOS köprüsünde kullanılır (`AppStore.sync()`); Android köprüsü yok sayar. */
    suspend fun restorePurchases(syncWithAppStore: Boolean): CustomerInfo =
        remember(ModelParser.parseCustomerInfo(callForString("restorePurchases") { put("syncWithAppStore", syncWithAppStore) }))

    suspend fun syncPurchases(): CustomerInfo = remember(ModelParser.parseCustomerInfo(callForString("syncPurchases")))

    suspend fun getOffers(productId: String?): List<StoreOffer> {
        val trimmed = productId?.trim()?.takeIf { it.isNotEmpty() }
        return ModelParser.parseOffers(callForString("getOffers") { trimmed?.let { put("productId", it) } })
    }

    suspend fun presentOfferCodeRedemption(offer: StoreOffer?) {
        call("presentOfferCodeRedemption", buildJsonObject { offer?.let { put("offer", ModelParser.offerToJson(it)) } })
    }

    // Günlük düzeyi ve uygulama içi iletiler

    /** Günlük düzeyini yerel SDK'ya iletir; sonuç beklenmez. */
    fun setLogLevel(level: LogLevel) {
        channel.post("setLogLevel", buildJsonObject { put("level", level.value) })
    }

    /**
     * Play'in işlemle ilgili uygulama içi iletilerini gösterir. Yalnız Android köprüsüne iletilir; iOS'ta bir şey yapmaz.
     * Yapılandırma bitmediyse ya da etkin `Activity` yoksa yerel köprü çağrıyı sessizce yok sayar.
     */
    /** Android'de Play iletilerini, iOS'ta [deferStoreMessages] ile bekletilen App Store iletilerini gösterir. */
    fun showInAppMessages() {
        channel.post("showInAppMessages")
    }

    /** iOS'ta App Store iletilerini [showInAppMessages] çağrılana kadar bekletir; Android'de karşılığı yoktur. */
    fun deferStoreMessages() {
        if (platformName == IOS) channel.post("deferStoreMessages")
    }

    // Yerel paywall ve Customer Center

    suspend fun setPaywallVariables(variables: Map<String, String>) {
        ready()
        call(
            "setPaywallVariables",
            buildJsonObject { put("variables", JsonObject(variables.mapValues { JsonPrimitive(it.value) })) },
        )
    }

    /**
     * Paywall'u gösterir ve kapandığında sonucu döndürür. Gösterim hataları fırlatılmaz, [PaywallResult.Error]
     * olur (yalnız yapılandırma eksikliği fırlatılır). Satın alma ve geri yüklemede önbellek ve Flow güncellenir.
     */
    suspend fun presentPaywall(offeringId: String?, placement: String?): PaywallResult {
        val key = Validation.placement(placement)
        ready()
        val trimmed = offeringId?.trim()?.takeIf { it.isNotEmpty() }
        val result = try {
            ModelParser.parsePaywallResult(
                callForString("presentPaywall") {
                    trimmed?.let { put("offeringIdentifier", it) }
                    key?.let { put("placement", it) }
                },
            )
        } catch (error: MonaryoException) {
            PaywallResult.Error(error)
        }
        when (result) {
            is PaywallResult.Purchased -> remember(result.customerInfo)
            is PaywallResult.Restored -> remember(result.customerInfo)
            else -> Unit
        }
        return result
    }

    /** Customer Center'ı gösterir ve kapandığında sonucu döndürür; gösterim hataları [CustomerCenterResult.Error] olur. */
    suspend fun presentCustomerCenter(options: CustomerCenterOptions): CustomerCenterResult {
        ready()
        val result = try {
            ModelParser.parseCustomerCenterResult(
                callForString("presentCustomerCenter") { put("options", ModelParser.customerCenterOptionsToJson(options)) },
            )
        } catch (error: MonaryoException) {
            CustomerCenterResult.Error(error)
        }
        if (result is CustomerCenterResult.Restored) remember(result.customerInfo)
        return result
    }

    // Karşılama akışı (sözleşme 7.4)

    /** Yayındaki akışı indirir; önbelleğe alınmaz (sözleşme 3.13.1). */
    suspend fun getFlow(flowId: String): MonaryoFlow {
        Validation.flowId(flowId)
        ready()
        return ModelParser.parseFlow(callForString("getFlow") { put("flowId", flowId) })
    }

    /**
     * Akışı gösterir ve kapandığında sonucu döndürür. İndirme ve gösterim hataları fırlatılmaz, [FlowResult.Error]
     * olur (yalnız geçersiz kimlik ve yapılandırma eksikliği fırlatılır). Yanıtlar sunucuda `flow_answer`
     * olaylarından abone özniteliklerine yazılır; ayrıca [setAttributes] çağrılmaz.
     */
    suspend fun presentFlow(flowId: String, options: FlowOptions): FlowResult {
        Validation.flowId(flowId)
        ready()
        val busy = synchronized(lock) { flowInFlight.also { flowInFlight = true } }
        if (busy) {
            return FlowResult.Error(
                MonaryoException(MonaryoErrorCode.PRESENTATION_UNAVAILABLE, "Monaryo: başka bir akış zaten açık."),
            )
        }
        val onRequestNotifications = options.onRequestNotifications
        try {
            return coroutineScope {
                // İzin geri çağrısı bu kapsamda çalışır: akış kapanınca ya da çağrı iptal edilince o da iptal olur.
                val answering = this
                channel.setFlowNotificationsHandler(
                    onRequestNotifications?.let { callback ->
                        { requestId -> answering.launch { answerFlowNotifications(requestId, callback) } }
                    },
                )
                try {
                    ModelParser.parseFlowResult(
                        callForString("presentFlow") {
                            put("flowId", flowId)
                            put("handlesNotifications", onRequestNotifications != null)
                        },
                    )
                } catch (error: MonaryoException) {
                    FlowResult.Error(error)
                } finally {
                    channel.setFlowNotificationsHandler(null)
                    coroutineContext.cancelChildren()
                }
            }
        } finally {
            synchronized(lock) { flowInFlight = false }
        }
    }

    /** Uygulamanın izin sonucunu bekleyen akışa iletir; geri çağrı hata verirse izin verilmemiş sayılır. */
    private suspend fun answerFlowNotifications(requestId: String, callback: suspend () -> Boolean) {
        val granted = try {
            callback()
        } catch (error: CancellationException) {
            throw error
        } catch (_: Throwable) {
            false
        }
        try {
            guard {
                channel.call(
                    "resolveFlowNotifications",
                    buildJsonObject {
                        put("requestId", requestId)
                        put("granted", granted)
                    },
                )
            }
        } catch (_: MonaryoException) {
            // Akış bu arada kapandıysa yerel taraf isteği zaten izin verilmemiş olarak kapatmıştır.
        }
    }

    // Oyun cüzdanı (sözleşme 3.10)

    suspend fun getWallet(): Wallet = ModelParser.parseWallet(callForString("getWallet"))

    suspend fun getWalletTransactions(currency: String?, limit: Int?, cursor: String?): WalletTransactionPage {
        Validation.walletPage(currency, limit, cursor)
        return ModelParser.parseWalletTransactionPage(
            callForString("getWalletTransactions") {
                currency?.let { put("currency", it) }
                limit?.let { put("limit", it) }
                cursor?.let { put("cursor", it) }
            },
        )
    }

    /** Anahtar burada bir kez üretilir ve hataya eklenir; yerel SDK bütün denemelerde aynısını gönderir. */
    @OptIn(ExperimentalUuidApi::class)
    suspend fun spendCurrency(currency: String, amount: Long, reference: String?, idempotencyKey: String?): WalletOperation {
        val key = idempotencyKey ?: Uuid.random().toString()
        Validation.spend(currency, amount, key)
        ready()
        try {
            val json = callForString("spendCurrency") {
                put("currency", currency)
                put("amount", amount)
                reference?.let { put("reference", it) }
                put("idempotencyKey", key)
            }
            return ModelParser.parseWalletOperation(json)
        } catch (error: MonaryoException) {
            error.idempotencyKey = key
            throw error
        }
    }

    // Öznitelikler

    suspend fun setAttributes(attributes: Map<String, String?>): SetAttributesResult {
        val validated = Validation.attributes(attributes)
        val attributesJson = JsonObject(validated.mapValues { (_, value) -> value?.let(::JsonPrimitive) ?: JsonNull }).toString()
        return ModelParser.parseSetAttributesResult(callForString("setAttributes") { put("attributesJson", attributesJson) })
    }

    /** İtme jetonu anahtarı: iOS'ta `$apnsTokens`, Android'de `$fcmTokens`. */
    suspend fun setPushToken(token: String?): SetAttributesResult =
        setAttributes(mapOf((if (platformName == IOS) "\$apnsTokens" else "\$fcmTokens") to token))

    /** Reklam kimliği anahtarı: iOS'ta `$idfa`, Android'de `$gpsAdId`. */
    suspend fun setAdvertisingId(advertisingId: String?): SetAttributesResult =
        setAttributes(mapOf((if (platformName == IOS) "\$idfa" else "\$gpsAdId") to advertisingId))

    suspend fun setAttConsentStatus(status: AttConsentStatus): SetAttributesResult {
        if (platformName != IOS) {
            throw MonaryoException(
                MonaryoErrorCode.UNSUPPORTED_PLATFORM,
                "Monaryo: ATT izin durumu (yalnız iOS) bu platformda ($platformName) desteklenmiyor.",
            )
        }
        return setAttributes(mapOf("\$attConsentStatus" to status.value))
    }

    suspend fun collectAppleAdsAttribution(): AppleAdsAttributionStatus {
        if (platformName != IOS) {
            throw MonaryoException(
                MonaryoErrorCode.UNSUPPORTED_PLATFORM,
                "Monaryo: Apple Ads kaynağı (yalnız iOS) bu platformda ($platformName) desteklenmiyor.",
            )
        }
        return AppleAdsAttributionStatus.fromValue(callForString("collectAppleAdsAttribution"))
    }

    // İç işleyiş

    /** Yapılandırmanın bitmesini bekler; yapılandırılmadıysa `not_configured`, başarısız olduysa aynı hata. */
    private suspend fun ready() {
        val pending = synchronized(lock) { configuration }
            ?: throw MonaryoException(MonaryoErrorCode.NOT_CONFIGURED, "Monaryo: önce Monaryo.configure çağrılmalıdır.")
        pending.await()
    }

    private suspend fun call(method: String, args: JsonObject = JsonObject(emptyMap())): JsonElement {
        ready()
        return guard { channel.call(method, args) }
    }

    private suspend inline fun callForString(method: String, build: JsonObjectBuilder.() -> Unit = {}): String =
        expectString(call(method, buildJsonObject(build)), method)

    private fun expectString(value: JsonElement, method: String): String =
        (value as? JsonPrimitive)?.takeIf { it.isString }?.content
            ?: throw MonaryoException(MonaryoErrorCode.UNEXPECTED_RESPONSE, "Monaryo: $method metin döndürmedi.")

    /** Köprüden gelen beklenmeyen hataları tek tip [MonaryoException]'a çevirir; eşyordam iptali aynen iletilir. */
    private inline fun <T> guard(block: () -> T): T = try {
        block()
    } catch (error: MonaryoException) {
        throw error
    } catch (error: CancellationException) {
        throw error
    } catch (error: Throwable) {
        throw MonaryoException(MonaryoErrorCode.UNKNOWN_ERROR, "Monaryo: beklenmeyen hata: ${error.message}", cause = error)
    }

    private fun remember(info: CustomerInfo): CustomerInfo {
        publish(info)
        return info
    }

    private fun onBridgeCustomerInfo(json: String) {
        // Çözülemeyen bildirim yayımlanmaz; aynı veri sonraki çağrıda hata olarak görünür.
        val info = try {
            ModelParser.parseCustomerInfo(json)
        } catch (_: MonaryoException) {
            return
        }
        publish(info)
    }

    /** Yerel köprünün ertelediği App Store satın almasını uygulamanın dinleyicisine iletir. */
    private fun onBridgePurchaseIntent(json: String, listener: (StorePurchaseIntent) -> Unit) {
        if (synchronized(lock) { detached }) return
        // Çözülemeyen bildirim yok sayılır; dinleyicinin hatası yerel iş parçacığına sızdırılmaz.
        val intent = try {
            ModelParser.parsePurchaseIntent(json)
        } catch (_: MonaryoException) {
            return
        }
        try {
            listener(intent)
        } catch (_: Throwable) {
        }
    }

    /** İçerik değiştiyse önbelleği günceller ve bildirir (yalnız `requestedAt` farkı bildirim üretmez). */
    private fun publish(info: CustomerInfo) {
        val changed = synchronized(lock) {
            if (detached) return
            val previous = cached
            cached = info
            previous == null || !previous.hasSameContent(info)
        }
        if (changed) onCustomerInfoChanged(info)
    }

    companion object {
        private const val IOS = "ios"
        private const val ANDROID = "android"

        /**
         * Yapılandırmayı doğrular ve köprü argümanlarını üretir. Hatalar köprü oluşturulmadan fırlatılır; gizli
         * anahtar yerel katmana hiç ulaşmaz.
         */
        fun configureArgs(
            apiKey: String,
            appUserId: String?,
            baseUrl: String?,
            entitlementVerification: EntitlementVerificationMode,
            signingPublicKeys: List<String>,
            useTestStore: Boolean,
            androidConsumableProductIds: Set<String>,
            observerMode: Boolean = false,
            androidStore: AndroidStore = AndroidStore.GOOGLE,
            logLevel: LogLevel = LogLevel.WARN,
            handlesPurchaseIntents: Boolean = false,
            offlinePurchaseAccess: Boolean? = null,
        ): JsonObject = buildJsonObject {
            if (observerMode && useTestStore) {
                throw MonaryoException(
                    MonaryoErrorCode.CONFIGURATION_ERROR,
                    "Monaryo: observerMode ve useTestStore birlikte kullanılamaz.",
                )
            }
            put("apiKey", Validation.apiKey(apiKey))
            appUserId?.let { put("appUserId", Validation.appUserId(it)) }
            Validation.baseUrl(baseUrl)?.let { put("baseUrl", it) }
            putJsonArray("consumableProductIds") {
                Validation.productIds(androidConsumableProductIds).forEach { add(JsonPrimitive(it)) }
            }
            put("entitlementVerification", entitlementVerification.value)
            putJsonArray("signingPublicKeys") {
                Validation.signingPublicKeys(signingPublicKeys).forEach { add(JsonPrimitive(it)) }
            }
            put("useTestStore", useTestStore)
            put("observerMode", observerMode)
            put("androidStore", androidStore.value)
            // Yerel SDK başlatılmadan önce uygulanır; yapılandırma günlükleri de bu düzeye uyar.
            put("logLevel", logLevel.value)
            // Doğruysa iOS köprüsü App Store'dan başlatılan satın almayı erteleyip dinleyiciye bildirir.
            put("handlesPurchaseIntents", handlesPurchaseIntents)
            // Verilmezse gönderilmez: varsayılanı doğrulama kipine göre yerel SDK seçer.
            offlinePurchaseAccess?.let { put("offlinePurchaseAccess", it) }
        }
    }
}
