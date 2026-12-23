package com.monaryo

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import com.android.billingclient.api.BillingClient.BillingResponseCode
import com.android.billingclient.api.Purchase
import com.monaryo.amazon.AmazonBillingClient
import com.monaryo.amazon.AmazonReceipt
import com.monaryo.amazon.InternalMonaryoApi
import com.monaryo.internal.AmazonModule
import com.monaryo.internal.AmazonPurchaseRequest
import com.monaryo.internal.AmazonStore
import com.monaryo.internal.CheckoutState
import com.monaryo.internal.WebCheckoutLauncher
import com.monaryo.internal.AndroidDeviceInfo
import com.monaryo.internal.AndroidLogger
import com.monaryo.internal.AttributeValidator
import com.monaryo.internal.BillingErrors
import com.monaryo.internal.BillingGateway
import com.monaryo.internal.CustomerCenterActions
import com.monaryo.internal.CustomerCenterConfig
import com.monaryo.internal.CustomerCenterEvent
import com.monaryo.internal.CustomerCenterEventDraft
import com.monaryo.internal.CustomerCenterTarget
import com.monaryo.internal.ConsumableCatalog
import com.monaryo.internal.CustomerInfoCache
import com.monaryo.internal.DeviceInfo
import com.monaryo.internal.EventDispatcher
import com.monaryo.internal.EventQueue
import com.monaryo.internal.FlowEvent
import com.monaryo.internal.FlowParser
import com.monaryo.internal.FlowSession
import com.monaryo.internal.GooglePurchaseRequest
import com.monaryo.internal.HttpClient
import com.monaryo.internal.IdentityManager
import com.monaryo.internal.KeyValueStore
import com.monaryo.internal.Logger
import com.monaryo.internal.MonaryoApi
import com.monaryo.internal.NoPlayBilling
import com.monaryo.internal.OfferingsCache
import com.monaryo.internal.PaywallEvent
import com.monaryo.internal.PaywallStateStore
import com.monaryo.internal.PaywallVariables
import com.monaryo.internal.PendingPurchaseStore
import com.monaryo.internal.RejectedPurchaseStore
import com.monaryo.internal.PlayBillingGateway
import com.monaryo.internal.ProductMatcher
import com.monaryo.internal.ProductType
import com.monaryo.internal.ProvisionalAccess
import com.monaryo.internal.PurchaseContext
import com.monaryo.internal.PurchaseEvent
import com.monaryo.internal.PurchaseEventType
import com.monaryo.internal.PurchaseFlowResult
import com.monaryo.internal.PurchaseReport
import com.monaryo.internal.QueuedEvent
import com.monaryo.internal.ReplacementModeSelector
import com.monaryo.internal.ResponseSignature
import com.monaryo.internal.ResponseVerifier
import com.monaryo.internal.ResponseVerifierFactory
import com.monaryo.internal.ResumeObserver
import com.monaryo.internal.SharedPreferencesStore
import com.monaryo.internal.SigningKey
import com.monaryo.internal.SigningKeyStore
import com.monaryo.internal.SubscriberResponse
import com.monaryo.internal.SubscriptionReplacement
import com.monaryo.internal.TestStore
import com.monaryo.internal.TestStorePurchaseRequest
import com.monaryo.internal.UnreportedPurchase
import com.monaryo.internal.UnreportedPurchaseStore
import com.monaryo.internal.UrlConnectionHttpClient
import com.monaryo.internal.WalletValidator
import com.monaryo.internal.WebRedemptionCode
import com.monaryo.internal.allowsProvisionalAccess
import com.monaryo.internal.rejectsTransaction
import java.net.URLEncoder
import java.security.MessageDigest
import java.util.Collections
import java.util.Date
import java.util.Locale
import java.util.UUID
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/**
 * Monaryo Android SDK'sının giriş noktası.
 *
 * ```
 * Monaryo.configure(context, apiKey = "mpk_...")
 * val info = Monaryo.shared.getCustomerInfo()
 * ```
 */
