package com.monaryo.kmp

/**
 * Mağaza kaynaklı satın alma hatalarının platformdan bağımsız nedenleri ([MonaryoException.failureReason], sözleşme
 * 7.5). Değerler bütün Monaryo SDK'larında aynıdır; satın alma denemesi olaylarında (sözleşme 3.6.1) `errorCode` olarak
 * da kullanılır. Minor sürümlerde yeni nedenler eklenebilir.
 */
public object PurchaseFailureReason {
    /** Kullanıcı mağaza ekranını satın almadan kapattı; hata göstermeyin. */
    public const val CANCELLED: String = "cancelled"

    /** Ödeme onay bekliyor (Ask to Buy, SCA, bekleyen Play satın alması); hak sonra açılır. */
    public const val PENDING: String = "pending"

    /** Mağaza ağa ulaşamadı; bağlantıyı denetletip yeniden deneyin. */
    public const val NETWORK_ERROR: String = "network_error"

    /** Mağaza hizmeti geçici olarak yanıt vermiyor (yalnız Google Play); sonra yeniden deneyin. */
    public const val STORE_UNAVAILABLE: String = "store_unavailable"

    /** Cihazda ödeme kapalı ya da kullanılamıyor; ayarlara yönlendirin. */
    public const val BILLING_UNAVAILABLE: String = "billing_unavailable"

    /** Ödeme yöntemindeki bakiye yetersiz (yalnız Google Play); başka bir ödeme yöntemi önerin. */
    public const val INSUFFICIENT_FUNDS: String = "insufficient_funds"

    /** Mağaza uygulaması ya da işletim sistemi bu özelliği desteklemiyor; güncellenmesi gerekir. */
    public const val FEATURE_NOT_SUPPORTED: String = "feature_not_supported"

    /** Ürün mağazada ya da bölgede satın alınamıyor. */
    public const val PRODUCT_NOT_AVAILABLE: String = "product_not_available"

    /** Ürün zaten satın alınmış (yalnız Google Play); [Monaryo.restorePurchases] çağırın. */
    public const val PRODUCT_ALREADY_OWNED: String = "product_already_owned"

    /** İşlem, sahip olunmayan bir ürün üzerinde istendi (yalnız Google Play); durumu yenileyin. */
    public const val PRODUCT_NOT_OWNED: String = "product_not_owned"

    /** Abone teklife uygun değil; teklifsiz satın alma önerin. */
    public const val OFFER_NOT_ELIGIBLE: String = "offer_not_eligible"

    /** Teklif kimliği, fiyatı, imzası ya da parametreleri geçersiz (geliştirici hatası). */
    public const val OFFER_INVALID: String = "offer_invalid"

    /** Uygulamanın gereken yetkisi yok (yalnız Apple; geliştirici hatası). */
    public const val NOT_ENTITLED: String = "not_entitled"

    /** Satın alma isteği geçersiz (geliştirici hatası). */
    public const val DEVELOPER_ERROR: String = "developer_error"

    /** Mağaza beklenmeyen bir hata verdi; sonra yeniden deneyin, [MonaryoException.storeCode] destek için saklanır. */
    public const val STORE_PROBLEM: String = "store_problem"
}
