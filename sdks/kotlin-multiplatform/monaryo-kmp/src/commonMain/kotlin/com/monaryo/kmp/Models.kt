package com.monaryo.kmp

/** Satın almanın yapıldığı mağaza. Tanınmayan değerler [UNKNOWN] olur. */
public enum class Store(public val value: String) {
    UNKNOWN("unknown"),
    APPLE("apple"),
    GOOGLE("google"),

    /** Amazon Appstore (sözleşme 3.12); yalnız Android uygulamalarında satın alınır. */
    AMAZON("amazon"),

    /** Web ödemesi: Stripe (sözleşme 3.11). */
    STRIPE("stripe"),

    /** Web ödemesi: Paddle (sözleşme 3.11). */
    PADDLE("paddle"),

    /** Web ödemesi: iyzico (sözleşme 3.11). */
    IYZICO("iyzico"),
    PROMOTIONAL("promotional"),

    /** Monaryo Test Store (gerçek mağaza olmadan sandbox satın alması). */
    TEST("test"),
    ;

    /** Satın alma web ödeme sağlayıcısında mı yapıldı (sözleşme 3.11)? */
    public val isWeb: Boolean get() = this == STRIPE || this == PADDLE || this == IYZICO

    public companion object {
        public fun fromValue(value: String?): Store = entries.firstOrNull { it != UNKNOWN && it.value == value } ?: UNKNOWN
    }
}

/** Android yapısının satın alma mağazası ([Monaryo.configure] `androidStore`). iOS'ta yok sayılır. */
public enum class AndroidStore(public val value: String) {
    GOOGLE("google"),

    /** Amazon Appstore; uygulamaya `com.monaryo:monaryo-android-amazon` bağımlılığı eklenmelidir. */
    AMAZON("amazon"),
}

/** Dönem tipi. */
public enum class PeriodType(public val value: String) {
    UNKNOWN("unknown"),
    NORMAL("normal"),
    TRIAL("trial"),
    INTRO("intro"),
    ;

    public companion object {
        /** Alan yoksa [NORMAL], tanınmayan değerde [UNKNOWN]. */
        public fun fromValue(value: String?): PeriodType =
            if (value == null) NORMAL else entries.firstOrNull { it != UNKNOWN && it.value == value } ?: UNKNOWN
    }
}

/** Aboneliğin sunucudaki durumu. */
public enum class SubscriptionStatus(public val value: String) {
    UNKNOWN("unknown"),
    ACTIVE("active"),
    IN_GRACE_PERIOD("in_grace_period"),
    IN_BILLING_RETRY("in_billing_retry"),
    PAUSED("paused"),
    EXPIRED("expired"),
    REVOKED("revoked"),
    ;

    public companion object {
        public fun fromValue(value: String?): SubscriptionStatus =
            entries.firstOrNull { it != UNKNOWN && it.value == value } ?: UNKNOWN
    }
}

/** Hazır paket tipleri; diğer kimlikler [CUSTOM] olur. */
public enum class PackageType(public val identifier: String?) {
    CUSTOM(null),
    ANNUAL("\$annual"),
    SIX_MONTH("\$six_month"),
    THREE_MONTH("\$three_month"),
    TWO_MONTH("\$two_month"),
    MONTHLY("\$monthly"),
    WEEKLY("\$weekly"),
    LIFETIME("\$lifetime"),
    ;

    public companion object {
        public fun fromIdentifier(identifier: String): PackageType =
            entries.firstOrNull { it.identifier == identifier } ?: CUSTOM
    }
}

/** App Tracking Transparency izin durumu (`$attConsentStatus`). */
public enum class AttConsentStatus(public val value: String) {
    NOT_DETERMINED("notDetermined"),
    RESTRICTED("restricted"),
    DENIED("denied"),
    AUTHORIZED("authorized"),
}

