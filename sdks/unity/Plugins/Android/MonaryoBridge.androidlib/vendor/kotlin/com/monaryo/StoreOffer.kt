package com.monaryo

/**
 * Konsolda kayıtlı bir teklif ve abonenin ona uygunluğu (`GET /sdk/v1/offers`, sözleşme 3.8.1).
 *
 * Android'de kullanılabilen türler: Google [OfferKind.DEVELOPER_OFFER] ([Monaryo.purchase] ile) ve Google
 * [OfferKind.OFFER_CODE] ([Monaryo.redeemOfferCode] ile). Apple türleri ([OfferKind.PROMOTIONAL],
 * [OfferKind.WIN_BACK]) listede bilgi amaçlı döner; Android'de kullanılmaya çalışılırsa
 * [MonaryoException.OFFER_NOT_SUPPORTED] hatası alınır.
 */
public data class StoreOffer(
    /** Teklifin mağazası (`apple`, `google`). */
    val store: Store,
    val kind: OfferKind,
    /** Mağaza ürün kimliği (Google'da temel plan eki olmadan). */
    val productId: String,
    /** Mağazadaki teklif kimliği (Google'da temel plan teklifinin `offerId` değeri). */
    val offerIdentifier: String,
    val displayName: String,
    /** Abonenin teklife uygun olup olmadığı (JSON `eligible`). */
    val isEligible: Boolean,
    /** Teklif sunucu imzası gerektiriyor mu (yalnız Apple promosyon teklifleri). */
    val requiresSignature: Boolean,
    /** Teklif kodu; yalnız uygun aboneye ve [OfferKind.OFFER_CODE] türünde dolu. */
    val code: String? = null,
    /** Teklif kodunun kullanım adresi; yalnız uygun aboneye ve [OfferKind.OFFER_CODE] türünde dolu. */
    val redemptionUrl: String? = null,
)

/** Teklif türü (sözleşme 3.8). Bilinmeyen değerler [UNKNOWN] olur (ileriye uyum). */
public enum class OfferKind(public val value: String) {
    /** Apple promosyon teklifi (sunucu imzası gerekir). */
    PROMOTIONAL("promotional"),

    /** Apple StoreKit 2 win-back teklifi. */
    WIN_BACK("win_back"),

    /** Apple teklif kodu ya da Google promosyon kodu. */
    OFFER_CODE("offer_code"),

    /** Google Play temel plan teklifi (geliştirici belirlemeli uygunluk). */
    DEVELOPER_OFFER("developer_offer"),
    UNKNOWN("unknown");

    public companion object {
        public fun fromValue(value: String?): OfferKind = entries.firstOrNull { it.value == value } ?: UNKNOWN
    }
}
