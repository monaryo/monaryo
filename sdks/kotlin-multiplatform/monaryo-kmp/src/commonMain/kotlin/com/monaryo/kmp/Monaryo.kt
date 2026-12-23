package com.monaryo.kmp

import com.monaryo.kmp.internal.AccountIdentifiers
import com.monaryo.kmp.internal.MonaryoClient
import com.monaryo.kmp.internal.NativeBridge
import com.monaryo.kmp.internal.platformNativeBridge
import kotlinx.atomicfu.locks.SynchronizedObject
import kotlinx.atomicfu.locks.synchronized
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.filterNotNull

/**
 * Monaryo Kotlin Multiplatform SDK'sının giriş noktası.
 *
 * ```kotlin
 * Monaryo.configure(apiKey = "mpk_…")
 * val info = Monaryo.getCustomerInfo()
 * if (info.isEntitlementActive("premium")) { … }
 * ```
 *
 * Bu paket bir sarmalayıcıdır: iOS'ta MonaryoSwift (StoreKit 2), Android'de com.monaryo (Play Billing) SDK'sına
 * köprü kurar; ağ ve mağaza işlemlerini yerel SDK yapar. Ağ ve mağaza işlemleri askıya alınan işlevlerdir ve hata
 * durumunda [MonaryoException] fırlatır; [logLevel], [showInAppMessages], [deferStoreMessages], [appAccountToken] ve
 * [obfuscatedAccountId] askıya alınmaz ve hata fırlatmaz.
 */
public object Monaryo {
    /** Paket sürümü. */
    public const val SDK_VERSION: String = "1.5.0"

    private val lock = SynchronizedObject()
    private var client: MonaryoClient? = null
    private val customerInfoState = MutableStateFlow<CustomerInfo?>(null)
    private var currentLogLevel = LogLevel.WARN

    /** Testlerde platform köprüsünü geçersiz kılar. */
    internal var bridgeOverride: (() -> NativeBridge)? = null

    /** `configure` çağrıldı mı? */
    public val isConfigured: Boolean get() = synchronized(lock) { client }?.isConfigured == true

    /**
     * Yerel SDK'nın sistem günlüğüne (iOS `os.Logger`, alt sistem `com.monaryo.sdk`; Android Logcat, `Monaryo` etiketi)
     * yazacağı en ayrıntılı düzey; varsayılan [LogLevel.WARN]. [configure] çağrısından önce de sonra da ayarlanabilir:
     * önce ayarlanan değer yapılandırmayla birlikte, sonra ayarlanan hemen yerel SDK'ya iletilir. Günlüğe anahtar, jeton,
     * kullanıcı kimliği ya da e-posta yazılmaz.
     */
    public var logLevel: LogLevel
        get() = synchronized(lock) { currentLogLevel }
        set(value) {
            val active = synchronized(lock) {
                currentLogLevel = value
                client
            }
            active?.setLogLevel(value)
        }

    /** Son bilinen abone bilgisi (ağ çağrısı yapmaz); henüz alınmadıysa `null`. */
    public val cachedCustomerInfo: CustomerInfo? get() = synchronized(lock) { client }?.cachedCustomerInfo

    /**
     * Abone bilgisi değiştiğinde (satın alma, yenileme, geri yükleme, kimlik değişikliği) yeni değeri yayar. Aynı
     * içerik tekrar yayılmaz. Toplamaya başlandığında bilinen bir değer varsa hemen verilir. Yapılandırmadan önce
     * de toplanabilir; akış yeniden yapılandırmada geçerliliğini korur.
     */
    public val customerInfoFlow: Flow<CustomerInfo> = customerInfoState.filterNotNull()

