package com.monaryo.internal

import com.android.billingclient.api.ProductDetails
import com.monaryo.IntroductoryPrice
import com.monaryo.Offering
import com.monaryo.Offerings
import com.monaryo.Package
import com.monaryo.PackageType

/** Google ürün kimliğinin çözümlenmiş hali: `productId[:basePlanId]`. */
internal data class GoogleProductId(val productId: String, val basePlanId: String?) {
    val isSubscription: Boolean get() = basePlanId != null

    companion object {
        fun parse(raw: String): GoogleProductId? {
            val trimmed = raw.trim()
            if (trimmed.isEmpty()) return null
            val idx = trimmed.indexOf(':')
            if (idx < 0) return GoogleProductId(trimmed, null)
            val productId = trimmed.substring(0, idx)
            val basePlanId = trimmed.substring(idx + 1)
            if (productId.isEmpty() || basePlanId.isEmpty()) return null
            return GoogleProductId(productId, basePlanId)
        }
    }
}

/** Sunucu tekliflerini Play `ProductDetails` ile eşleştirir; mağazada bulunamayan paketleri atlar. */
internal object ProductMatcher {

    private const val INFINITE_RECURRING = 1

    /**
     * Play Console'da bu etiketi taşıyan temel plan teklifleri varsayılan teklif olarak seçilmez (örn. yalnız
     * [com.monaryo.Monaryo.purchase] ile açıkça kullanılacak geliştirici teklifleri).
     */
    const val IGNORE_OFFER_TAG: String = "monaryo-ignore-offer"

    fun subscriptionIds(raw: RawOfferings): List<String> =
        googleIds(raw).filter { it.isSubscription }.map { it.productId }.distinct()

    fun inAppIds(raw: RawOfferings): List<String> =
        googleIds(raw).filter { !it.isSubscription }.map { it.productId }.distinct()

    private fun googleIds(raw: RawOfferings): List<GoogleProductId> =
        raw.offerings.flatMap { o -> o.packages.mapNotNull { p -> p.googleProductId?.let(GoogleProductId::parse) } }

    fun build(
        raw: RawOfferings,
        subscriptions: List<ProductDetails>,
        inApps: List<ProductDetails>,
        logger: Logger,
    ): Offerings {
        val subsById = subscriptions.associateBy { it.productId }
        val inAppById = inApps.associateBy { it.productId }
        val all = LinkedHashMap<String, Offering>()
        for (offering in raw.offerings) {
            val packages = offering.packages.mapNotNull { rawPackage ->
                val id = rawPackage.googleProductId?.let(GoogleProductId::parse) ?: return@mapNotNull null
                val pkg = if (id.isSubscription) {
                    subsById[id.productId]?.let { matchSubscription(offering.identifier, rawPackage, id, it) }
                } else {
                    inAppById[id.productId]?.let { matchInApp(offering.identifier, rawPackage, id, it) }
                }
                if (pkg == null) {
                    logger.debug("Paket atlandı: ${offering.identifier}/${rawPackage.identifier} (${rawPackage.googleProductId}) Play'de bulunamadı.")
                }
                pkg
            }
            all[offering.identifier] = Offering(
                identifier = offering.identifier,
                description = offering.description,
                metadata = offering.metadata,
                availablePackages = packages,
                paywall = offering.paywall,
            )
        }
        return PaywallOfferingLinker.offerings(raw, all)
    }

    /**
     * Teklif listesinde olmayan bir aboneliğin paketi (müşteri merkezi teklifi, sözleşme 3.14). [productId] temel plan eki
     * taşımıyorsa plan, teklifin ait olduğu ya da ürünün tek planıdır; belirsizse `null`.
     */
    fun subscriptionPackage(productId: String, offerIdentifier: String?, details: ProductDetails): Package? {
        val offers = details.subscriptionOfferDetails.orEmpty()
            .filter { offerIdentifier == null || it.offerId == offerIdentifier }
        val basePlanId = GoogleProductId.parse(productId)?.basePlanId
            ?: offers.map { it.basePlanId }.distinct().singleOrNull()
            ?: return null
        val id = GoogleProductId(details.productId, basePlanId)
        val raw = RawPackage(identifier = "", googleProductId = "${id.productId}:$basePlanId")
        return matchSubscription("", raw, id, details, offerIdentifier)
    }