@OptIn(InternalMonaryoApi::class)
public class Monaryo internal constructor(
    apiKey: String,
    appUserId: String?,
    baseUrl: String,
    private val consumableProductIds: Set<String>,
    httpClient: HttpClient,
    private val billing: BillingGateway,
    store: KeyValueStore,
    private val logger: Logger,
    private val clock: () -> Long,
    sleeper: suspend (Long) -> Unit,
    private val scope: CoroutineScope,
    syncPendingPurchasesOnStart: Boolean,
    private val deviceInfo: DeviceInfo = DeviceInfo.NONE,
    /** İmzalı yanıt doğrulama kipi (sözleşme 3.7.3). */
    public val entitlementVerification: EntitlementVerificationMode = EntitlementVerificationMode.INFORMATIONAL,
    signingPublicKeys: List<SigningKey> = emptyList(),
    /** `true` ise satın almalar Test Store'a yazılır ve Play Billing çağrılmaz (sözleşme 3.9). */
    public val useTestStore: Boolean = false,
    /** `true` ise satın almayı, onaylamayı ve tüketmeyi uygulama yapar; SDK işlemleri yalnız bildirir. */
    public val observerMode: Boolean = false,
    /** Satın almaların yapıldığı mağaza: [Store.GOOGLE] (varsayılan) ya da [Store.AMAZON]. */
    public val billingStore: Store = Store.GOOGLE,
    /** Amazon istemcisini kurar; parametre, hiçbir çağrının beklemediği satın almada çalıştırılır. */
    amazonClientFactory: ((onUnclaimedPurchases: () -> Unit) -> AmazonBillingClient)? = null,
    startResumeObserver: ((onResume: () -> Unit) -> ResumeObserver?)? = null,
    /** `null` ise yalnız [EntitlementVerificationMode.INFORMATIONAL] kipinde açıktır (sözleşme 7.7). */
    offlinePurchaseAccess: Boolean? = null,
    /** Geçici hakkı olan satın almaların arka planda yeniden gönderimi; birim testleri gönderimi kendisi başlatır. */
    private val retriesProvisional: Boolean = true,
) {
    private val api = MonaryoApi(
        apiKey = apiKey,
        baseUrl = baseUrl,
        http = httpClient,
        sleeper = sleeper,
        logger = logger,
        verification = if (entitlementVerification == EntitlementVerificationMode.DISABLED) {
            null
        } else {
            ResponseVerifierFactory { fetchKeys ->
                ResponseVerifier(
                    mode = entitlementVerification,
                    embeddedKeys = signingPublicKeys,
                    keyStore = SigningKeyStore(store, logger),
                    fetchKeys = fetchKeys,
                    clock = clock,
                    logger = logger,
                )
            }
        },
    )
    private val identity = IdentityManager(store)
    private val cache = CustomerInfoCache(store, clock, logger)
    private val offeringsCache = OfferingsCache(store, logger)
    private val eventQueue = EventQueue(store, logger)
    private val eventDispatcher = EventDispatcher(api, eventQueue, clock, logger)
    private val pendingPurchases = PendingPurchaseStore(store, clock, logger)
    private val rejectedPurchases = RejectedPurchaseStore(store, clock, logger)
    private val unreportedPurchases = UnreportedPurchaseStore(store, clock, logger)
    private val consumables = ConsumableCatalog(store, logger, consumableProductIds)
    private val provisional = ProvisionalAccess(
        // `ENFORCED` yalnız sunucunun imzaladığı hakka güvenmeyi seçer; `DISABLED` kipinde eşleme doğrulanamaz.
        isEnabled = entitlementVerification != EntitlementVerificationMode.DISABLED && !observerMode && !useTestStore &&
            billingStore == Store.GOOGLE &&
            (offlinePurchaseAccess ?: (entitlementVerification == EntitlementVerificationMode.INFORMATIONAL)),
        store = store,
        clock = clock,
        logger = logger,
        isConsumable = consumables::contains,
        deviceInfo = deviceInfo,
        obfuscate = ::obfuscate,
    )
    private val provisionalRetryScheduled = AtomicBoolean(false)

    @Volatile
    private var lastProvisionalSyncAt = NEVER
    internal val paywallState = PaywallStateStore(store, clock)

    /** [setPaywallVariables] ile verilen, düz metne indirgenmiş değerler. */
    @Volatile
    internal var paywallVariables: Map<String, String> = emptyMap()
        private set

    /** Paywall görünürlük koşullarının karşılaştırdığı ülke; `getOfferings` isteğinde gönderilenle aynıdır. */
    internal val paywallCountry: String? get() = deviceInfo.country
    private val identityMutex = Mutex()
    private val purchaseMutex = Mutex()
    private val backgroundSyncMutex = Mutex()

    /** Bu oturumda Monaryo'nun doğruladığı ya da kalıcı olarak reddettiği Play jetonları; her taramada yeniden gönderilmez. */
    private val settledTokens: MutableSet<String> = Collections.synchronizedSet(mutableSetOf())
    private val lastForegroundSyncAt = AtomicLong(NEVER)

    /** Satın alma denemesi olaylarındaki `store` değeri (sözleşme 3.6.1). */
    private val purchaseEventStore: String = when {
        useTestStore -> Store.TEST.value
        billingStore == Store.AMAZON -> Store.AMAZON.value
        else -> Store.GOOGLE.value
    }

    /** Yalnız Amazon kipinde dolu; Test Store hiçbir mağazayı çağırmaz. */
    private val amazon: AmazonStore? = if (billingStore != Store.AMAZON || useTestStore) {
        null
    } else {
        AmazonStore(
            // Amazon dinleyicisi gözlemci kipinde uygulamanındır; istemci kurulmaz.
            client = if (observerMode) null else amazonClientFactory?.invoke { syncUnclaimedAmazonPurchases() },
            sender = ::postAmazonReceipt,
            logger = logger,
        )
    }
    private val resumeObserver: ResumeObserver?

    private val _customerInfo = MutableStateFlow<CustomerInfo?>(null)

    /** `CustomerInfo` her değiştiğinde yeni değer yayar; ilk değer önbellekteki bilgidir (yoksa `null`). */
    public val customerInfoFlow: StateFlow<CustomerInfo?> = _customerInfo.asStateFlow()

    /** Geçerli kullanıcı kimliği (anonimse `$anon:<uuid>`). */
    public val appUserId: String get() = identity.currentAppUserId

    /** Geçerli kullanıcının anonim olup olmadığı. */
    public val isAnonymous: Boolean get() = identity.isAnonymous

    init {
        require(!(useTestStore && observerMode)) {
            "observerMode ile useTestStore birlikte kullanılamaz: gözlemci kipinde SDK satın alma yapmaz."
        }
        require(billingStore == Store.GOOGLE || billingStore == Store.AMAZON) {
            "store yalnız Store.GOOGLE ya da Store.AMAZON olabilir (${billingStore.value})."
        }
        identity.configure(appUserId)
        _customerInfo.value = offlineCustomerInfo(identity.currentAppUserId)
        // Test Store kipinde Play Billing hiç kullanılmaz.
        if (!useTestStore) {
            scope.launch {
                billing.purchaseUpdates.collect { purchases -> handleExternalPurchases(purchases) }
            }
        }
        if (syncPendingPurchasesOnStart && !useTestStore) {
            // Açılışı izleyen ilk öne geliş aynı taramayı yinelemesin.
            lastForegroundSyncAt.set(clock())
            scope.launch { syncInBackground() }
        }
        scheduleProvisionalRetry()
        resumeObserver = if (useTestStore) null else startResumeObserver?.invoke(::onAppForeground)
        logger.info("Monaryo SDK $SDK_VERSION yapılandırıldı (mağaza: $purchaseEventStore, gözlemci kipi: $observerMode).")
        // Önceki oturumdan kalan olaylar aynı kimliklerle yeniden gönderilir.
        if (eventQueue.all().isNotEmpty()) scope.launch { eventDispatcher.flush() }
    }

    /**
     * Abonenin haklarını döndürür. Son başarılı yanıt 5 dakika boyunca önbellekten verilir;
     * ağ ya da sunucu geçici olarak erişilemezse önbellekteki değer döner. Kayıt üç günden eskiyse süresi dolmuş
     * haklar etkin sayılmaz.
     *
     * @param forceRefresh `true` ise taze önbellek yok sayılır ve sunucuya gidilir.
     */
    public suspend fun getCustomerInfo(forceRefresh: Boolean = false): CustomerInfo {
        val user = identity.currentAppUserId
        val cached = cache.load(user)
        if (!forceRefresh && cached != null && cache.isFresh(cached)) {
            syncProvisionalInBackground()
            return present(user, cached.info)
        }
        return try {
            // Önce bekleyen satın alma gönderilir ki yanıt onu da içersin. Ağ yoksa ikinci istek de bekletmesin.
            syncProvisional()?.let { if (it is MonaryoException.NetworkError) throw it }
            accept(user, api.getSubscriber(user))
        } catch (e: MonaryoException) {
            val info = (if (e.isTransient) offlineCustomerInfo(user) else null) ?: throw e
            logger.debug("CustomerInfo ağdan alınamadı (${e.code}); önbellekteki değer döndürülüyor.")
            // Süresi dolduğu için kapanan hak akış dinleyicilerine de yansır.
            if (identity.currentAppUserId == user) _customerInfo.value = info
            info
        }
    }

    // --- Sunucusuz satın alma (sözleşme 7.7) ---

    /** Önbellekteki bilgi ve varsa geçici haklar. Sunucuya hiç ulaşılamamışsa yalnız geçici hak varken değer döner. */
    private fun offlineCustomerInfo(user: String): CustomerInfo? {
        cache.load(user)?.let { return provisional.applyTo(it.info, user) }
        if (provisional.activeGrants(user).isEmpty()) return null
        val empty = CustomerInfo(
            appUserId = user,
            originalAppUserId = user,
            firstSeenAt = null,
            requestedAt = Date(clock()),
            managementUrl = null,
            entitlements = emptyMap(),
            subscriptions = emptyList(),
            nonSubscriptions = emptyList(),
        )
        return provisional.applyTo(empty, user)
    }

    /** Sunucunun bilgisine geçerli kullanıcının geçici haklarını ekler. */
    private fun present(user: String, info: CustomerInfo): CustomerInfo =
        if (identity.currentAppUserId == user) provisional.applyTo(info, user) else info

    /**
     * Geçici hakkı olan satın almaları bildirilemeyenler listesinden yeniden gönderir.
     *
     * @return Gönderimin geçici hatası; gönderilecek satın alma yoksa ya da hepsi yanıtlandıysa `null`.
     */
    internal suspend fun syncProvisional(): MonaryoException? {
        if (provisional.activeGrants(identity.currentAppUserId).isEmpty()) return null
        lastProvisionalSyncAt = clock()
        return backgroundSyncMutex.withLock { retryUnreportedPurchases(skip = emptySet()) }
    }

    /** Ağın çalıştığı anlaşılınca ya da bilgi okununca çağrılır; en çok 30 saniyede bir gönderir. */
    private fun syncProvisionalInBackground() {
        if (!retriesProvisional || provisional.activeGrants(identity.currentAppUserId).isEmpty()) return
        val last = lastProvisionalSyncAt
        if (last != NEVER && clock() - last in 0 until PROVISIONAL_RETRY_MILLIS) return
        scope.launch { syncProvisional() }
    }

    /** Geçici hak sürdükçe artan aralıkla (30 sn – 15 dk) yeniden gönderir; hakkın bitişini dinleyicilere de bildirir. */
    private fun scheduleProvisionalRetry() {
        if (!retriesProvisional || provisional.activeGrants(identity.currentAppUserId).isEmpty()) return
        if (!provisionalRetryScheduled.compareAndSet(false, true)) return
        scope.launch {
            try {
                var wait = PROVISIONAL_RETRY_MILLIS
                while (provisional.activeGrants(identity.currentAppUserId).isNotEmpty()) {
                    delay(wait)
                    wait = minOf(wait * 2, PROVISIONAL_MAX_RETRY_MILLIS)
                    syncProvisional()
                    offlineCustomerInfo(identity.currentAppUserId)?.let { _customerInfo.value = it }
                }
            } finally {
                provisionalRetryScheduled.set(false)
            }
        }
    }

    /** Sunucu satın almayı kabul etti: geçici hak biter ve ertelenen sonuç olayı yazılır. */
    private fun settleProvisional(token: String) {
        if (!provisional.close(token)) return
        pendingPurchases.take(PendingPurchaseStore.googleKey(token))?.let {
            trackPurchaseEvent(PurchaseEventType.PURCHASE_COMPLETED, it.productId, it.context)
        }
    }

    /** Sunucu satın almayı açıkça reddetti: geçici hak kapanır ve aynı jeton bir daha hak açmaz. */
    private fun rejectProvisional(token: String, error: MonaryoException) {
        if (!error.rejectsTransaction || !provisional.close(token, rejected = true)) return
        pendingPurchases.take(PendingPurchaseStore.googleKey(token))?.let {
            trackPurchaseEvent(PurchaseEventType.PURCHASE_FAILED, it.productId, it.context, error)
        }
        offlineCustomerInfo(identity.currentAppUserId)?.let { _customerInfo.value = it }
    }

    /** Sunucuya ulaşılamadığı için bildirilemeyen satın almaya geçici hak açar. */
    private fun openProvisional(purchase: Purchase, user: String, report: PurchaseReport, error: MonaryoException) {
        if (!error.allowsProvisionalAccess || identity.currentAppUserId != user) return
        val existed = provisional.grant(purchase.purchaseToken, user) != null
        if (!provisional.open(purchase, user, report)) return
        if (!existed) logger.warn("Sunucuya ulaşılamadı; ${purchase.products} için Play'in tamamladığı satın almayla geçici hak açıldı.")
        offlineCustomerInfo(user)?.let { _customerInfo.value = it }
        scheduleProvisionalRetry()
    }

    /** Play'in artık döndürmediği (iade edilen, iptal edilen) satın almaların geçici hakkını kapatır. */
    private fun closeMissingProvisional(granted: Set<String>, purchased: Set<String>) {
        val missing = granted - purchased
        if (missing.isEmpty()) return
        missing.forEach {
            provisional.close(it)
            pendingPurchases.take(PendingPurchaseStore.googleKey(it))
        }
        val user = identity.currentAppUserId
        _customerInfo.value = offlineCustomerInfo(user)
    }

    /** Amazon'un hiçbir çağrıya bağlı olmadan bildirdiği tamamlanmış satın alma. */
    private fun syncUnclaimedAmazonPurchases() {
        scope.launch { syncInBackground(retryUnreported = false) }
    }

    /**
     * Uygulama öne geldiğinde: uygulama dışında tamamlanan satın almalar (onaylanan bekleyen ödeme, Play'de kullanılan
     * teklif kodu) taranır ve bildirilemeyen satın almalar yeniden denenir. Her etkinlik geçişi de "öne geliş" sayıldığından
     * Play taraması ve yeniden deneme en çok [FOREGROUND_SYNC_MIN_INTERVAL_MILLIS] aralıkla yapılır.
     */
    internal fun onAppForeground() {
        val now = clock()
        val last = lastForegroundSyncAt.get()
        val due = (last == NEVER || now - last !in 0 until FOREGROUND_SYNC_MIN_INTERVAL_MILLIS) &&
            lastForegroundSyncAt.compareAndSet(last, now)
        // Amazon onaylanan bekleyen satın almayı uygulamaya bildirmediğinden her öne gelişte sorgulanır.
        val amazonSync = amazon != null && !observerMode
        if (due || amazonSync) scope.launch { syncInBackground(retryUnreported = due) }
    }

    /** Açılışta ve uygulama öne geldiğinde çalışan arka plan eşitlemesi; aynı anda tek tarama yapılır. */
    internal suspend fun syncInBackground(retryUnreported: Boolean = true) {
        // Süren satın alma kendi işlemini bildirir; aynı işlem ikinci kez gönderilmez.
        if (purchaseMutex.isLocked || !backgroundSyncMutex.tryLock()) return
        try {
            val attempted = syncUnfinishedPurchases()
            if (retryUnreported) retryUnreportedPurchases(skip = attempted)
        } finally {
            backgroundSyncMutex.unlock()
        }
    }

    /**
     * Teklifleri mağaza ürünleriyle eşleştirip yerel fiyatlarla döndürür.
     *
     * İstekte deney hedef kitlesi için cihaz bölgesi (`country`) ve uygulama sürümü (`appVersion`) gönderilir.
     * Son başarılı yanıt (paywall belgesiyle) cihazda saklanır; ağ ya da sunucu geçici olarak erişilemezse
     * saklanan yanıt kullanılır.
     *
     * Amazon kipinde paketler Amazon SKU'larıyla eşleşir ([Package.amazonProduct]).
     *
     * Test Store kipinde mağaza sorgulanmaz; paketler fiyatsız Test Store ürünleriyle döner
     * ([Package.isTestStoreProduct]).
     */
    public suspend fun getOfferings(): Offerings = getOfferings(placement = null)

    /**
     * Bir yerleşimin (placement) tekliflerini döndürür: [Offerings.current], konsolda bu yerleşime atanmış tekliftir ve
     * [OfferingPaywall.placement] yerleşimi taşır. Son başarılı yanıt yerleşim başına saklanır ve ağ yoksa kullanılır.
     *
     * @param placement Konsoldaki yerleşim anahtarı (örn. `onboarding`); `null` ise [getOfferings] ile aynıdır.
     * @throws MonaryoException anahtar boşsa `validation_failed`.
     */
    public suspend fun getOfferings(placement: String?): Offerings {
        if (placement != null && placement.isBlank()) {
            throw MonaryoException(
                MonaryoException.VALIDATION_FAILED,
                "Yerleşim anahtarı boş olamaz.",
                fields = mapOf("placement" to "required"),
            )
        }
        val user = identity.currentAppUserId
        val raw = try {
            val response = api.getOfferings(user, deviceInfo.country, deviceInfo.appVersion, placement)
            offeringsCache.save(user, response.rawJson, placement)
            // Eşleme uygulamaya aittir; yalnız imzası doğrulanan yanıttan alınır.
            if (response.verification == VerificationResult.VERIFIED) provisional.saveMap(response.rawJson)
            // Tüketilebilir liste doğrulaması başarısız yanıttan alınmaz; doğrulama kapalıysa bağlantıya güvenilir.
            if (response.verification != VerificationResult.FAILED) consumables.save(response.rawJson)
            syncProvisionalInBackground()
            response.raw
        } catch (e: MonaryoException) {
            val cached = if (e.isTransient) offeringsCache.load(user, placement) else null
            if (cached == null) throw e
            logger.debug("Teklifler ağdan alınamadı (${e.code}); önbellekteki yanıt kullanılıyor.")
            cached
        }
        webCheckoutInApp = raw.webCheckoutInApp
        val built = when {
            useTestStore -> ProductMatcher.buildTestStore(raw)
            amazon != null -> amazon.offerings(raw)
            else -> {
                val subsIds = ProductMatcher.subscriptionIds(raw)
                val inAppIds = ProductMatcher.inAppIds(raw)
                val subs = if (subsIds.isEmpty()) emptyList() else billing.queryProductDetails(subsIds, ProductType.SUBS)
                val inApps = if (inAppIds.isEmpty()) emptyList() else billing.queryProductDetails(inAppIds, ProductType.INAPP)
                ProductMatcher.build(raw, subs, inApps, logger)
            }
        }
        return Offerings(built.current, built.all, built.experiment, raw.webCheckoutInApp)
    }

    /** Son tekliflerdeki uygulamadan web ödemesi ayarı (sözleşme 3.11.7). */
    @Volatile private var webCheckoutInApp: WebCheckoutInApp? = null

    /**
     * Paketin bu cihazda uygulamadan web ödemesiyle satılabileceğini söyler (sözleşme 3.11.7): paketin web ürünü var,
     * konsolda uygulamadan web ödemesi açık ve Google Play mağaza ülkesi seçilen ülkeler arasında. "Web ile satın al"
     * düğmesini yalnız `true` iken gösterin. Amazon Appstore ve Test Store'da her zaman `false`.
     */
    public suspend fun isWebPurchaseAvailable(pkg: Package): Boolean {
        if (pkg.webProduct == null || useTestStore || amazon != null) return false
        if (webCheckoutInApp == null) runCatching { getOfferings() }
        return webCheckoutInApp?.allows(billing.storeCountry()) == true
    }

    /**
     * Paketi Google Play yerine ödeme sağlayıcınızın sayfasında satar (sözleşme 3.11.7); mağaza komisyonu ödenmez.
     *
     * Sayfa Custom Tab olarak açılır (destekleyen tarayıcı yoksa varsayılan tarayıcıda). SDK durumu 2 saniyede bir sorar;
     * ödeme tamamlanınca güncel [CustomerInfo] döner. Kullanıcı uygulamaya ödemeden dönerse `purchase_cancelled`.
     * Google Play kuralları ülkeye göre değişir; hangi ülkelerde sunulacağını konsolda siz seçersiniz.
     *
     * @param couponCode Konsolda tanımlı kupon kodu (1.5.0, sözleşme 3.11.2); boşluklar kırpılır, büyük harfe çevrilmez, boşsa
     *   gönderilmez. İndirimi ödeme sağlayıcısı uygular.
     * @throws MonaryoException paketin web ürünü yoksa `store_not_available`; ayar kapalıysa ya da ülke listede değilse
     *   sunucudan `web_checkout_not_allowed` / `web_checkout_country_not_allowed`; kupon uygulanamazsa sunucunun `coupon_…`
     *   kodu (ör. `coupon_provider_unsupported`; ödeme sayfası açılmaz); ödeme başarısızsa `checkout_failed`.
     */
    public suspend fun purchaseOnWeb(activity: Activity, pkg: Package, couponCode: String? = null): CustomerInfo {
        val web = pkg.webProduct ?: throw MonaryoException(
            MonaryoException.STORE_NOT_AVAILABLE,
            "Paketin web ürünü yok (sözleşme 3.11.1).",
        )
        val user = identity.currentAppUserId
        val created = api.createCheckout(
            appUserId = user,
            productId = web.productId,
            offeringId = pkg.offeringIdentifier,
            locale = java.util.Locale.getDefault().toLanguageTag(),
            storefrontCountry = billing.storeCountry(),
            idempotencyKey = java.util.UUID.randomUUID().toString(),
            couponCode = couponCode,
        )
        finishedCheckout(user, created)?.let { return it }
        val url = created.url ?: throw MonaryoException(MonaryoException.INVALID_RESPONSE, "Ödeme oturumunun adresi yok.")
        val returned = WebCheckoutLauncher.open(activity, url)
        try {
            val deadline = System.currentTimeMillis() + CHECKOUT_POLL_TIMEOUT_MS
            var returnedChecks = 0
            while (System.currentTimeMillis() < deadline) {
                kotlinx.coroutines.delay(CHECKOUT_POLL_INTERVAL_MS)
                val wasBack = returned.isBack
                val state = api.getCheckout(created.id, user)
                finishedCheckout(user, state)?.let { return it }
                // Uygulamaya dönüldükten sonra ödeme sürüyorsa (processing) beklenir; oturum hâlâ açıksa üç denemede vazgeçilmiş sayılır.
                if (wasBack && state.status == "open" && ++returnedChecks >= 3) break
            }
        } finally {
            returned.stop()
        }
        throw MonaryoException(MonaryoException.PURCHASE_CANCELLED, "Ödeme tamamlanmadı.")
    }

    private fun finishedCheckout(user: String, state: CheckoutState): CustomerInfo? = when (state.status) {
        "completed" -> state.subscriber?.let { accept(user, it) }
        "expired" -> throw MonaryoException(MonaryoException.PURCHASE_CANCELLED, "Ödeme oturumunun süresi doldu.")
        "failed" -> throw MonaryoException(MonaryoException.CHECKOUT_FAILED, "Ödeme sağlayıcıda tamamlanmadı.", status = 402)
        else -> null
    }

    /** Paywall'u gösterilecek teklifi yükler; teklif yoksa açıklayıcı hata fırlatır. */
    internal suspend fun loadPaywallOffering(placement: String?): Offering =
        getOfferings(placement).current ?: throw MonaryoException(
            MonaryoException.PAYWALL_NOT_AVAILABLE,
            if (placement == null) "Geçerli (current) teklif tanımlı değil." else "'$placement' yerleşiminde geçerli teklif yok.",
        )

    /**
     * Paketi satın alır, işlemi `POST /sdk/v1/purchases` ile Monaryo'ya doğrulatır ve güncel durumu döndürür.
     *
     * Onaylama (acknowledge) Monaryo sunucusunda yapılır. Yapılandırmada tüketilebilir olarak bildirilen
     * tek seferlik ürünler, Monaryo `200` döndükten sonra tüketilir. Abonelikte paketin seçili teklifi
     * ([Package.offerToken], örn. ücretsiz deneme) kullanılır.
     *
     * Amazon kipinde `PurchasingService.purchase` çağrılır; teslim (`notifyFulfillment`) yalnız Monaryo makbuzu doğruladıktan
     * sonra bildirilir ve [consumableProductIds] gerekmez. Amazon başarısız satın almayla kullanıcının vazgeçmesini
     * ayırmadığından ikisi de [MonaryoException.PurchaseCancelled] olur.
     *
     * Test Store kipinde mağaza çağrılmaz; satın alma `POST /sdk/v1/test-store/purchases` ile oluşturulur.
     *
     * Denemenin sonucu (tamamlandı, iptal, beklemede, başarısız) SDK tarafından olay olarak bildirilir (sözleşme 3.6.1);
     * mağaza kaynaklı hatalar [MonaryoException.failureReason] ve [MonaryoException.storeCode] taşır.
     *
     * @throws MonaryoException.PurchaseCancelled kullanıcı iptal ettiğinde.
     * @throws MonaryoException.PurchasePending ödeme beklemedeyse.
     */
    public suspend fun purchase(activity: Activity, pkg: Package): PurchaseResult =
        purchase(activity, pkg, PurchaseContext.of(pkg))

    /** Hazır paywall'dan satın alma: deneme olayları paywall, deney ve yerleşim bilgisini taşır. */
    internal suspend fun purchaseFromPaywall(activity: Activity, pkg: Package, offering: Offering, locale: String?): PurchaseResult =
        purchase(activity, pkg, PurchaseContext.of(pkg, offering, locale))

    private suspend fun purchase(activity: Activity, pkg: Package, context: PurchaseContext): PurchaseResult =
        purchaseMutex.withLock {
            requirePurchasesEnabled()
            attemptPurchase(pkg, context) {
                when {
                    useTestStore -> purchaseInTestStore(pkg)
                    amazon != null -> amazon.purchase(pkg)
                    else -> purchaseWithPlay(activity, pkg, pkg.offerToken, context)
                }
            }
        }

    /**
     * Satın alma denemesini çalıştırır ve sonucunu olay kuyruğuna yazar (sözleşme 3.6.1): denemede tam bir sonuç olayı
     * vardır. Çağıranın gördüğü sonuç ya da hata değişmez.
     */
    private suspend fun attemptPurchase(
        pkg: Package,
        context: PurchaseContext,
        block: suspend () -> PurchaseResult,
    ): PurchaseResult {
        val result = try {
            block()
        } catch (e: CancellationException) {
            throw e
        } catch (e: MonaryoException) {
            when (e) {
                is MonaryoException.PurchaseCancelled ->
                    trackPurchaseEvent(PurchaseEventType.PURCHASE_CANCELLED, pkg.productId, context)
                is MonaryoException.PurchasePending -> {
                    // Amazon bekleyen satın almada makbuz vermez; onay sonrası gelen makbuz SKU ile eşleştirilir.
                    if (amazon != null && !observerMode) {
                        pendingPurchases.put(PendingPurchaseStore.amazonKey(pkg.productId), pkg.productId, context)
                    }
                    trackPurchaseEvent(PurchaseEventType.PURCHASE_PENDING, pkg.productId, context)
                }
                else -> trackPurchaseEvent(PurchaseEventType.PURCHASE_FAILED, pkg.productId, context, e)
            }
            throw e
        }
        val token = result.storePurchase?.purchaseToken
        if (token != null && provisional.grant(token, identity.currentAppUserId) != null) {
            // Satın alma ancak sunucu doğrulayınca tamamlanmış sayılır; olay o zaman bu bağlamla yazılır.
            pendingPurchases.put(PendingPurchaseStore.googleKey(token), pkg.productId, context)
            return result
        }
        if (amazon != null) pendingPurchases.take(PendingPurchaseStore.amazonKey(pkg.productId))
        trackPurchaseEvent(PurchaseEventType.PURCHASE_COMPLETED, pkg.productId, context)
        return result
    }

    /**
     * Satın alma ya da geri yükleme sonucunu kalıcı olay kuyruğuna ekler ve gönderimi başlatır. Gözlemci kipinde satın
     * almayı uygulama yaptığından olay üretilmez. Kuyruğa yazılamayan olay satın alma sonucunu etkilemez.
     */
    private fun trackPurchaseEvent(
        type: PurchaseEventType,
        productId: String?,
        context: PurchaseContext = PurchaseContext.NONE,
        error: MonaryoException? = null,
    ) {
        if (observerMode) return
        try {
            eventQueue.add(
                PurchaseEvent(
                    id = PaywallEvent.newId(),
                    type = type,
                    appUserId = identity.currentAppUserId,
                    occurredAtMillis = clock(),
                    store = purchaseEventStore,
                    productId = PurchaseEvent.productId(productId),
                    errorCode = error?.let(PurchaseEvent::errorCode),
                    storeCode = PurchaseEvent.storeCode(error?.storeCode),
                    context = context,
                ),
            )
            scope.launch { flushEvents() }
        } catch (e: Exception) {
            logger.warn("Satın alma olayı kuyruğa yazılamadı (${type.value}).", e)
        }
    }

    /**
     * Paketi bir teklifle satın alır (sözleşme 3.8).
     *
     * Android'de yalnız Google [OfferKind.DEVELOPER_OFFER] desteklenir: paketin temel planındaki `offerId`
     * değeri [StoreOffer.offerIdentifier] olan teklifin jetonuyla satın alma başlatılır. Teklif kodları
     * ([OfferKind.OFFER_CODE]) satın alma değildir; [redeemOfferCode] kullanılır.
     *
     * @throws MonaryoException [MonaryoException.OFFER_NOT_SUPPORTED] Apple teklifi, teklif kodu, Test Store ya da
     * Amazon kipinde; [MonaryoException.OFFER_NOT_ELIGIBLE] abone uygun değilse ya da Play teklifi döndürmediyse;
     * [MonaryoException.OFFER_NOT_FOUND] teklif başka bir ürüne aitse.
     */
    public suspend fun purchase(activity: Activity, pkg: Package, offer: StoreOffer): PurchaseResult =
        purchaseMutex.withLock {
            requirePurchasesEnabled()
            val context = PurchaseContext.of(pkg)
            attemptPurchase(pkg, context) {
                if (useTestStore) {
                    throw MonaryoException(MonaryoException.OFFER_NOT_SUPPORTED, "Test Store teklifle satın almayı desteklemez.")
                }
                if (amazon != null) {
                    throw MonaryoException(
                        MonaryoException.OFFER_NOT_SUPPORTED,
                        "Amazon Appstore teklif seçimini desteklemez; uygun deneme ve giriş fiyatı purchase() ile kendiliğinden uygulanır.",
                    )
                }
                purchaseWithPlay(activity, pkg, resolveOfferToken(pkg, offer), context)
            }
        }

    /**
     * Etkin Play aboneliğini [pkg] planına geçirir (yükseltme ya da düşürme). Eski satın alma jetonu cihazdan otomatik
     * bulunur; sunucu eski aboneliği `linkedPurchaseToken` ile kapatır ve haklar çakışmaz.
     *
     * [SubscriptionReplacementMode.DEFERRED] değişimde yeni plan dönem sonunda başlar: dönen [CustomerInfo] o ana dek eski
     * ürünü gösterir. Apple'da değişimi App Store yönettiğinden modun karşılığı yalnız Android'dedir. Test Store kipinde
     * olağan test satın alması yapılır.
     *
     * Amazon kipinde yalnız [SubscriptionReplacementMode.AUTOMATIC] (hemen) ve [SubscriptionReplacementMode.DEFERRED]
     * desteklenir, diğerleri `validation_failed` verir. Amazon plan değişimini seçilmiş iş ortaklarına açar; açık değilse
     * `billing_unavailable` alınır.
     *
     * @param replacementMode Varsayılan [SubscriptionReplacementMode.AUTOMATIC], Play'in önerisini uygular. Play geçersiz
     * birleşimi (örn. fiyat artmıyorken `CHARGE_PRORATED_PRICE`) reddeder.
     * @param oldProductId Birden fazla etkin abonelik varsa değiştirilecek olanın ürün kimliği (temel plan eki olabilir).
     * @throws MonaryoException [MonaryoException.NO_ACTIVE_SUBSCRIPTION] değiştirilecek abonelik yoksa;
     * [MonaryoException.VALIDATION_FAILED] paket abonelik değilse ya da [oldProductId] gerekliyken verilmediyse.
     */
    public suspend fun changeSubscription(
        activity: Activity,
        pkg: Package,
        replacementMode: SubscriptionReplacementMode = SubscriptionReplacementMode.AUTOMATIC,
        oldProductId: String? = null,
    ): PurchaseResult = purchaseMutex.withLock {
        requirePurchasesEnabled()
        val context = PurchaseContext.of(pkg)
        attemptPurchase(pkg, context) {
            if (!pkg.isSubscription) {
                throw MonaryoException(MonaryoException.VALIDATION_FAILED, "'${pkg.productId}' abonelik değil; purchase() kullanın.")
            }
            when {
                useTestStore -> purchaseInTestStore(pkg)
                amazon != null -> amazon.changeSubscription(pkg, replacementMode, oldProductId)
                else -> changePlaySubscription(activity, pkg, replacementMode, oldProductId, context)
            }
        }
    }

    private suspend fun changePlaySubscription(
        activity: Activity,
        pkg: Package,
        replacementMode: SubscriptionReplacementMode,
        oldProductId: String?,
        context: PurchaseContext,
    ): PurchaseResult {
        val old = findReplacedSubscription(oldProductId?.substringBefore(':'))
        val oldId = old.products.first()
        val mode = when {
            replacementMode != SubscriptionReplacementMode.AUTOMATIC -> replacementMode
            // Play Console'daki plan değişimi ayarı yalnız değişim parametresi verilmediğinde uygulanır.
            oldId == pkg.productId -> null
            else -> ReplacementModeSelector.select(
                pkg,
                billing.queryProductDetails(listOf(oldId), ProductType.SUBS).firstOrNull(),
            )
        }
        return purchaseWithPlay(
            activity,
            pkg,
            pkg.offerToken,
            context,
            mode?.let { SubscriptionReplacement(oldId, old.purchaseToken, it) },
        )
    }

    private suspend fun findReplacedSubscription(oldProductId: String?): Purchase {
        val active = billing.queryPurchases(ProductType.SUBS).filter { isPurchased(it) && it.products.isNotEmpty() }
        val candidates = if (oldProductId == null) active else active.filter { oldProductId in it.products }
        if (candidates.isEmpty()) {
            throw MonaryoException(
                MonaryoException.NO_ACTIVE_SUBSCRIPTION,
                "Değiştirilecek etkin Play aboneliği yok${oldProductId?.let { " ($it)" }.orEmpty()}; purchase() kullanın.",
            )
        }
        return candidates.singleOrNull() ?: throw MonaryoException(
            MonaryoException.VALIDATION_FAILED,
            "Birden fazla etkin abonelik var (${active.flatMap { it.products }.joinToString()}); oldProductId verin.",
            fields = mapOf("oldProductId" to "required"),
        )
    }

    internal fun requirePurchasesEnabled() {
        if (!observerMode) return
        throw MonaryoException(
            MonaryoException.OBSERVER_MODE_ENABLED,
            "SDK gözlemci kipinde (observerMode = true). Satın almayı kendi kodunuzla yapıp " +
                (if (billingStore == Store.AMAZON) "recordAmazonPurchase" else "recordPurchase") + " ile bildirin.",
        )
    }

    /**
     * Abonenin uygunluğuyla birlikte konsolda kayıtlı etkin teklifleri döndürür (`GET /sdk/v1/offers`).
     *
     * @param productId Verilirse yalnız bu ürünün teklifleri döner (Google'da temel plan eki olmadan).
     */
    public suspend fun getOffers(productId: String? = null): List<StoreOffer> =
        api.getOffers(identity.currentAppUserId, productId?.substringBefore(':'))

    /**
     * Google teklif kodunu ([OfferKind.OFFER_CODE]) Play'de kullanmak üzere `redemptionUrl` adresini (yoksa
     * `https://play.google.com/redeem?code=<kod>`) `Intent.ACTION_VIEW` ile açar. Kod kullanıldıktan sonra
     * satın alma Play tarafından tamamlanır ve SDK onu otomatik olarak Monaryo'ya bildirir.
     *
     * @throws MonaryoException [MonaryoException.OFFER_NOT_SUPPORTED] teklif kodu değilse ya da Apple teklifiyse;
     * [MonaryoException.OFFER_NOT_ELIGIBLE] kod/adres yoksa (abone uygun değil); [MonaryoException.STORE_PROBLEM]
     * adresi açacak uygulama yoksa.
     */
    public fun redeemOfferCode(context: Context, offer: StoreOffer) {
        if (amazon != null) {
            throw MonaryoException(MonaryoException.OFFER_NOT_SUPPORTED, "Google Play teklif kodu Amazon Appstore'da kullanılamaz.")
        }
        val url = offerCodeRedemptionUrl(offer)
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url))
        if (context !is Activity) intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try {
            context.startActivity(intent)
        } catch (e: ActivityNotFoundException) {
            throw MonaryoException(MonaryoException.STORE_PROBLEM, "Teklif kodu adresini açacak uygulama yok.", cause = e)
        }
    }

    /** Teklifin Android'de kullanılabilirliğini denetleyip satın almada kullanılacak teklif jetonunu döndürür. */
    private fun resolveOfferToken(pkg: Package, offer: StoreOffer): String {
        if (offer.store != Store.GOOGLE) {
            throw MonaryoException(
                MonaryoException.OFFER_NOT_SUPPORTED,
                "'${offer.offerIdentifier}' bir ${offer.store.value} teklifi; Android'de kullanılamaz.",
            )
        }
        when (offer.kind) {
            OfferKind.DEVELOPER_OFFER -> Unit
            OfferKind.OFFER_CODE -> throw MonaryoException(
                MonaryoException.OFFER_NOT_SUPPORTED,
                "Teklif kodu satın alma değildir; redeemOfferCode(context, offer) kullanın.",
            )
            else -> throw MonaryoException(
                MonaryoException.OFFER_NOT_SUPPORTED,
                "'${offer.kind.value}' teklif türü Android'de desteklenmez.",
            )
        }
        if (!pkg.isSubscription || offer.productId.substringBefore(':') != pkg.productId) {
            throw MonaryoException(
                MonaryoException.OFFER_NOT_FOUND,
                "'${offer.offerIdentifier}' teklifi '${pkg.productId}' aboneliğine ait değil.",
            )
        }
        if (!offer.isEligible) {
            throw MonaryoException(MonaryoException.OFFER_NOT_ELIGIBLE, "Abone '${offer.offerIdentifier}' teklifine uygun değil.")
                .withStoreFailure(PurchaseFailureReason.OFFER_NOT_ELIGIBLE)
        }
        return ProductMatcher.developerOfferToken(pkg, offer.offerIdentifier) ?: throw MonaryoException(
            MonaryoException.OFFER_NOT_ELIGIBLE,
            "Play '${offer.offerIdentifier}' teklifini bu temel plan için döndürmedi (${pkg.basePlanId}).",
        ).withStoreFailure(PurchaseFailureReason.OFFER_NOT_ELIGIBLE)
    }

    private suspend fun purchaseWithPlay(
        activity: Activity,
        pkg: Package,
        offerToken: String?,
        context: PurchaseContext,
        replacement: SubscriptionReplacement? = null,
    ): PurchaseResult {
        val details = pkg.storeProductDetails ?: throw MonaryoException(
            MonaryoException.PRODUCT_NOT_AVAILABLE,
            "Test Store ürünü Play ile satın alınamaz; configure(useTestStore = true) kullanın.",
        )
        val result = billing.launchPurchaseFlow(
            activity = activity,
            productDetails = details,
            offerToken = offerToken,
            obfuscatedAccountId = obfuscate(identity.currentAppUserId),
            replacement = replacement,
        )
        val purchases = when (result) {
            is PurchaseFlowResult.Cancelled ->
                throw BillingErrors.toException(BillingResponseCode.USER_CANCELED, null)
            is PurchaseFlowResult.Failed -> throw BillingErrors.toException(result.responseCode, result.debugMessage, result.subResponseCode)
            is PurchaseFlowResult.Success -> result.purchases
        }
        // Ertelenen değişimde Play yeni jetonu yenilemeye dek eski ürün kimliğiyle döndürür.
        val expectedId = if (purchases.any { pkg.productId in it.products }) pkg.productId else replacement?.oldProductId
        val (matching, others) = purchases.partition { expectedId in it.products }
        // Aynı anda tamamlanan başka işlemler (örn. beklemeden düşen ödeme) ayrıca bildirilir.
        if (others.isNotEmpty()) scope.launch { handleExternalPurchases(others) }
        val purchase = matching.firstOrNull()
            ?: throw MonaryoException(MonaryoException.STORE_PROBLEM, "Play satın alma bilgisi döndürmedi.")
                .withStoreFailure(PurchaseFailureReason.STORE_PROBLEM)
        val pendingKey = PendingPurchaseStore.googleKey(purchase.purchaseToken)
        if (purchase.purchaseState == Purchase.PurchaseState.PENDING) {
            // Ödeme sonradan tamamlandığında `purchase_completed` aynı paket ve paywall bilgisiyle gönderilir.
            pendingPurchases.put(pendingKey, pkg.productId, context)
            throw MonaryoException.PurchasePending()
        }
        if (purchase.purchaseState != Purchase.PurchaseState.PURCHASED) {
            throw MonaryoException(MonaryoException.STORE_PROBLEM, "Satın alma durumu belirsiz.")
                .withStoreFailure(PurchaseFailureReason.STORE_PROBLEM)
        }
        // Paketin fiyatı, henüz başlamamış plana aittir; eski ürün adına bildirilmez.
        val isTargetProduct = pkg.productId in purchase.products
        val user = identity.currentAppUserId
        val info = try {
            syncPurchase(
                purchase = purchase,
                isSubscription = pkg.isSubscription,
                presentedOfferingId = pkg.offeringIdentifier.takeIf { it.isNotEmpty() },
                priceMicros = pkg.priceMicros.takeIf { isTargetProduct },
                currency = pkg.currencyCode.takeIf { isTargetProduct },
            )
        } catch (e: MonaryoException) {
            // Ödeme alındı ama sunucuya ulaşılamadı: geçici hak açıldıysa satın alma başarılı sayılır.
            val granted = e.allowsProvisionalAccess && identity.currentAppUserId == user &&
                provisional.activeGrants(user).any { it.token == purchase.purchaseToken }
            return PurchaseResult((if (granted) offlineCustomerInfo(user) else null) ?: throw e, purchase)
        }
        pendingPurchases.take(pendingKey)
        return PurchaseResult(info, purchase)
    }

    /** Test Store satın alması (sözleşme 3.9.1); yanıttaki abone ile durum güncellenir. */
    private suspend fun purchaseInTestStore(pkg: Package): PurchaseResult {
        val user = identity.currentAppUserId
        val response = api.postTestStorePurchase(
            TestStorePurchaseRequest(
                appUserId = user,
                productId = pkg.productId,
                period = if (pkg.isSubscription) TestStore.periodFor(pkg.identifier) else null,
                presentedOfferingId = pkg.offeringIdentifier,
            ),
        )
        val info = accept(user, response.subscriber)
        return PurchaseResult(info, storePurchase = null, transactionId = response.transactionId)
    }

    /**
     * Cihazdaki geçerli bütün satın almaları (Play `queryPurchasesAsync`, Amazon `getPurchaseUpdates`) tek tek Monaryo'ya gönderir
     * ve son `CustomerInfo`'yu döndürür. Test Store kipinde işlemler sunucuda olduğundan `CustomerInfo`
     * sunucudan zorla yenilenir.
     *
     * Sonuç SDK tarafından `restore_completed` ya da `restore_failed` olayıyla bildirilir (sözleşme 3.6.1).
     */
    public suspend fun restorePurchases(): CustomerInfo {
        val info = try {
            restoreStorePurchases()
        } catch (e: CancellationException) {
            throw e
        } catch (e: MonaryoException) {
            trackPurchaseEvent(PurchaseEventType.RESTORE_FAILED, productId = null, error = e)
            throw e
        }
        trackPurchaseEvent(PurchaseEventType.RESTORE_COMPLETED, productId = null)
        return info
    }

    private suspend fun restoreStorePurchases(): CustomerInfo {
        if (useTestStore) return getCustomerInfo(forceRefresh = true)
        if (amazon != null) return amazon.restore() ?: getCustomerInfo(forceRefresh = true)
        val subs = billing.queryPurchases(ProductType.SUBS).filter(::isPurchased)
        val inApps = billing.queryPurchases(ProductType.INAPP).filter(::isPurchased)
        if (subs.isEmpty() && inApps.isEmpty()) return getCustomerInfo(forceRefresh = true)

        var latest: CustomerInfo? = null
        var firstError: MonaryoException? = null
        val all = subs.map { it to true } + inApps.map { it to false }
        for ((purchase, isSubscription) in all) {
            try {
                // Geri yükleme yeni satın alma değildir; sunucuya ulaşılamazsa geçici hak açmaz, hata verir.
                latest = syncPurchase(purchase, isSubscription, opensAccess = false)
            } catch (e: CancellationException) {
                throw e
            } catch (e: MonaryoException) {
                logger.warn("Geri yüklenen işlem doğrulanamadı: ${purchase.products} (${e.code})", e)
                if (firstError == null) firstError = e
            }
        }
        return latest ?: throw firstError!!
    }

    /**
     * Cihazdaki geçerli bütün satın almaları Monaryo'ya bildirir. Gözlemci kipinde onaylama ve tüketme yapılmaz;
     * Monaryo'yu eklediğiniz sürümün ilk açılışında bir kez çağırarak var olan aboneleri aktarın. [restorePurchases] ile
     * aynı işi yapar. Amazon'da gözlemci kipinde çağrılamaz (`observer_mode_enabled`): makbuzları
     * `PurchasingService.getPurchaseUpdates(true)` ile alıp [recordAmazonPurchase] ile bildirin.
     */
    public suspend fun syncPurchases(): CustomerInfo = restorePurchases()

    /**
     * Gözlemci kipinde uygulamanın Play Billing ile aldığı satın almayı Monaryo'ya bildirir. Onaylama (acknowledge) ve
     * tüketme uygulamada kalır; tüketilebilir ürünü bu çağrı başarıyla döndükten sonra tüketin.
     *
     * @param isSubscription Biliniyorsa verin; `null` ise cihazdaki aboneliklerden belirlenir.
     * @param presentedOfferingId Satın almanın yapıldığı teklifin kimliği (raporlama için).
     * @return Güncel bilgi; satın alma beklemedeyse `null`.
     * @throws MonaryoException [MonaryoException.OBSERVER_MODE_REQUIRED] SDK gözlemci kipinde değilse.
     */
    public suspend fun recordPurchase(
        purchase: Purchase,
        isSubscription: Boolean? = null,
        presentedOfferingId: String? = null,
    ): CustomerInfo? {
        requireObserverMode()
        if (!isPurchased(purchase)) return null
        return syncPurchase(
            purchase = purchase,
            isSubscription = isSubscription ?: isSubscriptionToken(purchase.purchaseToken),
            presentedOfferingId = presentedOfferingId,
        )
    }

    /** Satın almayı ürün kimliği ve jetonuyla bildirir (`Purchase` nesnesine erişemeyen köprü kütüphaneleri için). */
    public suspend fun recordPurchase(
        productId: String,
        purchaseToken: String,
        isSubscription: Boolean? = null,
        presentedOfferingId: String? = null,
    ): CustomerInfo {
        requireObserverMode()
        if (productId.isBlank() || purchaseToken.isBlank()) {
            throw MonaryoException(MonaryoException.VALIDATION_FAILED, "productId ve purchaseToken boş olamaz.")
        }
        return postPurchase(
            productId = productId.substringBefore(':'),
            purchaseToken = purchaseToken,
            isSubscription = isSubscription ?: isSubscriptionToken(purchaseToken),
            presentedOfferingId = presentedOfferingId,
        )
    }

    /**
     * Gözlemci kipinde uygulamanın Amazon Appstore SDK ile aldığı satın almayı bildirir (sözleşme 3.12). `notifyFulfillment`
     * uygulamada kalır; onu bu çağrı başarıyla döndükten sonra yapın.
     *
     * @param receiptId `Receipt.getReceiptId()`.
     * @param amazonUserId Aynı yanıttaki `UserData.getUserId()`.
     * @param priceMicros Birim × 1.000.000; [currency] ile birlikte verilir. Verilmezse satış raporlara tutarsız girer.
     * @throws MonaryoException [MonaryoException.OBSERVER_MODE_REQUIRED] SDK gözlemci kipinde değilse;
     * [MonaryoException.VALIDATION_FAILED] SDK `store = Store.AMAZON` ile yapılandırılmadıysa ya da bir değer geçersizse.
     */
    public suspend fun recordAmazonPurchase(
        receiptId: String,
        amazonUserId: String,
        priceMicros: Long? = null,
        currency: String? = null,
        presentedOfferingId: String? = null,
    ): CustomerInfo {
        requireObserverMode(Store.AMAZON)
        if (receiptId.isBlank() || amazonUserId.isBlank()) {
            throw MonaryoException(MonaryoException.VALIDATION_FAILED, "receiptId ve amazonUserId boş olamaz.")
        }
        if ((priceMicros == null) != (currency == null) || priceMicros != null && priceMicros < 0) {
            throw MonaryoException(MonaryoException.VALIDATION_FAILED, "priceMicros (0 ya da büyük) ve currency birlikte verilir.")
        }
        return postAmazonReceipt(receiptId, amazonUserId, presentedOfferingId, priceMicros, currency)
    }

    private suspend fun postAmazonReceipt(
        receiptId: String,
        amazonUserId: String,
        presentedOfferingId: String?,
        priceMicros: Long?,
        currency: String?,
    ): CustomerInfo {
        val user = identity.currentAppUserId
        val body = AmazonPurchaseRequest(user, receiptId, amazonUserId, presentedOfferingId, priceMicros, currency)
        return reportPurchase(UnreportedPurchase.of(body, clock())) { accept(user, api.postPurchase(body)) }
    }

    private fun requireObserverMode(store: Store = Store.GOOGLE) {
        val method = if (store == Store.AMAZON) "recordAmazonPurchase" else "recordPurchase"
        if (!observerMode) {
            throw MonaryoException(
                MonaryoException.OBSERVER_MODE_REQUIRED,
                "$method yalnız gözlemci kipinde çağrılır: configure(observerMode = true).",
            )
        }
        if (billingStore != store) {
            throw MonaryoException(
                MonaryoException.VALIDATION_FAILED,
                "$method yalnız '${store.value}' mağazasında çağrılır; SDK '${billingStore.value}' ile yapılandırıldı.",
            )
        }
    }

    private suspend fun isSubscriptionToken(purchaseToken: String): Boolean =
        billing.queryPurchases(ProductType.SUBS).any { it.purchaseToken == purchaseToken }

    /**
     * Geçerli kimliği [newAppUserId] ile değiştirir (`/identify`). Anonim kullanıcının satın almaları
     * yeni kimliğe taşınır.
     */
    public suspend fun logIn(newAppUserId: String): LogInResult = identityMutex.withLock {
        IdentityManager.validate(newAppUserId)
        val current = identity.currentAppUserId
        if (current == newAppUserId) {
            return@withLock LogInResult(getCustomerInfo(), created = false)
        }
        val response = api.identify(current, newAppUserId)
        identity.switchTo(newAppUserId)
        // Anonim kimliğin satın almaları yeni kimliğe taşındı; bildirilmeyi bekleyenler de onunla gönderilir.
        if (IdentityManager.isAnonymous(current)) unreportedPurchases.reassign(current, newAppUserId)
        provisional.switchUser(newAppUserId, keepsGrants = IdentityManager.isAnonymous(current))
        val info = accept(newAppUserId, response)
        LogInResult(info, response.created ?: false)
    }

    /**
     * Yeni bir anonim kimlik üretir ve onun `CustomerInfo`'sunu döndürür. Önceki kullanıcının
     * önbelleği silinir.
     */
    public suspend fun logOut(): CustomerInfo = identityMutex.withLock {
        cache.clear()
        offeringsCache.clear()
        provisional.switchUser(identity.resetToAnonymous(), keepsGrants = false)
        // Değerler önceki kullanıcıya ait olabilir (ör. adı).
        paywallVariables = emptyMap()
        _customerInfo.value = null
        getCustomerInfo(forceRefresh = true)
    }

    /**
     * Satın alma bağlantısında kimliksiz ödeyen alıcının hakkını geçerli kullanıcıya bağlar (sözleşme 3.16).
     *
     * Kod tek kullanımlıktır; aynı kullanıcıyla yeniden çağırmak zararsızdır.
     *
     * @param codeOrUrl Alıcının ödeme sonuç sayfasında gördüğü kod ya da o sayfadaki düğmenin uygulamayı açtığı adres
     *   (`monaryo_code` parametresini taşır). Büyük küçük harf, boşluk ve tire fark etmez.
     * @return Satın almayı içeren güncel bilgi.
     * @throws MonaryoException kod yoksa istek gönderilmeden `validation_failed`; sunucudan `redemption_code_invalid`,
     *   `redemption_code_expired`, `redemption_code_used` ya da `rate_limited`.
     */
    public suspend fun redeemWebPurchase(codeOrUrl: String): CustomerInfo {
        val code = WebRedemptionCode.parse(codeOrUrl)
        // Kimlik değişimi sürerken eski kimliğe bağlanmaması için kimlik işlemleriyle sıralanır.
        return identityMutex.withLock {
            val user = identity.currentAppUserId
            accept(user, api.redeemWebPurchase(user, code))
        }
    }

    /**
     * Geçerli kullanıcının sanal para bakiyelerini sunucudan okur (sözleşme 3.10.1).
     *
     * Eski bakiye yanıltıcı olacağından önbelleğe alınmaz ve ağ yoksa hata fırlatılır. Satın almadan sonra bakiyeyi
     * yenilemek için [purchase] sonucunda ya da [customerInfoFlow] yeni değer verince yeniden çağırın.
     */
    public suspend fun getWallet(): Wallet = api.getWallet(identity.currentAppUserId)

    /**
     * Cüzdan hareketlerini yeniden eskiye sayfalar (sözleşme 3.10.3).
     *
     * @param currency Verilirse yalnız bu para biriminin hareketleri döner.
     * @param limit Sayfa boyutu, 1–200; verilmezse sunucu varsayılanı (50).
     * @param cursor Önceki sayfanın [WalletTransactionPage.nextCursor] değeri.
     */
    public suspend fun getWalletTransactions(
        currency: String? = null,
        limit: Int? = null,
        cursor: String? = null,
    ): WalletTransactionPage {
        WalletValidator.validatePage(currency, limit, cursor)
        return api.getWalletTransactions(identity.currentAppUserId, currency, limit, cursor)
    }

    /**
     * Geçerli kullanıcının cüzdanından harcar (sözleşme 3.10.2).
     *
     * `Idempotency-Key` çağrı başına bir kez üretilir ve otomatik yeniden denemelerde aynı kalır. Harcama çevrimdışı
     * kuyruğa alınmaz, yerel bakiye tahmin edilmez. Sonuç belirsiz kalırsa (ağ hatası, 5xx) aynı girdiyi
     * [MonaryoException.idempotencyKey] ile, kimlik değişmeden yeniden gönderin. Korutin iptali anahtar taşımaz;
     * iptal edilebilen akışlarda kendi [idempotencyKey] değerinizi verin.
     *
     * @param amount 1–1.000.000.000.
     * @param reference Kendi referansınız (ör. ürün kimliği), en çok 120 karakter.
     * @param idempotencyKey 1–200 yazdırılabilir ASCII karakter; verilmezse SDK üretir.
     * @throws MonaryoException `insufficient_balance`, `client_spend_disabled`, `currency_not_found`,
     *   `idempotency_key_reused`; geçersiz girdide istek gönderilmeden `validation_failed`.
     */
    public suspend fun spendCurrency(
        currency: String,
        amount: Long,
        reference: String? = null,
        idempotencyKey: String? = null,
    ): WalletOperation {
        val key = idempotencyKey ?: UUID.randomUUID().toString()
        WalletValidator.validateSpend(currency, amount, key)
        // Kimlik değişimi sürerken eski kimlikten harcanmaması için kimlik işlemleriyle sıralanır.
        return identityMutex.withLock { api.spendCurrency(identity.currentAppUserId, currency, amount, reference, key) }
    }

    /**
     * Geçerli kimliğin (anonim olabilir) özniteliklerini yazar (sözleşme bölüm 3.5). Değeri `null` olan
     * öznitelik silinir.
     *
     * Rezerve olmayan `$` anahtarları (`$ip` dahil), `^[A-Za-z][A-Za-z0-9_.-]{0,39}$` desenine uymayan
     * anahtarlar, 500 karakteri aşan değerler ve 50'den fazla anahtar istek gönderilmeden reddedilir.
     *
     * @throws MonaryoException doğrulama hatasında `validation_failed` ([MonaryoException.status] `null`).
     */
    public suspend fun setAttributes(attributes: Map<String, String?>): SetAttributesResult {
        AttributeValidator.validate(attributes)
        // Kimlik değişimi sürerken eski kimliğe yazılmaması için kimlik işlemleriyle sıralanır.
        return identityMutex.withLock { api.setAttributes(identity.currentAppUserId, attributes) }
    }

    /** `$email` özniteliğini yazar; `null` siler. */
    public suspend fun setEmail(email: String?): SetAttributesResult =
        setAttributes(mapOf(SubscriberAttributeKeys.EMAIL to email))

    /** `$displayName` özniteliğini yazar; `null` siler. */
    public suspend fun setDisplayName(displayName: String?): SetAttributesResult =
        setAttributes(mapOf(SubscriberAttributeKeys.DISPLAY_NAME to displayName))

    /** `$phoneNumber` özniteliğini yazar (`+` ve 7–15 rakam); `null` siler. */
    public suspend fun setPhoneNumber(phoneNumber: String?): SetAttributesResult =
        setAttributes(mapOf(SubscriberAttributeKeys.PHONE_NUMBER to phoneNumber))

    /** Firebase Cloud Messaging jetonunu (`$fcmTokens`) yazar; `null` siler. */
    public suspend fun setPushToken(token: String?): SetAttributesResult =
        setAttributes(mapOf(SubscriberAttributeKeys.FCM_TOKENS to token))

    /** Google reklam kimliğini (`$gpsAdId`) yazar; `null` siler. */
    public suspend fun setAdvertisingId(advertisingId: String?): SetAttributesResult =
        setAttributes(mapOf(SubscriberAttributeKeys.GPS_AD_ID to advertisingId))

    /**
     * Teklifin paywall'unu tam ekran modal olarak gösterir (Compose gerektirmez; React Native, Capacitor ve Unity
     * köprülerinin giriş noktası). Satın alma, geri yükleme, kapatma (kapatma düğmesi ya da geri tuşu) ya da
     * çizim hatasında ekran kapanır ve [listener] ana iş parçacığında bir kez çağrılır. Satın alma hatası
     * paywall açıkken gösterilir; kullanıcı yeniden deneyebilir.
     *
     * @param offering Gösterilecek teklif; `null` ise [getOfferings] ile geçerli (current) teklif yüklenir.
     */
    @JvmOverloads
    public fun presentPaywall(
        activity: Activity,
        offering: Offering? = null,
        listener: PresentationResultListener? = null,
    ) {
        MonaryoPresentationActivity.start(activity, PresentationRegistry.Request.Paywall(offering, listener))
    }

    /**
     * Bir yerleşimin (placement) paywall'unu tam ekran modal olarak gösterir; teklif [getOfferings] ile yüklenir. Sonuçlar
     * [presentPaywall] ile aynıdır.
     *
     * @param placement Konsoldaki yerleşim anahtarı (örn. `onboarding`).
     */
    @JvmOverloads
    public fun presentPaywallForPlacement(
        activity: Activity,
        placement: String,
        listener: PresentationResultListener? = null,
    ) {
        MonaryoPresentationActivity.start(
            activity,
            PresentationRegistry.Request.Paywall(offering = null, listener = listener, placement = placement),
        )
    }

    /**
     * Uygulamanın ortamında yayında olan karşılama akışını indirir (sözleşme 3.13.1). Önbelleğe alınmaz; hata durumunda
     * uygulama kendi ilk ekranıyla sürmelidir.
     *
     * @param flowId Konsoldaki akış kimliği (örn. `onboarding`).
     * @throws MonaryoException [MonaryoException.FLOW_NOT_FOUND] akış yayında değilse; [MonaryoException.INVALID_RESPONSE] belge
     * çizilemiyorsa; kimlik biçimi geçersizse istek gönderilmeden [MonaryoException.VALIDATION_FAILED].
     */
    public suspend fun getFlow(flowId: String): MonaryoFlow {
        FlowParser.validateId(flowId)
        return api.getFlow(flowId)
    }

    /**
     * Karşılama akışını indirir ve tam ekran gösterir (sözleşme 7.4). Compose gerektirmez; React Native, Capacitor ve Unity
     * köprülerinin giriş noktasıdır. Compose ekranında [Flow] da kullanılabilir.
     *
     * [listener] ana iş parçacığında tam bir kez çağrılır: akış kapanınca [FlowPresentationResult.Finished], indirilemez ya da
     * açılamazsa [FlowPresentationResult.Error].
     */
    @JvmOverloads
    public fun presentFlow(
        activity: Activity,
        flowId: String,
        options: FlowOptions = FlowOptions(),
        listener: FlowPresentationListener? = null,
    ) {
        MonaryoPresentationActivity.start(activity, PresentationRegistry.Request.Flow(flowId, options, listener))
    }

    /** Akışın tek gösterimi; olayları paywall olaylarıyla aynı kuyruğa yazar (sözleşme 3.13.2). */
    internal fun newFlowSession(flow: MonaryoFlow, locale: String?): FlowSession {
        val sessionId = PaywallEvent.newId()
        return FlowSession(flow, sessionId) { step ->
            eventQueue.add(
                FlowEvent(
                    id = PaywallEvent.newId(),
                    type = step.type,
                    appUserId = identity.currentAppUserId,
                    occurredAtMillis = clock(),
                    flowId = flow.id,
                    flowVersion = flow.version,
                    sessionId = sessionId,
                    sequence = step.sequence,
                    screenId = step.screenId,
                    questionId = step.questionId,
                    optionIds = step.optionIds,
                    locale = locale,
                ),
            )
            scope.launch { flushEvents() }
        }
    }

    // --- Müşteri merkezi akışı (sözleşme 3.14) ---

    internal fun customerCenterActions(activity: () -> Activity?, locale: String): CustomerCenterActions = object : CustomerCenterActions {
        override fun supportedOfferTypes(target: CustomerCenterTarget): Set<String> {
            val types = setOf("pause", "support", "message", "promotional_access")
            // Satın alma gerektiren teklif yalnız Play aboneliğinde ve SDK'nın satın alma yapabildiği kipte gösterilir.
            val canPurchase = !observerMode && !useTestStore && amazon == null && target.store == Store.GOOGLE.value && activity() != null
            return if (canPurchase) types + setOf("google_offer", "switch_plan") else types
        }

        override suspend fun config(target: CustomerCenterTarget, sessionId: String): CustomerCenterConfig =
            api.getCustomerCenter(identity.currentAppUserId, target, locale, sessionId)

        override fun track(events: List<CustomerCenterEventDraft>) {
            if (events.isEmpty()) return
            events.forEach { draft ->
                eventQueue.add(CustomerCenterEvent(PaywallEvent.newId(), identity.currentAppUserId, clock(), draft, locale))
            }
            scope.launch { flushEvents() }
        }

        override suspend fun purchase(offer: CustomerCenterConfig.Offer, target: CustomerCenterTarget): CustomerInfo =
            purchaseCenterOffer(
                activity() ?: throw MonaryoException(MonaryoException.STORE_PROBLEM, "Satın alma ekranı için etkinlik bulunamadı."),
                offer,
                target,
            ).customerInfo

        override suspend fun claimAccess(target: CustomerCenterTarget, offerId: String, sessionId: String): CustomerInfo {
            api.claimCustomerCenterAccess(identity.currentAppUserId, target, offerId, sessionId)
            return getCustomerInfo(forceRefresh = true)
        }
    }

    /**
     * Google teklifini ya da plan geçişini satın alır. Aynı ürünün teklifi değişim parametresi olmadan alınır (Play
     * Console'daki varsayılan mod uygulanır); başka ürüne geçişte eski abonelik değiştirilir.
     */
    private suspend fun purchaseCenterOffer(
        activity: Activity,
        offer: CustomerCenterConfig.Offer,
        target: CustomerCenterTarget,
    ): PurchaseResult = purchaseMutex.withLock {
        requirePurchasesEnabled()
        val productId = offer.productId.orEmpty()
        val offerIdentifier = offer.offerIdentifier.takeIf { offer.type == "google_offer" }
        val pkg = billing.queryProductDetails(listOf(productId.substringBefore(':')), ProductType.SUBS).firstOrNull()
            ?.let { ProductMatcher.subscriptionPackage(productId, offerIdentifier, it) }
            ?: throw MonaryoException(MonaryoException.PRODUCT_NOT_AVAILABLE, "Play '$productId' ürününü ya da teklifini döndürmedi.")
        val context = PurchaseContext.of(pkg)
        attemptPurchase(pkg, context) {
            changePlaySubscription(activity, pkg, SubscriptionReplacementMode.AUTOMATIC, target.productId, context)
        }
    }

    /**
     * Customer Center'ı tam ekran modal olarak gösterir. Kullanıcı kapattığında [listener] çağrılır: ekran
     * açıkken geri yükleme yapıldıysa [PresentationResult.Restored], aksi halde [PresentationResult.Cancelled].
     */
    @JvmOverloads
    public fun presentCustomerCenter(
        activity: Activity,
        options: CustomerCenterOptions = CustomerCenterOptions(),
        listener: PresentationResultListener? = null,
    ) {
        MonaryoPresentationActivity.start(activity, PresentationRegistry.Request.CustomerCenter(options, listener))
    }

    /**
     * Paywall metinlerindeki özel değişkenlerin (`{{custom.ad}}`) değerlerini verir; sonraki çağrı öncekinin yerine geçer.
     * Değer verilmeyen değişkende belgenin varsayılan metni yazılır.
     *
     * Değerler düz metindir (denetim ve yazı yönü karakterleri ayıklanır, en çok 200 karakter), yalnız bellekte tutulur,
     * sunucuya gönderilmez ve [logOut] ile silinir. Adı küçük harfle başlamayan, harf, rakam ve `_` dışında karakter içeren ya
     * da 32 karakterden uzun olan değişken yok sayılır.
     */
    public fun setPaywallVariables(variables: Map<String, String>) {
        paywallVariables = PaywallVariables.sanitize(variables)
    }

    /**
     * Paywall olayını kalıcı kuyruğa ekler ve gönderimi başlatır (sözleşme 3.6). Teklifte paywall yoksa
     * olay üretilmez.
     */
    internal fun enqueuePaywallEvent(
        type: PaywallEventType,
        offering: Offering,
        packageId: String? = null,
        locale: String? = null,
        exitOffer: Boolean = false,
        surveyOption: String? = null,
    ): PaywallEvent? {
        val paywall = offering.paywall ?: return null
        val event = PaywallEvent(
            id = PaywallEvent.newId(),
            type = type,
            appUserId = identity.currentAppUserId,
            occurredAtMillis = clock(),
            offeringId = offering.identifier,
            paywallId = paywall.id,
            paywallVersion = paywall.version,
            experimentId = paywall.experimentId,
            variant = paywall.variant,
            packageId = packageId,
            locale = locale,
            // Yalnız sunucudan gelen yerleşim bildirilir: alanı tanımayan eski sunucu olayı reddederdi.
            placement = paywall.placement,
            exitOffer = exitOffer,
            surveyOption = surveyOption.takeIf { type == PaywallEventType.PAYWALL_SURVEY_RESPONSE },
        )
        eventQueue.add(event)
        scope.launch { flushEvents() }
        return event
    }

    /**
     * Kendi paywall'unu çizen uygulamalar için paywall olayı bildirir (sözleşme 3.6); hazır [Paywall] bunu kendisi yapar.
     *
     * Olay önce cihazda saklanır; ağ yoksa sonra aynı kimlikle yeniden gönderilir. Teklifte paywall yoksa olay üretilmez.
     *
     * @param packageId [PaywallEventType.PURCHASE_STARTED] için zorunlu paket kimliği.
     * @param locale Verilmezse cihazın dili.
     * @param surveyOption [PaywallEventType.PAYWALL_SURVEY_RESPONSE] için zorunlu anket seçeneği kimliği; öteki türlerde gönderilmez.
     * @throws MonaryoException [PaywallEventType.PURCHASE_STARTED] olayında [packageId], [PaywallEventType.PAYWALL_SURVEY_RESPONSE]
     *   olayında geçerli bir [surveyOption] yoksa `validation_failed`.
     */
    @JvmOverloads
    public fun trackPaywallEvent(
        type: PaywallEventType,
        offering: Offering,
        packageId: String? = null,
        locale: String? = null,
        surveyOption: String? = null,
    ) {
        if (type == PaywallEventType.PURCHASE_STARTED && packageId.isNullOrEmpty()) {
            throw MonaryoException(
                MonaryoException.VALIDATION_FAILED,
                "purchase_started olayında packageId zorunludur.",
                fields = mapOf("packageId" to "required"),
            )
        }
        if (type == PaywallEventType.PAYWALL_SURVEY_RESPONSE && !PaywallExitSurvey.isValidOptionId(surveyOption)) {
            throw MonaryoException(
                MonaryoException.VALIDATION_FAILED,
                "paywall_survey_response olayında geçerli bir surveyOption zorunludur.",
                fields = mapOf("surveyOption" to if (surveyOption.isNullOrEmpty()) "required" else "invalid"),
            )
        }
        enqueuePaywallEvent(type, offering, packageId, locale ?: Locale.getDefault().toLanguageTag(), surveyOption = surveyOption)
    }

    /** Bekleyen paywall ve akış olaylarını hemen göndermeyi dener. Olaylar kendiliğinden de gönderilir; hata fırlatılmaz. */
    public suspend fun flushPaywallEvents() {
        flushEvents()
    }

    /** Kuyruktaki olayları göndermeyi dener; geçici hatada olaylar kuyrukta kalır. */
    internal suspend fun flushEvents() {
        eventDispatcher.flush()
    }

    internal fun pendingEvents(): List<QueuedEvent> = eventQueue.all()

    /** İşlemi Monaryo'ya gönderir; başarılıysa tüketilebilir ürünü tüketir ve durumu günceller. */
    private suspend fun syncPurchase(
        purchase: Purchase,
        isSubscription: Boolean,
        presentedOfferingId: String? = null,
        priceMicros: Long? = null,
        currency: String? = null,
        opensAccess: Boolean = true,
    ): CustomerInfo {
        val productId = purchase.products.firstOrNull()
            ?: throw MonaryoException(MonaryoException.STORE_PROBLEM, "Satın almada ürün kimliği yok.")
        val user = identity.currentAppUserId
        // Geçici hakkı olan satın alma ilk denemedeki alanlarla gönderilir; sunucu farklı gövdeyi reddeder.
        val report = provisional.grant(purchase.purchaseToken, user)?.report
            ?: PurchaseReport(presentedOfferingId, priceMicros, currency)
        val info = try {
            postPurchase(
                productId, purchase.purchaseToken, isSubscription, report.presentedOfferingId, report.priceMicros, report.currency,
            )
        } catch (e: MonaryoException) {
            if (opensAccess && !isConsumable(purchase, isSubscription)) openProvisional(purchase, user, report, e)
            throw e
        }
        // Tüketme yalnız Monaryo işlemi kaydettikten sonra yapılır; aksi halde jeton kaybolabilir.
        if (isConsumable(purchase, isSubscription)) {
            try {
                billing.consume(purchase.purchaseToken)
            } catch (e: CancellationException) {
                throw e
            } catch (e: MonaryoException) {
                // İşlem doğrulandı; tüketme bir sonraki başlatmada ya da geri yüklemede tekrar denenir.
                logger.warn("Tüketilebilir ürün tüketilemedi: $productId (${e.code})", e)
            }
        } else {
            // Tüketilebilir ürün tüketilene dek cihazda kalır ve tüketme sonraki taramada yeniden denenir.
            settledTokens += purchase.purchaseToken
        }
        return info
    }

    private suspend fun postPurchase(
        productId: String,
        purchaseToken: String,
        isSubscription: Boolean,
        presentedOfferingId: String?,
        priceMicros: Long? = null,
        currency: String? = null,
    ): CustomerInfo {
        val user = identity.currentAppUserId
        val request = GooglePurchaseRequest(
            appUserId = user,
            productId = productId,
            purchaseToken = purchaseToken,
            isSubscription = isSubscription,
            presentedOfferingId = presentedOfferingId,
            priceMicros = priceMicros,
            currency = currency,
            observerMode = observerMode,
        )
        return reportPurchase(UnreportedPurchase.of(request, clock())) {
            val response = try {
                api.postPurchase(request)
            } catch (e: MonaryoException) {
                rejectProvisional(purchaseToken, e)
                throw e
            }
            settleProvisional(purchaseToken)
            accept(user, response)
        }
    }

    /**
     * Satın almayı Monaryo'ya bildirir. Sonuç belirsiz kalırsa (ağ hatası, 429, 5xx ya da çağrının iptali) satın alma kalıcı
     * listeye yazılır ve açılışta ya da uygulama öne geldiğinde yeniden denenir; sunucu bildirimi kabul ya da kalıcı
     * olarak reddedince kayıt silinir.
     */
    private suspend fun reportPurchase(purchase: UnreportedPurchase, send: suspend () -> CustomerInfo): CustomerInfo {
        val info = try {
            send()
        } catch (e: CancellationException) {
            unreportedPurchases.add(purchase)
            throw e
        } catch (e: MonaryoException) {
            if (e.isTransient) unreportedPurchases.add(purchase) else unreportedPurchases.remove(purchase.id)
            throw e
        }
        unreportedPurchases.remove(purchase.id)
        return info
    }

    /**
     * Bildirilemeyen satın almaları yeniden gönderir. Bildirim, satın almanın yapıldığı kimliğe yazılır; kimlik o
     * zamandan beri değiştiyse yanıt geçerli kullanıcının durumuna uygulanmaz.
     *
     * @param skip Bu turda mağaza taramasının zaten denediği kayıtlar.
     * @return Gönderimi yarıda bırakan geçici hata; yoksa `null`.
     */
    private suspend fun retryUnreportedPurchases(skip: Set<String>): MonaryoException? {
        for (purchase in unreportedPurchases.all()) {
            if (purchase.id in skip) continue
            try {
                val response = purchase.toGoogleRequest()?.let { api.postPurchase(it) }
                    ?: purchase.toAmazonRequest()?.let { api.postPurchase(it) }
                unreportedPurchases.remove(purchase.id)
                if (response == null) continue
                if (purchase.store == UnreportedPurchase.STORE_GOOGLE) {
                    settledTokens += purchase.token
                    settleProvisional(purchase.token)
                }
                if (purchase.appUserId == identity.currentAppUserId) accept(purchase.appUserId, response)
                logger.info("Daha önce bildirilemeyen satın alma Monaryo'ya bildirildi (${purchase.store}).")
            } catch (e: CancellationException) {
                throw e
            } catch (e: MonaryoException) {
                if (e.isTransient) {
                    // Ağ ya da sunucu hâlâ erişilemez; kalan kayıtlar da aynı sonucu verir.
                    logger.debug("Bildirilemeyen satın alma yine gönderilemedi (${e.code}); sonra yeniden denenecek.")
                    return e
                }
                unreportedPurchases.remove(purchase.id)
                if (purchase.store == UnreportedPurchase.STORE_GOOGLE) {
                    rejectedPurchases.add(purchase.token)
                    rejectProvisional(purchase.token, e)
                }
                logger.error("Bildirilemeyen satın almayı sunucu reddetti (${e.code}); listeden silindi.", e)
            }
        }
        return null
    }

    /**
     * Play'in işlemle ilgili uygulama içi iletilerini gösterir: aboneliğin ödemesi reddedildiğinde kullanıcı, ödeme yöntemini
     * uygulamadan çıkmadan düzeltebileceği bir şerit görür. Gösterilecek ileti yoksa hiçbir şey olmaz. Kullanıcı ödemeyi
     * düzeltirse (`SUBSCRIPTION_STATUS_UPDATED`) abonelikler yeniden taranıp Monaryo'ya bildirilir ve
     * [customerInfoFlow] güncellenir.
     *
     * Ana ekranın `onResume` çağrısında çağırın; Play aynı iletiyi günde en çok bir kez gösterir. Hata fırlatmaz; sorunlar
     * günlüğe yazılır. Test Store ve Amazon kipinde bir şey yapmaz.
     */
    public fun showInAppMessages(activity: Activity) {
        if (useTestStore || amazon != null) {
            logger.debug("Uygulama içi iletiler yalnız Google Play'de gösterilir.")
            return
        }
        scope.launch {
            val response = try {
                billing.showInAppMessages(activity)
            } catch (e: CancellationException) {
                throw e
            } catch (e: MonaryoException) {
                logger.warn("Play uygulama içi iletisi gösterilemedi (${e.code}).", e)
                return@launch
            }
            if (response.subscriptionStatusUpdated) syncUpdatedSubscription(response.purchaseToken)
        }
    }

    /** Uygulama içi iletiden sonra durumu değişen aboneliği (Play jetonunu verdiyse yalnız onu) yeniden bildirir. */
    private suspend fun syncUpdatedSubscription(purchaseToken: String?) {
        try {
            val subscriptions = billing.queryPurchases(ProductType.SUBS).filter(::isPurchased)
            val updated = subscriptions.filter { it.purchaseToken == purchaseToken }.ifEmpty { subscriptions }
            if (updated.isEmpty()) {
                getCustomerInfo(forceRefresh = true)
                return
            }
            updated.forEach { syncQuietly(it, isSubscription = true) }
        } catch (e: CancellationException) {
            throw e
        } catch (e: MonaryoException) {
            logger.warn("Güncellenen abonelik eşitlenemedi (${e.code}).", e)
        }
    }

    /** Satın alma akışı dışında gelen (örn. beklemeden tamamlanan) işlemleri bildirir. */
    private suspend fun handleExternalPurchases(purchases: List<Purchase>) {
        // Play aynı satın almayı yeniden bildirebilir; bu oturumda sonuçlanan jeton ikinci kez gönderilmez.
        val completed = purchases.filter {
            isPurchased(it) && it.purchaseToken !in settledTokens && !rejectedPurchases.contains(it.purchaseToken)
        }
        if (completed.isEmpty()) return
        if (!observerMode) {
            // Bildirim şimdi başarısız olsa da sonraki taramada başarılınca `purchase_completed` gönderilir. Bekleyen
            // satın almanın kaydı varsa korunur.
            completed.forEach { purchase ->
                val productId = purchase.products.firstOrNull() ?: return@forEach
                pendingPurchases.put(PendingPurchaseStore.googleKey(purchase.purchaseToken), productId, PurchaseContext.NONE)
            }
        }
        val subTokens = try {
            billing.queryPurchases(ProductType.SUBS).map { it.purchaseToken }.toSet()
        } catch (e: CancellationException) {
            throw e
        } catch (e: MonaryoException) {
            logger.warn("Abonelik listesi alınamadı (${e.code}); güncelleme açılışta yeniden denenecek.", e)
            return
        }
        completed.forEach { syncQuietly(it, isSubscription = it.purchaseToken in subTokens) }
    }

    /** Arka plan eşitlemesi: tek bir işlemin hatası diğerlerini engellemez. */
    private suspend fun syncQuietly(purchase: Purchase, isSubscription: Boolean) {
        val pendingKey = PendingPurchaseStore.googleKey(purchase.purchaseToken)
        try {
            syncPurchase(purchase, isSubscription)
        } catch (e: CancellationException) {
            throw e
        } catch (e: MonaryoException) {
            if (e.status != null && e.status in 400..499 && !e.isTransient) {
                // Sunucu jetonu kalıcı olarak reddetti; uygulama yeniden açılsa da yeniden gönderilmez.
                settledTokens += purchase.purchaseToken
                rejectedPurchases.add(purchase.purchaseToken)
                pendingPurchases.take(pendingKey)
                logger.error("Sunucu işlemi reddetti: ${purchase.products} (${e.code}).", e)
            } else {
                logger.warn("İşlem Monaryo'ya bildirilemedi: ${purchase.products} (${e.code}).", e)
            }
            return
        }
        // Beklemeden tamamlanan ya da akış dışında gelen satın alma: sonuç olayı burada gönderilir (sözleşme 3.6.1).
        pendingPurchases.take(pendingKey)?.let { pending ->
            trackPurchaseEvent(PurchaseEventType.PURCHASE_COMPLETED, pending.productId, pending.context)
        }
    }

    private fun isConsumable(purchase: Purchase, isSubscription: Boolean): Boolean =
        !observerMode && !isSubscription && purchase.products.any(consumables::contains)

    /**
     * Önceki oturumdan kalan, onaylanmamış ya da tüketilmemiş işlemleri Monaryo'ya bildirir.
     * Play, üç gün içinde onaylanmayan satın almaları iade ettiği için açılışta ve uygulama öne geldiğinde çalışır
     * (`queryPurchasesAsync`); böylece uygulama dışında tamamlanan bekleyen ödemeler de yakalanır. Amazon kipinde süren satın
     * almanın makbuzunu ikinci kez göndermemek için o sırada atlanır.
     *
     * @return Bildirimi denenen satın almaların [UnreportedPurchase.id] değerleri.
     */
    internal suspend fun syncUnfinishedPurchases(): Set<String> {
        if (amazon != null) {
            if (purchaseMutex.isLocked) return emptySet()
            val result = amazon.syncUnfinished()
            result.delivered.forEach(::trackAmazonCompletion)
            return result.attempted.map { "${UnreportedPurchase.STORE_AMAZON}:$it" }.toSet()
        }
        val granted = provisional.grants(identity.currentAppUserId).map { it.token }.toSet()
        val (subs, inApps) = try {
            val subs = billing.queryPurchases(ProductType.SUBS).filter(::isPurchased)
            val inApps = billing.queryPurchases(ProductType.INAPP).filter(::isPurchased)
            closeMissingProvisional(granted, (subs + inApps).map { it.purchaseToken }.toSet())
            subs.filter { needsSync(it, isSubscription = true) } to inApps.filter { needsSync(it, isSubscription = false) }
        } catch (e: CancellationException) {
            throw e
        } catch (e: MonaryoException) {
            logger.warn("Bekleyen işlemler sorgulanamadı (${e.code}).", e)
            return emptySet()
        }
        subs.forEach { syncQuietly(it, isSubscription = true) }
        inApps.forEach { syncQuietly(it, isSubscription = false) }
        return (subs + inApps).map { "${UnreportedPurchase.STORE_GOOGLE}:${it.purchaseToken}" }.toSet()
    }

    /**
     * Onaylanmamış ya da tüketilmemiş işlem bildirilir. Play, sunucunun onayını yerel önbelleğine geç yansıttığından bu
     * oturumda sonuçlanan jetonlar yeniden gönderilmez.
     */
    private fun needsSync(purchase: Purchase, isSubscription: Boolean): Boolean {
        if (purchase.purchaseToken in settledTokens || rejectedPurchases.contains(purchase.purchaseToken)) return false
        return !purchase.isAcknowledged || isConsumable(purchase, isSubscription)
    }

    /** Onaylanan bekleyen Amazon satın alması teslim edildiğinde sonuç olayını gönderir. */
    private fun trackAmazonCompletion(receipt: AmazonReceipt) {
        val pending = receipt.termSku?.let { pendingPurchases.take(PendingPurchaseStore.amazonKey(it)) }
            ?: pendingPurchases.take(PendingPurchaseStore.amazonKey(receipt.sku))
            ?: return
        trackPurchaseEvent(PurchaseEventType.PURCHASE_COMPLETED, pending.productId, pending.context)
    }

    /** Sunucu yanıtını önbelleğe yazar; kullanıcı hâlâ geçerliyse akışı günceller. */
    private fun accept(user: String, response: SubscriberResponse): CustomerInfo {
        // Önbellekte yalnız sunucunun yanıtı durur; geçici haklar okunurken eklenir.
        cache.save(user, response.rawJson, response.customerInfo.verification)
        val info = present(user, response.customerInfo)
        if (identity.currentAppUserId == user) _customerInfo.value = info
        return info
    }

    private fun isPurchased(purchase: Purchase): Boolean =
        purchase.purchaseState == Purchase.PurchaseState.PURCHASED

    internal fun close() {
        resumeObserver?.stop()
        scope.cancel()
        billing.endConnection()
    }

    public companion object {
        /** Web ödeme durumunun sorulma aralığı ve en uzun bekleme (sözleşme 3.11.3). */
        private const val CHECKOUT_POLL_INTERVAL_MS = 2_000L
        private const val CHECKOUT_POLL_TIMEOUT_MS = 600_000L

        /** Varsayılan Monaryo API adresi. */
        public const val DEFAULT_BASE_URL: String = "https://api.monaryo.com"

        /** SDK sürümü. */
        public const val SDK_VERSION: String = MonaryoApi.SDK_VERSION

        /** Uygulama öne geldiğinde Play taramasının ve bildirim yinelemesinin en kısa aralığı. */
        internal const val FOREGROUND_SYNC_MIN_INTERVAL_MILLIS: Long = 60_000L
        private const val NEVER = Long.MIN_VALUE

        /** Geçici haklı satın almanın ilk ve en uzun yeniden gönderim aralığı. */
        private const val PROVISIONAL_RETRY_MILLIS: Long = 30_000L
        private const val PROVISIONAL_MAX_RETRY_MILLIS: Long = 15 * 60_000L

        /**
         * SDK'nın Logcat'e (`Monaryo` etiketi) yazdığı en ayrıntılı düzey; varsayılan [LogLevel.WARN]. [configure]
         * çağrısından önce de ayarlanabilir. Günlüğe jeton, anahtar ya da kişisel veri yazılmaz.
         */
        @JvmStatic
        public var logLevel: LogLevel
            get() = AndroidLogger.level
            set(value) {
                AndroidLogger.level = value
            }

        @Volatile
        private var instance: Monaryo? = null

        /** [configure] ile oluşturulan örnek. Yapılandırılmadan erişilirse [IllegalStateException] fırlatır. */
        @JvmStatic
        public val shared: Monaryo
            get() = instance ?: throw IllegalStateException(
                "Monaryo yapılandırılmadı. Önce Monaryo.configure(context, apiKey) çağırın.",
            )

        /** SDK'nın yapılandırılıp yapılandırılmadığı. */
        @JvmStatic
        public val isConfigured: Boolean get() = instance != null

        /**
         * SDK'yı yapılandırır; genellikle `Application.onCreate` içinde bir kez çağrılır.
         * Tekrar çağrılırsa önceki örnek kapatılır.
         *
         * @param apiKey Herkese açık anahtar (`mpk_`). Gizli anahtar (`msk_`) reddedilir.
         * @param appUserId Geliştiricinin kullanıcı kimliği; verilmezse kalıcı anonim kimlik kullanılır.
         * @param baseUrl Monaryo API adresi; varsayılan [DEFAULT_BASE_URL].
         * @param consumableProductIds Satın alındıktan sonra tüketilecek tek seferlik Play ürün kimlikleri. Konsolda
         *   "tüketilebilir" türüyle tanımlanan ürünler tekliflerle birlikte sunucudan da gelir; burada yalnız konsolda
         *   olmayanlar verilmelidir.
         * @param entitlementVerification İmzalı yanıt doğrulama kipi (sözleşme 3.7.3); varsayılan
         * [EntitlementVerificationMode.INFORMATIONAL].
         * @param signingPublicKeys Uygulamaya gömülü Ed25519 açık anahtarları (32 bayt, standart base64). Verilirse
         * yalnız bunlar kullanılır ve `/sdk/v1/keys` okunmaz.
         * @param useTestStore `true` ise satın almalar Monaryo Test Store'a yazılır, Play Billing çağrılmaz
         * (sözleşme 3.9; Test Store konsoldan açılmış olmalı). Yalnız geliştirme ve test için.
         * @param observerMode `true` ise satın almayı uygulamanın kendi Play Billing kodu yapar; onaylama ve tüketme
         * uygulamada kalır, SDK işlemleri yalnız bildirir ([recordPurchase], [syncPurchases]). [useTestStore] ile birlikte
         * kullanılamaz.
         * @param store Satın almaların yapılacağı mağaza: [Store.GOOGLE] (varsayılan) ya da [Store.AMAZON]. Amazon için
         * uygulamaya `com.monaryo:monaryo-android-amazon` bağımlılığı ve Amazon açık anahtarı eklenir (gözlemci kipinde
         * gerekmez). Amazon'a ve Play'e ayrı yapılar çıkarın; mağaza yapılandırmayla seçilir, cihazdan tahmin edilmez.
         * @param offlinePurchaseAccess Monaryo sunucusuna ulaşılamazken (ağ hatası ya da 5xx) yapılan satın alma, Play'in
         * `PURCHASED` bildirimiyle en çok 3 gün geçici hak açsın mı (sözleşme 7.7)? Verilmezse
         * [EntitlementVerificationMode.INFORMATIONAL] kipinde açık, [EntitlementVerificationMode.ENFORCED] kipinde kapalıdır;
         * [EntitlementVerificationMode.DISABLED] kipinde, gözlemci kipinde, Test Store'da ve Amazon'da hiç çalışmaz.
         * @throws IllegalArgumentException `baseUrl`, `signingPublicKeys`, `store` ya da kip birleşimi geçersizse.
         * @throws MonaryoException [MonaryoException.BILLING_UNAVAILABLE] `Store.AMAZON` seçilip Amazon modülü eklenmediyse.
         */
        @JvmStatic
        @JvmOverloads
        public fun configure(
            context: Context,
            apiKey: String,
            appUserId: String? = null,
            baseUrl: String? = null,
            consumableProductIds: Set<String> = emptySet(),
            entitlementVerification: EntitlementVerificationMode = EntitlementVerificationMode.INFORMATIONAL,
            signingPublicKeys: List<String> = emptyList(),
            useTestStore: Boolean = false,
            observerMode: Boolean = false,
            store: Store = Store.GOOGLE,
            offlinePurchaseAccess: Boolean? = null,
        ): Monaryo {
            validateApiKey(apiKey)
            val url = validateBaseUrl(baseUrl ?: DEFAULT_BASE_URL)
            val embeddedKeys = ResponseSignature.parseEmbeddedKeys(signingPublicKeys)
            val appContext = context.applicationContext
            // Modül eksikliği sessizce ertelenmez; yapılandırmada bildirilir.
            val amazon = if (store == Store.AMAZON && !useTestStore && !observerMode) AmazonModule.load() else null
            val monaryo = Monaryo(
                apiKey = apiKey,
                appUserId = appUserId,
                baseUrl = url,
                consumableProductIds = consumableProductIds,
                httpClient = UrlConnectionHttpClient(),
                billing = if (store == Store.AMAZON) NoPlayBilling else PlayBillingGateway(appContext, AndroidLogger),
                store = SharedPreferencesStore(appContext),
                logger = AndroidLogger,
                clock = System::currentTimeMillis,
                sleeper = { delay(it) },
                scope = CoroutineScope(SupervisorJob() + Dispatchers.Default),
                syncPendingPurchasesOnStart = true,
                deviceInfo = AndroidDeviceInfo(appContext),
                entitlementVerification = entitlementVerification,
                signingPublicKeys = embeddedKeys,
                useTestStore = useTestStore,
                observerMode = observerMode,
                billingStore = store,
                amazonClientFactory = amazon?.let { factory -> { onUnclaimed -> factory.create(appContext, onUnclaimed) } },
                startResumeObserver = { onResume -> ResumeObserver.start(appContext, onResume) },
                offlinePurchaseAccess = offlinePurchaseAccess,
            )
            synchronized(this) {
                instance?.close()
                instance = monaryo
            }
            return monaryo
        }

        /** Herkese açık anahtar biçimini doğrular; `msk_` ile başlayan gizli anahtarları reddeder. */
        internal fun validateApiKey(apiKey: String) {
            val key = apiKey.trim()
            if (key.startsWith("msk_")) {
                throw MonaryoException(
                    code = MonaryoException.INVALID_API_KEY,
                    message = "Gizli anahtar (msk_) mobil uygulamada kullanılamaz; herkese açık anahtar (mpk_) kullanın.",
                )
            }
            if (!key.startsWith("mpk_") || key.length <= "mpk_".length || key != apiKey) {
                throw MonaryoException(
                    code = MonaryoException.INVALID_API_KEY,
                    message = "Geçersiz API anahtarı; 'mpk_' ile başlayan herkese açık anahtar bekleniyor.",
                )
            }
        }

        internal fun validateBaseUrl(baseUrl: String): String {
            val url = baseUrl.trim().trimEnd('/')
            require(url.startsWith("https://") || url.startsWith("http://")) {
                "baseUrl http:// ya da https:// ile başlamalıdır."
            }
            return url
        }

        /** Play'e ham kimlik yerine kimliğin SHA-256 özeti gönderilir (en çok 64 karakter). */
        internal fun obfuscate(appUserId: String): String =
            MessageDigest.getInstance("SHA-256").digest(appUserId.toByteArray(Charsets.UTF_8))
                .joinToString("") { "%02x".format(it) }

        /**
         * Teklif kodunun açılacak adresi: `redemptionUrl`, yoksa `https://play.google.com/redeem?code=<kod>`.
         *
         * @throws MonaryoException teklif Google teklif kodu değilse ya da kod/adres yoksa.
         */
        internal fun offerCodeRedemptionUrl(offer: StoreOffer): String {
            if (offer.store != Store.GOOGLE || offer.kind != OfferKind.OFFER_CODE) {
                throw MonaryoException(
                    MonaryoException.OFFER_NOT_SUPPORTED,
                    "Android'de yalnız Google teklif kodları kullanılabilir (${offer.store.value}/${offer.kind.value}).",
                )
            }
            offer.redemptionUrl?.takeIf { it.startsWith("https://") }?.let { return it }
            val code = offer.code?.takeIf { it.isNotBlank() } ?: throw MonaryoException(
                MonaryoException.OFFER_NOT_ELIGIBLE,
                "'${offer.offerIdentifier}' teklif kodu yok; abone teklife uygun değil.",
            )
            return "https://play.google.com/redeem?code=" + URLEncoder.encode(code, "UTF-8").replace("+", "%20")
        }

        internal fun setSharedForTesting(monaryo: Monaryo?) {
            synchronized(this) { instance = monaryo }
        }
    }
}