    /**
     * SDK'yı yapılandırır; uygulama açılışında bir kez çağrılır. Android'de uygulama bağlamı ve etkin `Activity`
     * otomatik yakalanır (manifest'e eklenen `MonaryoKmpInitProvider`), `Context` verilmez.
     *
     * @param apiKey Herkese açık anahtar (`mpk_`). Gizli anahtar (`msk_`) `secret_key_not_allowed` ile reddedilir
     * ve yerel katmana hiç iletilmez.
     * @param appUserId Kendi kullanıcı kimliğiniz; verilmezse kalıcı anonim kimlik (`$anon:<uuid>`) kullanılır.
     * @param baseUrl API adresi; varsayılan `https://api.monaryo.com`.
     * @param entitlementVerification İmzalı yanıt doğrulama kipi (sözleşme 3.7.3).
     * @param signingPublicKeys Uygulamaya gömülü Ed25519 açık anahtarları (32 bayt, standart base64). Verilirse
     * yalnız bunlar kullanılır.
     * @param useTestStore `true` ise satın almalar gerçek mağaza yerine Monaryo Test Store'a yazılır (sözleşme 3.9).
     * @param androidConsumableProductIds Android: satın alındıktan sonra tüketilecek tek seferlik Play ürünleri.
     * iOS'ta yok sayılır.
     * @param observerMode Gözlemci kipi: uygulama kendi satın alma kodunu korur, Monaryo işlemleri yalnız kaydeder.
     * SDK işlem bitirmez, onaylamaz (acknowledge) ve tüketmez; satın almayı [recordPurchase] ile bildirin. [purchase],
     * [changeSubscription] ve [presentPaywall] `observer_mode_enabled` verir. [useTestStore] ile birlikte kullanılamaz.
     * @param androidStore Android yapısının mağazası; varsayılan Google Play. [AndroidStore.AMAZON] yalnız Amazon Appstore'a
     * çıkan yapıda kullanılır ve uygulamada `com.monaryo:monaryo-android-amazon` bağımlılığını ister; yoksa satın alma
     * `billing_unavailable` verir. iOS'ta Amazon yoktur, değer yok sayılır.
     * @param offlinePurchaseAccess Monaryo sunucusuna ulaşılamazken (ağ hatası ya da 5xx) yapılan satın alma, mağazanın
     * cihazda doğruladığı işleme ve sunucunun önceden imzalayıp gönderdiği ürün-hak eşlemesine dayanarak geçici hak açsın mı
     * (sözleşme 7.7)? En çok 3 gün sürer, hakta [EntitlementInfo.isProvisional] görünür; sunucuya ulaşılınca sunucunun
     * yanıtı geçerli olur. Verilmezse `INFORMATIONAL` kipinde açık, `ENFORCED` kipinde kapalıdır. `DISABLED` kipinde,
     * gözlemci kipinde, Test Store'da ve Amazon'da her zaman kapalıdır.
     * @param purchaseIntentListener iOS: App Store'dan başlatılan satın almalarda (StoreKit `PurchaseIntent`, iOS 16.4+)
     * çağrılır. Verilmezse yerel SDK satın almayı hemen tamamlar (varsayılan davranış). Verilirse SDK satın almayı erteler ve
     * niyeti bu dinleyiciye bildirir; uygulama hazır olduğunda (ör. oturum açıldıktan ya da karşılama bittikten sonra)
     * [purchase] ile başlatır, hemen satın almak için dinleyicide bir eşyordam başlatıp [purchase] çağırır. Dinleyici
     * herhangi bir iş parçacığında çağrılabilir. Gözlemci kipinde ve Test Store'da yerel SDK bu satın almaları dinlemez;
     * Android'de hiç çağrılmaz.
     * @throws MonaryoException Yapılandırma geçersizse ya da yerel SDK başlatılamazsa.
     */
    public suspend fun configure(
        apiKey: String,
        appUserId: String? = null,
        baseUrl: String? = null,
        entitlementVerification: EntitlementVerificationMode = EntitlementVerificationMode.INFORMATIONAL,
        signingPublicKeys: List<String> = emptyList(),
        useTestStore: Boolean = false,
        androidConsumableProductIds: Set<String> = emptySet(),
        observerMode: Boolean = false,
        androidStore: AndroidStore = AndroidStore.GOOGLE,
        offlinePurchaseAccess: Boolean? = null,
        purchaseIntentListener: ((StorePurchaseIntent) -> Unit)? = null,
    ) {
        // Doğrulama köprü oluşturulmadan yapılır: geçersiz yapılandırma önceki örneği bozmaz.
        val args = MonaryoClient.configureArgs(
            apiKey = apiKey,
            appUserId = appUserId,
            baseUrl = baseUrl,
            entitlementVerification = entitlementVerification,
            signingPublicKeys = signingPublicKeys,
            useTestStore = useTestStore,
            androidConsumableProductIds = androidConsumableProductIds,
            observerMode = observerMode,
            androidStore = androidStore,
            logLevel = logLevel,
            handlesPurchaseIntents = purchaseIntentListener != null,
            offlinePurchaseAccess = offlinePurchaseAccess,
        )
        val next = MonaryoClient((bridgeOverride ?: ::platformNativeBridge)()) { info -> publish(info) }
        val previous = synchronized(lock) {
            val old = client
            client = next
            old
        }
        previous?.detach()
        customerInfoState.value = null
        next.configure(args, purchaseIntentListener)
    }