/** Apple Ads ilişkilendirme isteğinin durumu (sözleşme 3.15). */
public enum class AppleAdsAttributionStatus(public val value: String) {
    /** Sunucu kaydı Apple'dan okuyacak; sonuç abonenin `$appleAds…` özniteliklerine yazılır. */
    PENDING("pending"),

    /** İndirme bir Apple Ads reklamından geldi. */
    ATTRIBUTED("attributed"),

    /** İndirme bir Apple Ads reklamına bağlanmadı. */
    NOT_ATTRIBUTED("not_attributed"),

    /** Bu SDK sürümünün tanımadığı bir değer. */
    UNKNOWN("unknown"),
    ;

    public companion object {
        public fun fromValue(value: String?): AppleAdsAttributionStatus =
            entries.firstOrNull { it.value == value } ?: UNKNOWN
    }
}

/** İmzalı yanıt doğrulama kipi (sözleşme 3.7.3). */
public enum class EntitlementVerificationMode(public val value: String) {
    /** İmza istenmez ve doğrulanmaz; sonuç her zaman [VerificationResult.NOT_REQUESTED]. */
    DISABLED("disabled"),

    /** İmza doğrulanır, sonuç [CustomerInfo.verification] alanına yazılır; haklar yine döner. Varsayılan. */
    INFORMATIONAL("informational"),

    /** Güvenilmez yanıtta `signature_verification_failed` hatası fırlatılır ve önbellek güncellenmez. */
    ENFORCED("enforced"),
}

/** SDK günlük düzeyi ([Monaryo.logLevel]). Her düzey kendinden önemli olanları da yazar. */
public enum class LogLevel(public val value: String) {
    /** Hiçbir şey yazılmaz. */
    NONE("none"),

    /** Yalnız başarısız işlemler. */
    ERROR("error"),

    /** Hatalar ve dikkat gerektiren durumlar. Varsayılan. */
    WARN("warn"),

    /** Ek olarak olağan akıştaki önemli adımlar (yapılandırma, arka plan eşitlemesi). */
    INFO("info"),

    /** Ek olarak geliştirme sırasında işe yarayan ayrıntılar (yeniden denemeler, satın alma adımları). */
    DEBUG("debug");

    public companion object {
        /** [value] değerinden düzeyi bulur (büyük/küçük harf ayrımı yapmaz); tanınmıyorsa `null`. */
        public fun fromValue(value: String?): LogLevel? {
            val key = value?.trim() ?: return null
            return entries.firstOrNull { it.value.equals(key, ignoreCase = true) }
        }
    }
}

/** Yanıt imzasının doğrulama sonucu (sözleşme 3.7). */
public enum class VerificationResult(public val value: String) {
    /** Doğrulama yapılmadı (kip `DISABLED`, eski önbellek kaydı ya da imzasız kaynak). */
    NOT_REQUESTED("notRequested"),

    /** İmza geçerli; yanıt Monaryo'dan değiştirilmeden geldi. */
    VERIFIED("verified"),

    /** İmza yok, geçersiz, süresi geçmiş ya da anahtar bulunamadı. */
    FAILED("failed"),
    ;

    public companion object {
        public fun fromValue(value: String?): VerificationResult = entries.firstOrNull { it.value == value } ?: NOT_REQUESTED
    }
}

/** Teklif türü (sözleşme 3.8). Bu sürümün tanımadığı türler [UNKNOWN] olur; ham değer [StoreOffer.rawKind]'dadır. */
public enum class StoreOfferKind(public val value: String) {
    UNKNOWN("unknown"),

    /** Apple promosyon teklifi (sunucu imzası gerekir). */
    PROMOTIONAL("promotional"),

    /** Apple StoreKit 2 win-back teklifi (iOS 18+). */
    WIN_BACK("win_back"),

    /** Apple teklif kodu ya da Google promosyon kodu; satın alma değil, kod kullanımıdır. */
    OFFER_CODE("offer_code"),

