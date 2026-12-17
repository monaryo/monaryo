package com.monaryo

/**
 * Mağaza kaynaklı satın alma hatalarının platformdan bağımsız nedenleri (sözleşme 7.5); [MonaryoException.failureReason].
 *
 * Değerler bütün Monaryo SDK'larında aynıdır. Google Play ve Amazon Appstore yalnız uyanları üretir.
 */
public object PurchaseFailureReason {
    /** Kullanıcı mağaza ekranını kapattı; hata göstermeyin. */
    public const val CANCELLED: String = "cancelled"

    /** Ödeme onay bekliyor; hak sonra açılır. */
    public const val PENDING: String = "pending"

    /** Mağaza ağa ulaşamadı; bağlantıyı denetletip yeniden deneyin. */
    public const val NETWORK_ERROR: String = "network_error"

    /** Mağaza hizmeti geçici olarak yanıt vermiyor; sonra yeniden deneyin. */
    public const val STORE_UNAVAILABLE: String = "store_unavailable"

    /** Cihazda ödeme kapalı ya da kullanılamıyor. */
    public const val BILLING_UNAVAILABLE: String = "billing_unavailable"

    /** Ödeme yöntemindeki bakiye yetersiz (yalnız Google Play); başka bir ödeme yöntemi önerin. */
    public const val INSUFFICIENT_FUNDS: String = "insufficient_funds"

    /** Mağaza uygulaması bu özelliği desteklemiyor; güncellenmesi gerekir. */
    public const val FEATURE_NOT_SUPPORTED: String = "feature_not_supported"

    /** Ürün mağazada satın alınamıyor. */
    public const val PRODUCT_NOT_AVAILABLE: String = "product_not_available"

    /** Ürün zaten satın alınmış; [Monaryo.restorePurchases] çağırın. */
    public const val PRODUCT_ALREADY_OWNED: String = "product_already_owned"

    /** İşlem, sahip olunmayan bir ürün üzerinde istendi; durumu yenileyin. */
    public const val PRODUCT_NOT_OWNED: String = "product_not_owned"

    /** Abone teklife uygun değil; teklifsiz satın alma önerin. */
    public const val OFFER_NOT_ELIGIBLE: String = "offer_not_eligible"

    /** Teklif tanımı geçersiz (yalnız Apple). */
    public const val OFFER_INVALID: String = "offer_invalid"

    /** Uygulama satın alma yetkisi taşımıyor (yalnız Apple). */
    public const val NOT_ENTITLED: String = "not_entitled"

    /** Mağaza isteği geçersiz buldu; entegrasyonu denetleyin. */
    public const val DEVELOPER_ERROR: String = "developer_error"

    /** Mağazanın bildirdiği diğer hatalar; [MonaryoException.storeCode] destek için saklanır. */
    public const val STORE_PROBLEM: String = "store_problem"
}