    /** Geçerli kullanıcı kimliği (anonimse `$anon:…`). */
    public suspend fun getAppUserId(): String = requireClient().getAppUserId()

    /** Geçerli kimlik anonim mi? */
    public suspend fun isAnonymous(): Boolean = requireClient().isAnonymous()

    /**
     * Abone bilgisini döndürür (5 dakikalık önbellek; ağ yoksa önbellekteki değer).
     *
     * @param forceRefresh `true` ise önbellek atlanır.
     */
    public suspend fun getCustomerInfo(forceRefresh: Boolean = false): CustomerInfo = requireClient().getCustomerInfo(forceRefresh)

    /** Teklifleri mağaza fiyatlarıyla döndürür. Mağazada bulunamayan paketler atlanır. */
    public suspend fun getOfferings(): Offerings = requireClient().getOfferings(null)

    /**
     * Bir yerleşimin (placement) tekliflerini döndürür: [Offerings.current], konsolda bu yerleşime atanmış tekliftir.
     * Önbellek yerleşim başınadır.
     *
     * @param placement Konsoldaki yerleşim anahtarı (ör. `onboarding`); `null` ise [getOfferings] ile aynıdır.
     */
    public suspend fun getOfferings(placement: String?): Offerings = requireClient().getOfferings(placement)

    /**
     * Paketi satın alır ve Monaryo'da doğrular. Kullanıcı iptal ederse [MonaryoException.userCancelled] `true` olan
     * hata fırlatılır. Aynı anda ikinci satın alma `purchase_in_progress` döndürür.
     *
     * @param offer Verilirse paket bu teklifle alınır (sözleşme 3.8): iOS'ta Apple promosyon (sunucu imzalı) ve
     * win-back (iOS 18+), Android'de Google temel plan teklifi ([StoreOfferKind.DEVELOPER_OFFER]). Teklif kodları
     * satın alma değildir; [presentOfferCodeRedemption] kullanılır.
     */
    public suspend fun purchase(pkg: Package, offer: StoreOffer? = null): PurchaseResult = requireClient().purchase(pkg, offer)

    /**
     * `configure` çağrısındaki `purchaseIntentListener` ile bildirilen, ertelenmiş App Store satın almasını (iOS
     * `PurchaseIntent`) başlatır, Monaryo'da doğrular ve tamamlar. App Store'un seçtirdiği win-back teklifi varsa
     * uygulanır. Niyet başarılı satın almaya dek saklanır: kullanıcı iptal ederse aynı [intent] ile yeniden çağrılabilir.
     *
     * @throws MonaryoException [purchase] ile aynı hatalar; bekleyen niyet yoksa (ör. yeniden yapılandırmadan sonra)
     * `product_not_available`; gözlemci kipinde `observer_mode_enabled`; Android'de `unsupported_platform`.
     */
    public suspend fun purchase(intent: StorePurchaseIntent): PurchaseResult = requireClient().purchase(intent)