    /** Google Play temel plan teklifi. */
    DEVELOPER_OFFER("developer_offer"),
    ;

    public companion object {
        public fun fromValue(value: String?): StoreOfferKind =
            entries.firstOrNull { it != UNKNOWN && it.value == value } ?: UNKNOWN
    }
}

/**
 * Bir hakkın (entitlement) durumu. Zaman alanları Unix epoch milisaniyesidir (UTC); ortak kodda ek bir tarih
 * kütüphanesi dayatmamak için `Long` olarak verilir.
 */
public data class EntitlementInfo(
    val identifier: String,
    /** Sunucunun `requestedAt` anındaki hesaplaması. */
    val isActive: Boolean,
    val productId: String,
    val store: Store,
    val periodType: PeriodType,
    val purchasedAtMillis: Long?,
    /** Tek seferlik / ömür boyu haklarda `null`. */
    val expiresAtMillis: Long?,
    val willRenew: Boolean,
    val isSandbox: Boolean,
    val billingIssueDetectedAtMillis: Long?,
    val unsubscribeDetectedAtMillis: Long?,
    /**
     * Hak mağazanın cihazda doğruladığı satın almaya dayanıyor, sunucu henüz onaylamadı (sözleşme 7.7). En geç
     * [expiresAtMillis] anında biter; sunucuya ulaşılınca yerini sunucunun yanıtı alır.
     */
    val isProvisional: Boolean = false,
)

/** Abonelik kaydı. */
public data class SubscriptionInfo(
    val productId: String,
    val store: Store,
    val status: SubscriptionStatus,
    val periodType: PeriodType,
    val purchasedAtMillis: Long?,
    val originalPurchasedAtMillis: Long?,
    val expiresAtMillis: Long?,
    val willRenew: Boolean,
    val isSandbox: Boolean,
    /** Birim fiyat × 1.000.000; bilinmiyorsa `null`. */
    val priceMicros: Long?,
    /** ISO 4217 para birimi; bilinmiyorsa `null`. */
    val currency: String?,
)

/** Abonelik dışı (tek seferlik) satın alma. */
public data class NonSubscriptionTransaction(
    val productId: String,
    val store: Store,
    val purchasedAtMillis: Long?,
    val transactionId: String?,
    val isSandbox: Boolean,
)

/** Abonenin hakları ve satın almaları. */
public data class CustomerInfo(
    val appUserId: String,
    val originalAppUserId: String,
    val firstSeenAtMillis: Long?,
    /** Sunucunun bu bilgiyi hesapladığı an. */
    val requestedAtMillis: Long?,
    /** Kullanıcının aboneliklerini yönetebileceği adres. */
    val managementUrl: String?,
    /** Uygulamada tanımlı ve en az bir kez satın alınmış bütün haklar (etkin ya da değil). */
    val entitlements: Map<String, EntitlementInfo>,
    val subscriptions: List<SubscriptionInfo>,
    val nonSubscriptions: List<NonSubscriptionTransaction>,
    /**
     * Yanıt imzasının doğrulama sonucu (sözleşme 3.7). Önbellekten dönen değer kaydedildiği andaki sonucu taşır;
     * `DISABLED` kipinde [VerificationResult.NOT_REQUESTED].
     */
    val verification: VerificationResult = VerificationResult.NOT_REQUESTED,
) {
    /** Yalnız etkin haklar. */
    public val activeEntitlements: Map<String, EntitlementInfo> get() = entitlements.filterValues { it.isActive }

    /** Etkin haklardan en az biri geçici mi ([EntitlementInfo.isProvisional])? */
    public val hasProvisionalEntitlements: Boolean get() = entitlements.values.any { it.isActive && it.isProvisional }

    /** Verilen hak etkin mi? */
    public fun isEntitlementActive(identifier: String): Boolean = entitlements[identifier]?.isActive == true

    /** `requestedAt` dışındaki içerik aynı mı? Gereksiz Flow bildirimlerini önler. */
    internal fun hasSameContent(other: CustomerInfo): Boolean =
        copy(requestedAtMillis = null) == other.copy(requestedAtMillis = null)
}

