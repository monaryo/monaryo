package com.monaryo.internal

import com.android.billingclient.api.ProductDetails
import com.monaryo.Package
import com.monaryo.SubscriptionReplacementMode

/** Satın alma akışında değiştirilecek abonelik; [mode] hiçbir zaman [SubscriptionReplacementMode.AUTOMATIC] değildir. */
internal data class SubscriptionReplacement(
    val oldProductId: String,
    val oldPurchaseToken: String,
    val mode: SubscriptionReplacementMode,
)

/** [SubscriptionReplacementMode.AUTOMATIC] için Play'in önerdiği modu seçer. */
internal object ReplacementModeSelector {
    private const val NON_RECURRING = 3

    /**
     * Play, sahip olunan temel planı bildirmez. Bu yüzden eski ürünün bütün temel planları yeni planla karşılaştırılır
     * ve yalnız hepsi aynı yönü gösteriyorsa yükseltme ya da düşürme sayılır.
     */
    fun select(target: Package, old: ProductDetails?): SubscriptionReplacementMode {
        if (isPrepaid(target)) return SubscriptionReplacementMode.CHARGE_FULL_PRICE
        val newPrice = monthlyPrice(target.priceMicros, target.billingPeriod)
        val phases = old?.subscriptionOfferDetails.orEmpty().filter { it.offerId == null }
            .mapNotNull { PricingPhases.of(it)?.recurring }
        val oldPrices = phases.mapNotNull { monthlyPrice(it.priceAmountMicros, it.billingPeriod) }
        val comparable = newPrice != null && phases.isNotEmpty() && oldPrices.size == phases.size &&
            phases.all { it.priceCurrencyCode == target.currencyCode }
        return when {
            !comparable -> SubscriptionReplacementMode.WITH_TIME_PRORATION
            oldPrices.all { newPrice > it } -> SubscriptionReplacementMode.CHARGE_PRORATED_PRICE
            oldPrices.all { newPrice < it } -> SubscriptionReplacementMode.DEFERRED
            else -> SubscriptionReplacementMode.WITH_TIME_PRORATION
        }
    }

    private fun isPrepaid(target: Package): Boolean =
        target.storeProductDetails?.subscriptionOfferDetails.orEmpty()
            .firstOrNull { it.offerToken == target.offerToken }
            ?.let(PricingPhases::of)?.recurring?.recurrenceMode == NON_RECURRING

    private fun monthlyPrice(micros: Long, period: String?): Double? =
        BillingPeriod.parse(period)?.months?.takeIf { it > 0 }?.let { micros / it }
}
