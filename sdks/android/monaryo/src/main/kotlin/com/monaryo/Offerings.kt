package com.monaryo

import com.android.billingclient.api.ProductDetails
import com.monaryo.amazon.AmazonProduct

/** Satış ekranında gösterilecek tekliflerin tümü. */
public class Offerings internal constructor(
    /** Sunucunun `currentOfferingId` ile işaret ettiği teklif; tanımlı değilse `null`. */
    public val current: Offering?,
    /** Teklif kimliğine göre bütün teklifler (sunucudaki sırayla). */
    public val all: Map<String, Offering>,
    /** Abone bir deneye atanmışsa deney bilgisi; aksi halde `null`. */
    public val experiment: Experiment? = null,
    /** Uygulamadan web ödemesi ayarı (sözleşme 3.11.7); sunucu göndermediyse `null` (kapalı sayılır). */
    public val webCheckoutInApp: WebCheckoutInApp? = null,
) {
    public operator fun get(identifier: String): Offering? = all[identifier]

    override fun toString(): String = "Offerings(current=${current?.identifier}, all=${all.keys})"
}

/** Tek bir teklif ve mağazada bulunan paketleri. */
public class Offering internal constructor(
    public val identifier: String,
    public val description: String?,
    public val metadata: Map<String, Any?>,
    /** Seçili mağazada (Google Play ya da Amazon Appstore) bulunan paketler; mağazada bulunamayanlar atlanır. */
    public val availablePackages: List<Package>,
    /** Konsolda bu teklife bağlı yayınlanmış paywall; yoksa `null`. */
    public val paywall: OfferingPaywall? = null,
) {
    public fun getPackage(identifier: String): Package? = availablePackages.firstOrNull { it.identifier == identifier }

    public val annual: Package? get() = byType(PackageType.ANNUAL)
    public val sixMonth: Package? get() = byType(PackageType.SIX_MONTH)
    public val threeMonth: Package? get() = byType(PackageType.THREE_MONTH)
    public val twoMonth: Package? get() = byType(PackageType.TWO_MONTH)
    public val monthly: Package? get() = byType(PackageType.MONTHLY)
    public val weekly: Package? get() = byType(PackageType.WEEKLY)
    public val lifetime: Package? get() = byType(PackageType.LIFETIME)

    /** Aynı paketlerle, verilen paywall'u taşıyan kopya. */
    internal fun withPaywall(paywall: OfferingPaywall?): Offering =
        Offering(identifier, description, metadata, availablePackages, paywall)

    private fun byType(type: PackageType): Package? = availablePackages.firstOrNull { it.packageType == type }

    override fun toString(): String =
        "Offering(identifier=$identifier, packages=${availablePackages.map { it.identifier }})"
}

/**
 * Satın alınabilir bir paket: Monaryo paket kimliği ile Play `ProductDetails` eşleşmesi.
 *
 * Abonelikte Google ürün kimliği `productId:basePlanId` biçimindedir; [productId] ve
 * [basePlanId] ayrı ayrı verilir. Satın almada seçilen teklifin jetonu ([offerToken]) kullanılır: varsayılan
 * olarak abonenin uygun olduğu en uzun ücretsiz denemeli teklif, yoksa en düşük giriş fiyatlı teklif, o da
 * yoksa temel plan (bkz. [offerId]).
 *
 * Test Store kipinde ([isTestStoreProduct]) paket mağaza ürünü taşımaz: fiyat alanları boştur
 * ([formattedPrice] boş metin, [priceMicros] `0`, [currencyCode] boş metin) ve [productDetails] yerine
 * [storeProductDetails] (`null`) okunmalıdır.
 *
 * Amazon kipinde (`configure(store = Store.AMAZON)`) mağaza ürünü [amazonProduct] alanındadır. Amazon yalnız biçimlendirilmiş
 * fiyat verir: tutar ve para birimi metinden kesin çıkarılamazsa [priceMicros] `0`, [currencyCode] boş kalır; ekranda
 * [formattedPrice] gösterin. Gözlemci kipinde Amazon sorgulanmaz ve fiyat alanlarının hepsi boştur.
 */