/** Mağaza ürününün yerel fiyat bilgisi (StoreKit `Product` / Play `ProductDetails`). */
public data class StoreProduct(
    /** Mağaza ürün kimliği (Google'da `productId`; temel plan ayrı verilir). */
    val identifier: String,
    val title: String,
    val description: String,
    /** Yerel para biriminde fiyat. */
    val price: Double,
    /** Kullanıcıya gösterilecek biçimlendirilmiş fiyat (ör. "₺599,99"). */
    val priceString: String,
    /** Fiyat × 1.000.000 (sözleşmedeki `priceMicros`). */
    val priceMicros: Long,
    /** ISO 4217 para birimi. */
    val currencyCode: String?,
    /** Abonelikte yineleme dönemi (ISO 8601, ör. `P1Y`); tek seferlik üründe `null`. */
    val subscriptionPeriod: String?,
    /** Google temel plan kimliği; iOS'ta ve tek seferlik üründe `null`. */
    val basePlanId: String?,
    /** `true` ise ürün Test Store'dan gelir: mağaza fiyatı yoktur, satın alma Monaryo sandbox'ına yazılır. */
    val isTestStoreProduct: Boolean = false,
) {
    /** Gösterilecek bir mağaza fiyatı var mı? Test Store ürününde `false`. */
    public val hasPrice: Boolean get() = !isTestStoreProduct
}

/** Satın alınabilir paket. */
public data class Package(
    /** Paket kimliği (ör. `$annual`). */
    val identifier: String,
    /** Paketin ait olduğu teklif. Satın almada paket bu kimlikle yerel tarafta yeniden bulunur. */
    val offeringIdentifier: String,
    val product: StoreProduct,
) {
    public val packageType: PackageType get() = PackageType.fromIdentifier(identifier)
}

/** Bir teklif ve mağazada bulunan paketleri. */
public data class Offering(
    val identifier: String,
    val description: String?,
    /**
     * Konsolda tanımlanan serbest JSON metadata. Değerler düz Kotlin türleridir: `String`, `Boolean`, `Long`,
     * `Double`, `List<Any?>`, `Map<String, Any?>` ya da `null`.
     */
    val metadata: Map<String, Any?>,
    /** Mağazada bulunan paketler (sunucudaki sırayla); bulunamayanlar atlanır. */
    val availablePackages: List<Package>,
) {
    public val annual: Package? get() = byType(PackageType.ANNUAL)
    public val sixMonth: Package? get() = byType(PackageType.SIX_MONTH)
    public val threeMonth: Package? get() = byType(PackageType.THREE_MONTH)
    public val twoMonth: Package? get() = byType(PackageType.TWO_MONTH)
    public val monthly: Package? get() = byType(PackageType.MONTHLY)
    public val weekly: Package? get() = byType(PackageType.WEEKLY)
    public val lifetime: Package? get() = byType(PackageType.LIFETIME)

    /** Kimliğe göre paket; yoksa `null`. */
    public fun getPackage(identifier: String): Package? = availablePackages.firstOrNull { it.identifier == identifier }

    private fun byType(type: PackageType): Package? = availablePackages.firstOrNull { it.packageType == type }
}

/** Uygulamanın bütün teklifleri. */
public data class Offerings(
    /** Paneldeki geçerli teklif; yoksa `null`. */
    val current: Offering?,
    /** Kimliğe göre bütün teklifler. */
    val all: Map<String, Offering>,
) {
    /** Kimliğe göre teklif; yoksa `null`. */
    public operator fun get(identifier: String): Offering? = all[identifier]
}

