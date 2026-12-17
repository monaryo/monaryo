package com.monaryo.capacitor

import com.monaryo.StoreOffer

/**
 * JS'ten gelen teklif kimliği. Teklif bu kimlikle yerel `getOffers` listesinden yeniden bulunur; uygunluk, kod ve
 * adres bilgisi JS'ten kabul edilmez.
 */
internal data class OfferReference(
    val store: String,
    val kind: String,
    val productId: String,
    val offerIdentifier: String,
) {
    fun matches(offer: StoreOffer): Boolean =
        offer.store.value == store && offer.kind.value == kind &&
            offer.productId == productId && offer.offerIdentifier == offerIdentifier
}