    /**
     * Etkin aboneliği başka bir plana geçirir (yükseltme/düşürme). Android'de eski satın alma cihazda otomatik bulunur ve
     * [replacementMode] ile Play'e bildirilir; [SubscriptionReplacementMode.DEFERRED] değişimde yeni plan dönem sonunda
     * başlar, dönen [CustomerInfo] o ana dek eski ürünü gösterir. iOS'ta değişimi App Store'daki abonelik grubu yönetir:
     * yükseltme hemen, düşürme dönem sonunda geçerli olur; [replacementMode] ve [oldProductId] yok sayılır.
     *
     * @param oldProductId Birden fazla etkin Play aboneliği varsa değiştirilecek olanın ürün kimliği.
     * @throws MonaryoException Android'de değiştirilecek abonelik yoksa `no_active_subscription`.
     */
    public suspend fun changeSubscription(
        pkg: Package,
        replacementMode: SubscriptionReplacementMode = SubscriptionReplacementMode.AUTOMATIC,
        oldProductId: String? = null,
    ): PurchaseResult = requireClient().changeSubscription(pkg, replacementMode, oldProductId)

    /**
     * Gözlemci kipinde uygulamanın kendi satın almasını Monaryo'ya bildirir. İşlemi bitirme/onaylama uygulamada kalır;
     * tüketilebilir ürünü bildirmeden önce bitirmeyin ya da tüketmeyin.
     *
     * @param transactionId iOS'ta zorunlu: StoreKit işlem kimliği.
     * @param purchaseToken Android'de zorunlu: `Purchase.getPurchaseToken()` değeri.
     * @param isSubscription Android: ürün abonelik mi? Verilmezse SDK cihazdaki satın almalardan bulur.
     * @param presentedOfferingId Satın almanın yapıldığı teklifin kimliği (raporlama için).
     * @throws MonaryoException Gözlemci kipi kapalıysa `observer_mode_required`; platformun istediği kimlik verilmediyse
     * `validation_failed`; işlem cihazda bulunamazsa `transaction_not_found`.
     */
    public suspend fun recordPurchase(
        productId: String,
        transactionId: String? = null,
        purchaseToken: String? = null,
        isSubscription: Boolean? = null,
        presentedOfferingId: String? = null,
    ): CustomerInfo = requireClient().recordPurchase(productId, transactionId, purchaseToken, isSubscription, presentedOfferingId)

    /**
     * Gözlemci kipinde uygulamanın Amazon Appstore SDK ile yaptığı satın almayı bildirir (sözleşme 3.12). `notifyFulfillment`
     * uygulamada kalır; onu bu çağrı başarıyla döndükten sonra yapın.
     *
     * @param receiptId `Receipt.getReceiptId()`.
     * @param amazonUserId Aynı yanıttaki `UserData.getUserId()`.
     * @param priceMicros Birim × 1.000.000; [currency] ile birlikte verilir. Verilmezse satış raporlara tutarsız girer.
     * @param currency ISO 4217 para birimi.
     * @throws MonaryoException iOS'ta `unsupported_platform`; gözlemci kipi kapalıysa `observer_mode_required`; değerler
     * eksikse ya da SDK [AndroidStore.AMAZON] ile yapılandırılmadıysa `validation_failed`.
     */
    public suspend fun recordAmazonPurchase(
        receiptId: String,
        amazonUserId: String,
        priceMicros: Long? = null,
        currency: String? = null,
        presentedOfferingId: String? = null,
    ): CustomerInfo = requireClient().recordAmazonPurchase(receiptId, amazonUserId, priceMicros, currency, presentedOfferingId)

    /** Cihazdaki geçerli işlemleri Monaryo'ya gönderir ve güncel abone bilgisini döndürür. */
    public suspend fun restorePurchases(): CustomerInfo = requireClient().restorePurchases(syncWithAppStore = false)