/** [Monaryo.purchase] sonucu. */
public data class PurchaseResult(
    /** Monaryo doğrulamasından sonraki güncel durum. */
    val customerInfo: CustomerInfo,
    val productIdentifier: String,
    /** Mağaza işlem kimliği (Apple `transactionID`, Google `orderId` ya da satın alma jetonu); bilinmiyorsa boş. */
    val transactionIdentifier: String,
)

/**
 * App Store'dan başlatılan satın alma (StoreKit `PurchaseIntent`; iOS 16.4+). Kullanıcı App Store ürün sayfasındaki
 * tanıtılan bir uygulama içi ürüne ya da win-back teklifine dokunduğunda oluşur ve `configure` çağrısına verilen
 * `purchaseIntentListener` ile bildirilir; satın alma [Monaryo.purchase] ile başlatılır. Yalnız iOS'ta üretilir.
 */
public data class StorePurchaseIntent(
    /** Satın alınmak istenen mağaza ürününün kimliği. */
    val productIdentifier: String,
    /** App Store'un seçtirdiği win-back teklifinin kimliği (iOS 18+); yoksa `null`. Satın almada uygulanır. */
    val winBackOfferIdentifier: String? = null,
)

/** Konsolda kayıtlı bir mağaza teklifi ve abonenin ona uygunluğu (`GET /sdk/v1/offers`, sözleşme 3.8.1). */
public data class StoreOffer(
    /** Teklifin mağazası ([Store.APPLE] ya da [Store.GOOGLE]). */
    val store: Store,
    /** Sunucunun gönderdiği ham mağaza değeri (ör. `apple`). */
    val rawStore: String,
    val kind: StoreOfferKind,
    /** Sunucunun gönderdiği ham tür değeri (ör. `win_back`); bilinmeyen türlerde de korunur. */
    val rawKind: String,
    /** Mağaza ürün kimliği (Google'da temel plan eki olmadan). */
    val productId: String,
    /** Mağazadaki teklif kimliği (Google'da temel plan teklifinin `offerId` değeri). */
    val offerIdentifier: String,
    /** Konsolda girilen görünen ad. */
    val displayName: String,
    /** Abone sunucu kurallarına göre uygun mu (JSON `eligible`)? Win-back için nihai kararı StoreKit verir. */
    val isEligible: Boolean,
    /** Satın almadan önce sunucu imzası gerekir mi (Apple promosyon teklifi)? */
    val requiresSignature: Boolean,
    /** Teklif kodu; yalnız uygun aboneye ve yalnız [StoreOfferKind.OFFER_CODE] türünde dolu. */
    val code: String?,
    /** Kod kullanım adresi; yalnız uygun aboneye ve yalnız [StoreOfferKind.OFFER_CODE] türünde dolu. */
    val redemptionUrl: String?,
)

/**
 * Google Play plan değişiminin nasıl ücretlendirileceği ([Monaryo.changeSubscription]). iOS'ta değişimi App Store'daki
 * abonelik grubu yönetir; değer yok sayılır.
 *
 * @property value Köprüdeki metin karşılığı.
 */
public enum class SubscriptionReplacementMode(public val value: String) {
    /** Play'in önerisi: daha pahalı plana geçişte oransal ücret, daha ucuza geçişte dönem sonu, aynı fiyatta süre aktarımı. */
    AUTOMATIC("automatic"),

    /** Yeni plan hemen başlar; kalan süre fiyat oranında yeni plana aktarılır. */
    WITH_TIME_PRORATION("with_time_proration"),

    /** Yeni plan hemen başlar, yenileme tarihi değişmez; kalan sürenin fiyat farkı alınır (yalnız yükseltme). */
    CHARGE_PRORATED_PRICE("charge_prorated_price"),

    /** Yeni plan hemen başlar; yeni fiyat bir sonraki yenilemede alınır. */
    WITHOUT_PRORATION("without_proration"),

    /** Yeni plan hemen başlar ve tam fiyatı hemen alınır; kalan değer süre olarak aktarılır. */
    CHARGE_FULL_PRICE("charge_full_price"),