    private fun matchSubscription(
        offeringId: String,
        raw: RawPackage,
        id: GoogleProductId,
        details: ProductDetails,
        offerIdentifier: String? = null,
    ): Package? {
        val offers = details.subscriptionOfferDetails.orEmpty().filter { it.basePlanId == id.basePlanId }
        val offer = (if (offerIdentifier == null) selectDefaultOffer(offers) else offers.firstOrNull { it.offerId == offerIdentifier })
            ?: return null
        val phases = PricingPhases.of(offer) ?: return null
        val recurring = phases.recurring
        return Package(
            identifier = raw.identifier,
            packageType = PackageType.fromIdentifier(raw.identifier),
            offeringIdentifier = offeringId,
            storeProductDetails = details,
            platformProductId = raw.googleProductId.orEmpty(),
            productId = id.productId,
            basePlanId = id.basePlanId,
            offerToken = offer.offerToken,
            isSubscription = true,
            formattedPrice = recurring.formattedPrice,
            priceMicros = recurring.priceAmountMicros,
            currencyCode = recurring.priceCurrencyCode,
            billingPeriod = recurring.billingPeriod,
            freeTrialPeriod = phases.freeTrial?.billingPeriod,
            offerId = offer.offerId,
            introductoryPrice = phases.introductory?.let {
                IntroductoryPrice(
                    formattedPrice = it.formattedPrice,
                    priceMicros = it.priceAmountMicros,
                    currencyCode = it.priceCurrencyCode,
                    billingPeriod = it.billingPeriod,
                    billingCycleCount = it.billingCycleCount,
                )
            },
            webProduct = raw.webProduct,
        )
    }

    /**
     * Temel planın varsayılan teklifini seçer. Play yalnız abonenin uygun olduğu teklifleri döndürür; bunlar
     * arasından (yok sayma etiketi taşımayanlar) önce en uzun ücretsiz denemeli teklif, yoksa ilk fazı en ucuz
     * giriş fiyatlı teklif, o da yoksa temel planın kendisi (`offerId == null`) seçilir.
     */
    fun selectDefaultOffer(offers: List<ProductDetails.SubscriptionOfferDetails>): ProductDetails.SubscriptionOfferDetails? {
        val basePlan = offers.firstOrNull { it.offerId == null }
        val candidates = offers
            .filter { it.offerId != null && IGNORE_OFFER_TAG !in it.offerTags }
            .mapNotNull { offer -> PricingPhases.of(offer)?.let { offer to it } }
        val trial = candidates
            .filter { (_, phases) -> phases.freeTrial != null }
            .maxByOrNull { (_, phases) -> BillingPeriod.parse(phases.freeTrial?.billingPeriod)?.days ?: 0 }
        val intro = candidates
            .filter { (_, phases) -> phases.introductory != null }
            .minByOrNull { (_, phases) -> phases.introductory?.priceAmountMicros ?: Long.MAX_VALUE }
        return trial?.first ?: intro?.first ?: basePlan ?: offers.firstOrNull()
    }

    /**
     * Paketin temel planına ait, `offerId` değeri [offerIdentifier] olan teklifin jetonu (Google
     * `developer_offer`, sözleşme 3.8). Play teklifi döndürmediyse (abone uygun değil) `null`.
     */
    fun developerOfferToken(pkg: Package, offerIdentifier: String): String? =
        pkg.storeProductDetails?.subscriptionOfferDetails.orEmpty()
            .firstOrNull { it.offerId == offerIdentifier && it.basePlanId == pkg.basePlanId }
            ?.offerToken