    /**
     * Cihazdaki geçerli işlemleri Monaryo'ya gönderir ve güncel abone bilgisini döndürür.
     *
     * @param syncWithAppStore iOS: `true` ise önce `AppStore.sync()` çağrılır. Kullanıcıdan App Store hesabının parolası
     * istenebildiği için yalnız kullanıcı "geri yükle" düğmesine bastığında ve beklenen satın alma görünmüyorsa açın;
     * kullanıcı parola ekranını kapatırsa `purchase_cancelled` fırlatılır. Android'de yok sayılır (Play'de geri yükleme
     * arayüz göstermez).
     */
    public suspend fun restorePurchases(syncWithAppStore: Boolean): CustomerInfo =
        requireClient().restorePurchases(syncWithAppStore)

    /**
     * Android: Play'in işlemle ilgili uygulama içi iletilerini gösterir. Aboneliğin ödemesi reddedildiğinde kullanıcı,
     * ödeme yöntemini uygulamadan çıkmadan düzeltebileceği bir şerit görür; düzeltirse satın almalar yeniden bildirilir
     * ve [customerInfoFlow] güncellenir. Ana ekran öne geldiğinde (`onResume`) çağırın; Play aynı iletiyi günde en çok
     * bir kez gösterir. Öndeki `Activity` otomatik kullanılır.
     *
     * iOS: [deferStoreMessages] ile bekletilen App Store iletilerini (ödeme sorunu, fiyat artışı onayı, win-back)
     * gösterir; bekleyen ileti yoksa bir şey yapmaz.
     *
     * Hata fırlatmaz: SDK yapılandırılmadıysa, etkin `Activity` ya da pencere yoksa, Test Store ya da Amazon kipinde
     * bir şey yapmaz.
     */
    public fun showInAppMessages() {
        synchronized(lock) { client }?.showInAppMessages()
    }

    /**
     * iOS (16+): App Store iletilerini kendiliğinden göstermek yerine [showInAppMessages] çağrılana kadar bekletir.
     * Çağrılmazsa StoreKit iletileri uygulama öne gelince kendisi gösterir; iletinin uygunsuz bir anda (oyun, ilk
     * kurulum) açılmasını önlemek için `configure` sonrasında bir kez çağırın. Android'de bir şey yapmaz; hata fırlatmaz.
     */
    public fun deferStoreMessages() {
        synchronized(lock) { client }?.deferStoreMessages()
    }

    /**
     * Paywall metinlerindeki özel değişkenlerin (`{{custom.ad}}`) değerlerini verir; sonraki çağrı öncekinin yerine geçer.
     * Değerler düz metindir (en çok 200 karakter), yalnız bellekte tutulur, sunucuya gönderilmez ve [logOut] ile silinir.
     * Değer verilmeyen değişkende belgenin varsayılan metni yazılır; adı geçersiz olan yok sayılır.
     */
    public suspend fun setPaywallVariables(variables: Map<String, String>) {
        requireClient().setPaywallVariables(variables)
    }

    /**
     * Bir kullanıcının satın almalarında StoreKit'e verilen `appAccountToken` değeri (sözleşme 7.6): [appUserId]'nin
     * (UTF-8) SHA-256 özetinin ilk 16 baytından üretilen, küçük harfli UUID metni. Yerel SDK bunu her satın almada
     * kendisi gönderir; gözlemci kipinde satın almayı kendi StoreKit kodunuzla yapıyorsanız aynı değeri
     * `Product.PurchaseOption.appAccountToken(_:)` ile verin. Saf işlevdir; yapılandırma gerektirmez.
     */
    public fun appAccountToken(appUserId: String): String = AccountIdentifiers.appAccountToken(appUserId)

    /**
     * Bir kullanıcının satın almalarında Play Billing'e verilen `obfuscatedAccountId` değeri (sözleşme 7.6):
     * [appUserId]'nin (UTF-8) SHA-256 özeti, 64 küçük harf onaltılık karakter. Yerel SDK bunu her satın almada kendisi
     * gönderir; gözlemci kipinde `BillingFlowParams.Builder.setObfuscatedAccountId` ile aynı değeri verin. Saf işlevdir;
     * yapılandırma gerektirmez.
     */
    public fun obfuscatedAccountId(appUserId: String): String = AccountIdentifiers.obfuscatedAccountId(appUserId)