    /** Yeni plan mevcut dönemin sonunda başlar. */
    DEFERRED("deferred"),
}

/** [Monaryo.presentPaywall] sonucu; ekran kapandığında bir kez döner (sözleşme 7.2). */
public sealed interface PaywallResult {
    /** Satın alma Monaryo'da doğrulandı; [customerInfo] güncel durumdur. */
    public data class Purchased(val customerInfo: CustomerInfo) : PaywallResult

    /** Satın alımlar geri yüklendi; hakların durumu [customerInfo] ile denetlenmelidir. */
    public data class Restored(val customerInfo: CustomerInfo) : PaywallResult

    /** Kullanıcı paywall'u satın almadan kapattı. */
    public data object Cancelled : PaywallResult

    /** Paywall gösterilemedi; gösterim hatası istisna olarak fırlatılmaz, bu sonuçla döner. */
    public data class Error(val error: MonaryoException) : PaywallResult
}

/** [Monaryo.presentFlow] sonucu; akış kapandığında bir kez döner (sözleşme 7.4). */
public sealed interface FlowResult {
    /**
     * Kullanıcı akışı tamamladı. [answers] soru kimliğinden seçilen seçenek kimliklerine eşlemedir; [lastScreenId]
     * kapanırken görünen ekrandır.
     */
    public data class Completed(val answers: Map<String, List<String>>, val lastScreenId: String?) : FlowResult

    /** Kullanıcı akışı bitirmeden kapattı; [answers] o ana kadar verilen yanıtlardır. */
    public data class Dismissed(val answers: Map<String, List<String>>, val lastScreenId: String?) : FlowResult

    /** Akış indirilemedi ya da gösterilemedi; hata istisna olarak fırlatılmaz, bu sonuçla döner. */
    public data class Error(val error: MonaryoException) : FlowResult
}

/**
 * [Monaryo.getFlow] sonucu: yayındaki karşılama akışı (sözleşme 3.13.1). Akışı kendi ekranınızda çizmek ya da
 * yalnız yayında olup olmadığını denetlemek içindir; hazır tam ekran gösterim için [Monaryo.presentFlow] kullanılır.
 */
public data class MonaryoFlow(
    /** Konsoldaki kalıcı kimlik. */
    val id: String,
    /** Yayınlanmış sürüm numarası. */
    val version: Int,
    /** Akış belgesi (`contracts/flow-v1.json`), sunucunun gönderdiği haliyle JSON metni. */
    val documentJson: String,
)

/** [Monaryo.presentFlow] seçenekleri. */
public class FlowOptions(
    /**
     * Akıştaki "bildirim izni iste" eylemi için çağrılır; uygulama sistem iznini kendi sorar ve izin verildiyse `true`
     * döndürür. SDK izni kendisi istemez. Verilmezse ya da hata fırlatırsa akış izin verilmemiş sayarak sürer.
     */
    public val onRequestNotifications: (suspend () -> Boolean)? = null,
)

/** [Monaryo.presentCustomerCenter] sonucu; ekran kapandığında bir kez döner (sözleşme 7.2). */
public sealed interface CustomerCenterResult {
    /** Kullanıcı ekranı kapattı; ekran açıkken geri yükleme yapılmadı. */
    public data object Dismissed : CustomerCenterResult

    /** Ekran açıkken satın alımlar geri yüklendi; [customerInfo] son durumdur. */
    public data class Restored(val customerInfo: CustomerInfo) : CustomerCenterResult

    /** Ekran gösterilemedi. */
    public data class Error(val error: MonaryoException) : CustomerCenterResult
}