public class Package internal constructor(
    public val identifier: String,
    public val packageType: PackageType,
    public val offeringIdentifier: String,
    /** Play Billing'in yerel ürün nesnesi; Test Store ve Amazon ürünlerinde `null`. */
    public val storeProductDetails: ProductDetails?,
    /** Sunucudaki biçimiyle mağaza ürün kimliği (Google'da `productId` ya da `productId:basePlanId`, Amazon'da SKU). */
    public val platformProductId: String,
    public val productId: String,
    public val basePlanId: String?,
    /** Abonelikte seçilen teklifin jetonu; tek seferlik üründe ve Test Store'da `null`. */
    public val offerToken: String?,
    public val isSubscription: Boolean,
    /** Yerel para birimiyle biçimlendirilmiş yineleme fiyatı; örn. `₺599,99`. Test Store'da boş. */
    public val formattedPrice: String,
    /** Birim × 1.000.000; Test Store'da `0`. */
    public val priceMicros: Long,
    /** ISO 4217 para birimi; Test Store'da boş. */
    public val currencyCode: String,
    /** Abonelikte yineleme dönemi (ISO 8601, örn. `P1Y`); tek seferlik üründe `null`. */
    public val billingPeriod: String?,
    /**
     * Satın almada kullanılan teklifte ücretsiz deneme fazı varsa süresi (ISO 8601, örn. `P7D`); yoksa `null`.
     */
    public val freeTrialPeriod: String? = null,
    /** Seçilen temel plan teklifinin kimliği (`offerId`); temel planın kendisi seçildiyse `null`. */
    public val offerId: String? = null,
    /** Seçilen teklifte ücretli giriş (indirimli) fazı varsa bilgisi; yoksa `null`. */
    public val introductoryPrice: IntroductoryPrice? = null,
    /** Paket Test Store ürünü mü (sözleşme 3.9; `configure(useTestStore = true)`). */
    public val isTestStoreProduct: Boolean = false,
    /** Aynı paketin web ödemesi fiyatı (sözleşme 3.11.1); yoksa `null`. Yalnız bilgidir: bu SDK web ödemesi başlatmaz. */
    public val webProduct: WebProduct? = null,
    /** Amazon Appstore ürünü; yalnız `configure(store = Store.AMAZON)` ile ve gözlemci kipi dışında dolu. */
    public val amazonProduct: AmazonProduct? = null,
) {
    /**
     * Play Billing'in yerel ürün nesnesi.
     *
     * @throws IllegalStateException Test Store ve Amazon ürününde (Play ürünü yoktur); [storeProductDetails] kullanın.
     */
    public val productDetails: ProductDetails
        get() = storeProductDetails ?: throw IllegalStateException(
            "Bu pakette Play ProductDetails yoktur (Test Store ya da Amazon); storeProductDetails kullanın ($platformProductId).",
        )

    override fun toString(): String =
        "Package(identifier=$identifier, platformProductId=$platformProductId, formattedPrice=$formattedPrice)"
}

/** Paketin web ödeme sağlayıcısındaki ürünü ve fiyatı (sözleşme 3.11.1). Fiyatı sunucu sağlayıcıdan okur. */
/**
 * Uygulamadan web ödemesi ayarı (sözleşme 3.11.7). Geliştirici konsolda açar ve mağaza ülkelerini seçer; liste boşsa her
 * ülkede açıktır. Google Play kurallarına uyum kararı geliştiricinindir.
 */
public data class WebCheckoutInApp(
    val enabled: Boolean,
    /** İki harfli mağaza ülkeleri (ISO 3166-1 alfa-2). */
    val countries: List<String>,
) {
    /** Bu mağaza ülkesinde sunulur mu: liste boşsa her ülkede; değilse ülke listede olmalı. */
    public fun allows(storeCountry: String?): Boolean = enabled &&
        (countries.isEmpty() || (storeCountry != null && countries.contains(storeCountry.uppercase())))
}

public data class WebProduct(
    val productId: String,
    /** `stripe`, `paddle` ya da `iyzico`; yeni sağlayıcılar eklenebilir. */
    val provider: String,
    /** Birim × 1.000.000. */
    val priceMicros: Long,
    /** ISO 4217 para birimi. */
    val currency: String,
    /** ISO 8601 dönem (örn. `P1M`); tek seferlik üründe `null`. */
    val period: String?,
    /** ISO 8601 deneme süresi (örn. `P7D`); deneme yoksa `null`. */
    val trialPeriod: String?,
)

/** Abonelik teklifindeki ücretli giriş fazı (Play `PricingPhase`). */
public data class IntroductoryPrice(
    /** Yerel para birimiyle biçimlendirilmiş giriş fiyatı. */
    val formattedPrice: String,
    /** Birim × 1.000.000. */
    val priceMicros: Long,
    /** ISO 4217 para birimi. */
    val currencyCode: String,
    /** Her faturalama döneminin süresi (ISO 8601). */
    val billingPeriod: String,
    /** Giriş fiyatının uygulandığı dönem sayısı. */
    val billingCycleCount: Int,
)

/** Paket tipi; hazır kimliklerden türetilir, diğerleri [CUSTOM] olur. */
public enum class PackageType(public val identifier: String?) {
    ANNUAL("\$annual"),
    SIX_MONTH("\$six_month"),
    THREE_MONTH("\$three_month"),
    TWO_MONTH("\$two_month"),
    MONTHLY("\$monthly"),
    WEEKLY("\$weekly"),
    LIFETIME("\$lifetime"),
    CUSTOM(null);

    public companion object {
        public fun fromIdentifier(identifier: String): PackageType =
            entries.firstOrNull { it.identifier == identifier } ?: CUSTOM
    }
}

/** [Monaryo.purchase] sonucu. */
public class PurchaseResult internal constructor(
    /** Monaryo doğrulamasından sonraki güncel durum. */
    public val customerInfo: CustomerInfo,
    /** Play'in döndürdüğü satın alma nesnesi; Test Store ve Amazon satın almasında `null`. */
    public val storePurchase: com.android.billingclient.api.Purchase?,
    /** Mağaza işlem kimliği (Play `orderId`, Amazon `receiptId`, Test Store'da `test_…`); bilinmiyorsa `null`. */
    public val transactionId: String? = storePurchase?.orderId,
    /** Satın almanın yapıldığı mağaza. */
    public val store: Store = if (storePurchase == null) Store.TEST else Store.GOOGLE,
) {
    /**
     * Play'in döndürdüğü satın alma nesnesi.
     *
     * @throws IllegalStateException Test Store ve Amazon satın almasında; [storePurchase] kullanın.
     */
    public val purchase: com.android.billingclient.api.Purchase
        get() = storePurchase ?: throw IllegalStateException(
            "Bu satın almada Play Purchase nesnesi yoktur (Test Store ya da Amazon); storePurchase kullanın.",
        )

    /** Satın alma Test Store'da mı yapıldı. */
    public val isTestStore: Boolean get() = store == Store.TEST
}