    /** Mağaza işlemlerini kullanıcıya arayüz göstermeden Monaryo ile eşitler; geri yüklemeyle aynı işlemleri yapar. */
    public suspend fun syncPurchases(): CustomerInfo = requireClient().syncPurchases()

    /** Anonim kimliği kendi kullanıcı kimliğinize bağlar ya da kullanıcıyı değiştirir. */
    public suspend fun logIn(appUserId: String): LogInResult = requireClient().logIn(appUserId)

    /** Oturumu kapatır ve yeni bir anonim kimliğe geçer. */
    public suspend fun logOut(): CustomerInfo = requireClient().logOut()

    /**
     * Satın alma bağlantısında kimliksiz ödeyen alıcının hakkını geçerli kullanıcıya bağlar (sözleşme 3.16). Kod tek
     * kullanımlıktır; aynı kullanıcıyla yeniden çağırmak zararsızdır.
     *
     * @param codeOrUrl Alıcının ödeme sonuç sayfasında gördüğü kod ya da o sayfadaki düğmenin uygulamayı açtığı adres
     *   (`monaryo_code` parametresini taşır). Büyük küçük harf, boşluk ve tire fark etmez.
     * @throws MonaryoException Kod yoksa istek gönderilmeden `validation_failed`; sunucudan `redemption_code_invalid`,
     *   `redemption_code_expired`, `redemption_code_used` ya da `rate_limited`.
     */
    public suspend fun redeemWebPurchase(codeOrUrl: String): CustomerInfo = requireClient().redeemWebPurchase(codeOrUrl)

    /**
     * Paketin bu cihazda uygulamadan web ödemesiyle satılabileceğini söyler (sözleşme 3.11.7): paketin web ürünü var,
     * konsolda uygulamadan web ödemesi açık ve mağaza ülkesi seçilen ülkeler arasında. "Web ile satın al" düğmesini
     * yalnız `true` iken gösterin.
     */
    public suspend fun isWebPurchaseAvailable(pkg: Package): Boolean = requireClient().isWebPurchaseAvailable(pkg)

    /**
     * Paketi mağaza yerine ödeme sağlayıcınızın sayfasında satar; mağaza komisyonu ödenmez (sözleşme 3.11.7). Sayfa
     * uygulama içinde açılır (iOS'ta Safari görünümü, Android'de Custom Tab); ödeme tamamlanınca güncel [CustomerInfo]
     * döner.
     *
     * @param couponCode Konsolda tanımlı kupon kodu (1.5.0, sözleşme 3.11.2); boşluklar kırpılır, büyük harfe çevrilmez, boşsa
     *   gönderilmez. İndirimi ödeme sağlayıcısı uygular.
     * @throws MonaryoException Kullanıcı ödemeden kapatırsa `purchase_cancelled`; ayar kapalıysa
     *   `web_checkout_not_allowed`; mağaza ülkesi seçilmemişse `web_checkout_country_not_allowed`; kupon uygulanamazsa
     *   sunucunun `coupon_…` kodu (ödeme sayfası açılmaz); sağlayıcı ödemeyi tamamlamazsa `checkout_failed`.
     */
    public suspend fun purchaseOnWeb(pkg: Package, couponCode: String? = null): CustomerInfo =
        requireClient().purchaseOnWeb(pkg, couponCode)