/** Hazır abonelik yönetim ekranının (Customer Center) seçenekleri. */
public data class CustomerCenterOptions(
    /** Destek e-postası; verilirse "Destekle iletişime geç" konu satırında `appUserId` bulunan `mailto:` açar. */
    val supportEmail: String? = null,
    /** Destek adresi (https); e-posta verilmediyse kullanılır. İkisi de yoksa destek satırı gizlenir. */
    val supportUrl: String? = null,
    /** Metin dili (ör. `de` ya da `pt-BR`); verilmezse cihaz dili. SDK'da metni olmayan dil İngilizceye düşer. */
    val locale: String? = null,
    /** Anahtar bazında metin geçersiz kılmaları (anahtarlar yerel SDK'larla aynıdır). */
    val strings: Map<String, String> = emptyMap(),
)

/** [Monaryo.logIn] sonucu. */
public data class LogInResult(
    val customerInfo: CustomerInfo,
    /** `true` ise bu kimlikle yeni bir abone oluşturuldu. */
    val created: Boolean,
)

/** [Monaryo.setAttributes] sonucu (sözleşme 3.5). */
public data class SetAttributesResult(
    val updated: Int,
    val deleted: Int,
    /** Sunucunun saklamadığı anahtarlar (ör. `$ip`). */
    val ignored: List<String>,
)

/** Abonenin cüzdanı (sözleşme 3.10.1). */
public data class Wallet(
    val appUserId: String,
    val balances: List<WalletBalance>,
    /** Yanıt imzası doğrulamasının sonucu (sözleşme 3.7). */
    val verification: VerificationResult = VerificationResult.NOT_REQUESTED,
)

/** Bir sanal para birimindeki bakiye. Tutarlar tamsayıdır ve gerçek para değildir. */
public data class WalletBalance(
    /** Para biriminin konsoldaki anahtarı (ör. `gems`). */
    val currency: String,
    val name: String,
    val balance: Long,
    /** Son hareketin zamanı (Unix epoch milisaniye); bu birimde henüz hareket yoksa `null`. */
    val updatedAtMillis: Long?,
)

/** Bilinen hareket nedenleri. Sunucu yeni nedenler ekleyebilir; [WalletTransaction.reason] ham değeri taşır. */
public object WalletTransactionReasons {
    public const val PURCHASE: String = "purchase"
    public const val GRANT: String = "grant"
    public const val SPEND: String = "spend"
    public const val REFUND: String = "refund"
    public const val ADJUSTMENT: String = "adjustment"
    public const val EXPIRE: String = "expire"
}

/** Cüzdan defterindeki tek hareket. */
public data class WalletTransaction(
    val id: String,
    val currency: String,
    /** İşaretli tutar; harcamada eksi. */
    val amount: Long,
    /** Sunucunun gönderdiği ham neden; bilinen değerler [WalletTransactionReasons] içindedir. */
    val reason: String,
    /** Bu hareketten sonraki bakiye. */
    val balanceAfter: Long,
    /** Geliştiricinin verdiği referans; yoksa `null`. */
    val reference: String?,
    /** Mağaza satın almasından doğan harekette mağaza; diğerlerinde `null`. */
    val store: Store?,
    val storeTransactionId: String?,
    /** Hareketin zamanı (Unix epoch milisaniye). */
    val createdAtMillis: Long,
)

/** Defterin yeniden eskiye sıralı bir sayfası. */
public data class WalletTransactionPage(
    val transactions: List<WalletTransaction>,
    /** Sonraki sayfanın imleci; son sayfada `null`. */
    val nextCursor: String?,
    val verification: VerificationResult = VerificationResult.NOT_REQUESTED,
)

/** Bakiyeyi değiştiren bir işlemin sonucu. */
public data class WalletOperation(
    val appUserId: String,
    val transaction: WalletTransaction,
    /**
     * İşlemden hemen sonraki bakiye (`transaction.currency` biriminde). Aynı `idempotencyKey` ile yinelenen istekte ilk
     * işlemin bakiyesidir; güncel değer için [Monaryo.getWallet] kullanılır.
     */
    val balance: Long,
    val verification: VerificationResult = VerificationResult.NOT_REQUESTED,
)