    /**
     * Test Store paketleri (sözleşme 3.9): mağaza sorgulanmaz, paketler fiyatsız döner. Ürün kimliği Google
     * kimliğinin `:` öncesi, yoksa Apple kimliğidir.
     */
    fun buildTestStore(raw: RawOfferings): Offerings {
        val all = LinkedHashMap<String, Offering>()
        for (offering in raw.offerings) {
            val packages = offering.packages.mapNotNull { rawPackage ->
                val google = rawPackage.googleProductId?.let(GoogleProductId::parse)
                val productId = google?.productId ?: rawPackage.appleProductId?.trim()?.takeIf { it.isNotEmpty() }
                    ?: return@mapNotNull null
                val period = TestStore.periodFor(rawPackage.identifier)
                val isSubscription = google?.isSubscription ?: (period != null)
                Package(
                    identifier = rawPackage.identifier,
                    packageType = PackageType.fromIdentifier(rawPackage.identifier),
                    offeringIdentifier = offering.identifier,
                    storeProductDetails = null,
                    platformProductId = rawPackage.googleProductId ?: productId,
                    productId = productId,
                    basePlanId = google?.basePlanId,
                    offerToken = null,
                    isSubscription = isSubscription,
                    formattedPrice = "",
                    priceMicros = 0L,
                    currencyCode = "",
                    billingPeriod = if (isSubscription) period else null,
                    isTestStoreProduct = true,
                    webProduct = rawPackage.webProduct,
                )
            }
            all[offering.identifier] = Offering(
                identifier = offering.identifier,
                description = offering.description,
                metadata = offering.metadata,
                availablePackages = packages,
                paywall = offering.paywall,
            )
        }
        return PaywallOfferingLinker.offerings(raw, all)
    }

    private fun matchInApp(
        offeringId: String,
        raw: RawPackage,
        id: GoogleProductId,
        details: ProductDetails,
    ): Package? {
        val offer = details.oneTimePurchaseOfferDetails ?: return null
        return Package(
            identifier = raw.identifier,
            packageType = PackageType.fromIdentifier(raw.identifier),
            offeringIdentifier = offeringId,
            storeProductDetails = details,
            platformProductId = raw.googleProductId.orEmpty(),
            productId = id.productId,
            basePlanId = null,
            offerToken = null,
            isSubscription = false,
            formattedPrice = offer.formattedPrice,
            priceMicros = offer.priceAmountMicros,
            currencyCode = offer.priceCurrencyCode,
            billingPeriod = null,
            webProduct = raw.webProduct,
        )
    }
}

/** Teklifin fiyat fazlarının çözümü: yineleme fazı, ücretsiz deneme ve ücretli giriş fazı. */
internal class PricingPhases private constructor(
    val recurring: ProductDetails.PricingPhase,
    /** Fiyatı sıfır olan ilk faz (yineleme fazı hariç). */
    val freeTrial: ProductDetails.PricingPhase?,
    /** Fiyatı sıfırdan büyük ilk sınırlı faz (yineleme fazı hariç). */
    val introductory: ProductDetails.PricingPhase?,
) {
    companion object {
        private const val INFINITE_RECURRING = 1

        fun of(offer: ProductDetails.SubscriptionOfferDetails): PricingPhases? {
            val phases = offer.pricingPhases.pricingPhaseList
            val recurring = phases.lastOrNull { it.recurrenceMode == INFINITE_RECURRING } ?: phases.lastOrNull()
                ?: return null
            val others = phases.filter { it !== recurring }
            return PricingPhases(
                recurring = recurring,
                freeTrial = others.firstOrNull { it.priceAmountMicros == 0L },
                introductory = others.firstOrNull { it.priceAmountMicros > 0L },
            )
        }
    }
}

/** Test Store yardımcıları (sözleşme 3.9). */
internal object TestStore {
    /** Hazır paket kimliğinden abonelik dönemi; ömür boyu ve özel paketlerde `null` (sunucu varsayılanı `P1M`). */
    fun periodFor(packageIdentifier: String): String? = when (packageIdentifier) {
        "\$annual" -> "P1Y"
        "\$six_month" -> "P6M"
        "\$three_month" -> "P3M"
        "\$two_month" -> "P2M"
        "\$monthly" -> "P1M"
        "\$weekly" -> "P1W"
        else -> null
    }
}