    /**
     * Geçerli kullanıcının sanal para bakiyelerini sunucudan okur (sözleşme 3.10.1). Eski bakiye yanıltıcı olacağından
     * önbelleğe alınmaz. Satın almadan sonra bakiyeyi yenilemek için satın alma sonucunda ya da [customerInfoFlow]
     * toplayıcısında yeniden çağırın.
     */
    public suspend fun getWallet(): Wallet = requireClient().getWallet()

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
    ): WalletTransactionPage = requireClient().getWalletTransactions(currency, limit, cursor)

    /**
     * Geçerli kullanıcının cüzdanından harcar (sözleşme 3.10.2). `Idempotency-Key` çağrı başına bir kez üretilir ve
     * otomatik yeniden denemelerde aynı kalır. Harcama çevrimdışı kuyruğa alınmaz, yerel bakiye tahmin edilmez. Sonuç
     * belirsiz kalırsa (ağ hatası, 5xx) aynı girdiyi [MonaryoException.idempotencyKey] ile, kimlik değişmeden yeniden
     * gönderin. Hatalar: `insufficient_balance`, `client_spend_disabled`, `currency_not_found`,
     * `idempotency_key_reused`; geçersiz girdide istek gönderilmeden `validation_failed`.
     *
     * @param amount 1–1.000.000.000.
     * @param reference Kendi referansınız (ör. ürün kimliği), en çok 120 karakter.
     * @param idempotencyKey 1–200 yazdırılabilir ASCII karakter; verilmezse SDK üretir.
     */
    public suspend fun spendCurrency(
        currency: String,
        amount: Long,
        reference: String? = null,
        idempotencyKey: String? = null,
    ): WalletOperation = requireClient().spendCurrency(currency, amount, reference, idempotencyKey)

    /** Öznitelikleri yazar; değeri `null` olan öznitelik silinir (sözleşme 3.5). */
    public suspend fun setAttributes(attributes: Map<String, String?>): SetAttributesResult =
        requireClient().setAttributes(attributes)

    public suspend fun setEmail(email: String?): SetAttributesResult = setAttributes(mapOf("\$email" to email))

    public suspend fun setDisplayName(displayName: String?): SetAttributesResult =
        setAttributes(mapOf("\$displayName" to displayName))

    public suspend fun setPhoneNumber(phoneNumber: String?): SetAttributesResult =
        setAttributes(mapOf("\$phoneNumber" to phoneNumber))

    /** İtme jetonu: iOS'ta `$apnsTokens`, Android'de `$fcmTokens`. */
    public suspend fun setPushToken(token: String?): SetAttributesResult = requireClient().setPushToken(token)

    /** Reklam kimliği: iOS'ta `$idfa`, Android'de `$gpsAdId`. */
    public suspend fun setAdvertisingId(advertisingId: String?): SetAttributesResult =
        requireClient().setAdvertisingId(advertisingId)

    /** App Tracking Transparency izin durumu (yalnız iOS; Android'de `unsupported_platform`). */
    public suspend fun setAttConsentStatus(status: AttConsentStatus): SetAttributesResult =
        requireClient().setAttConsentStatus(status)

    /**
     * AdServices jetonunu alıp Monaryo'ya gönderir; sunucu indirmenin Apple Ads kaydını okuyup abonenin `$appleAds…`
     * özniteliklerine yazar (sözleşme 3.15). SDK bunu kendiliğinden yapmaz: gizlilik bildiriminize uygun bir anda,
     * kullanıcı başına bir kez çağırın. ATT izni gerekmez. Sonuç birkaç saniye ile 24 saat arasında oluşur ve uygulamaya
     * dönmez; sonucu bilinen kullanıcıda yeniden çağırmak zararsızdır.
     *
     * @throws MonaryoException Android'de `unsupported_platform`; jeton alınamazsa `apple_ads_unavailable` (sonra yeniden
     * deneyin).
     */
    public suspend fun collectAppleAdsAttribution(): AppleAdsAttributionStatus =
        requireClient().collectAppleAdsAttribution()

    /**
     * Konsolda kayıtlı etkin teklifleri ve geçerli abonenin uygunluğunu döndürür (`GET /sdk/v1/offers`).
     *
     * @param productId Verilirse yalnız bu ürünün teklifleri (Google'da temel plan eki olmadan).
     */
    public suspend fun getOffers(productId: String? = null): List<StoreOffer> = requireClient().getOffers(productId)

    /**
     * Teklif kodu kullanımını başlatır. iOS'ta App Store kod kullanım ekranı açılır ([offer] gerekmez); Android'de
     * teklifin `redemptionUrl` adresi açılır, bu yüzden [StoreOfferKind.OFFER_CODE] türünde bir teklif verilmelidir.
     */
    public suspend fun presentOfferCodeRedemption(offer: StoreOffer? = null) {
        requireClient().presentOfferCodeRedemption(offer)
    }

    /**
     * Teklifin konsolda tasarlanan paywall'unu tam ekran yerel modal olarak gösterir (iOS `PaywallViewController`,
     * Android `Monaryo.presentPaywall`) ve kapandığında sonucu döndürür. Gösterilemezse hata fırlatılmaz,
     * [PaywallResult.Error] döner.
     *
     * @param offeringId Gösterilecek teklif; `null` ise geçerli (current) teklif.
     */
    public suspend fun presentPaywall(offeringId: String? = null): PaywallResult =
        requireClient().presentPaywall(offeringId, null)

    /**
     * Bir yerleşime (placement) konsolda atanmış paywall'u gösterir; davranışı [presentPaywall] ile aynıdır.
     *
     * @param placement Konsoldaki yerleşim anahtarı (ör. `onboarding`).
     */
    public suspend fun presentPaywallForPlacement(placement: String): PaywallResult =
        requireClient().presentPaywall(null, placement)

    /**
     * Hazır abonelik yönetim ekranını (Customer Center) yerel modal olarak gösterir ve kapandığında sonucu döndürür;
     * gösterilemezse [CustomerCenterResult.Error] döner.
     */
    public suspend fun presentCustomerCenter(options: CustomerCenterOptions = CustomerCenterOptions()): CustomerCenterResult =
        requireClient().presentCustomerCenter(options)

    /**
     * Yayındaki karşılama akışını indirir (sözleşme 3.13.1). Önbelleğe alınmaz; akışı kendi ekranınızda çizmek ya da
     * göstermeden önce yayında olduğunu denetlemek için kullanılır. Hazır gösterim için [presentFlow] kullanın.
     *
     * @param flowId Konsoldaki akış kimliği (ör. `onboarding`).
     * @throws MonaryoException Akış yayında değilse `flow_not_found`, ağ yoksa `network_error`, kimlik geçersizse
     * `validation_failed`, SDK yapılandırılmadıysa `not_configured`.
     */
    public suspend fun getFlow(flowId: String): MonaryoFlow = requireClient().getFlow(flowId)

    /**
     * Konsolda tasarlanan karşılama akışını (onboarding flow) tam ekran yerel modal olarak gösterir (iOS ve Android'de
     * yerel SDK'nın `presentFlow` çağrısı) ve kapandığında sonucu döndürür (sözleşme 7.4). Akış indirilemez ya da
     * gösterilemezse hata fırlatılmaz, [FlowResult.Error] döner. Ekran ve yanıt olaylarını yerel SDK gönderir; öznitelik
     * anahtarı tanımlı soruların yanıtları sunucuda abone özniteliğine yazılır.
     *
     * @param flowId Konsoldaki akış kimliği (ör. `onboarding`).
     * @param options Bildirim izni geri çağrısı; bkz. [FlowOptions].
     * @throws MonaryoException [flowId] geçersizse (`validation_failed`) ya da SDK yapılandırılmadıysa.
     */
    public suspend fun presentFlow(flowId: String, options: FlowOptions = FlowOptions()): FlowResult =
        requireClient().presentFlow(flowId, options)

    private fun requireClient(): MonaryoClient = synchronized(lock) { client }
        ?: throw MonaryoException(MonaryoErrorCode.NOT_CONFIGURED, "Monaryo: önce Monaryo.configure çağrılmalıdır.")

    /** Yalnız etkin istemcinin bildirimi yayımlanır. */
    private fun publish(info: CustomerInfo) {
        customerInfoState.value = info
    }

    /** Testler için durumu sıfırlar. */
    internal fun resetForTests() {
        synchronized(lock) {
            client?.detach()
            client = null
        }
        customerInfoState.value = null
        bridgeOverride = null
        synchronized(lock) { currentLogLevel = LogLevel.WARN }
    }
}
