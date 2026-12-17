namespace MonaryoSdk
{
    /// <summary>
    /// Mağaza kaynaklı satın alma hatasının tek tip nedeni (<see cref="MonaryoException.FailureReason"/>, sözleşme 7.5).
    /// Değerler bütün platformlarda aynıdır; <see cref="MonaryoException.Code"/> değerini değiştirmez.
    /// </summary>
    public static class PurchaseFailureReason
    {
        /// <summary>Kullanıcı mağaza ekranını satın almadan kapattı; hata gösterilmez.</summary>
        public const string Cancelled = "cancelled";
        /// <summary>Ödeme onay bekliyor (Ask to Buy, SCA, bekleyen satın alma); hak sonra açılır.</summary>
        public const string Pending = "pending";
        /// <summary>Mağazaya ulaşılamadı; bağlantı denetlenip yeniden denenir.</summary>
        public const string NetworkError = "network_error";
        /// <summary>Mağaza servisi geçici olarak kullanılamıyor; sonra yeniden denenir.</summary>
        public const string StoreUnavailable = "store_unavailable";
        /// <summary>Cihazda ödeme kapalı ya da kullanılamıyor.</summary>
        public const string BillingUnavailable = "billing_unavailable";
        /// <summary>Ödeme yöntemindeki bakiye yetersiz (yalnız Google Play); başka bir ödeme yöntemi önerilir.</summary>
        public const string InsufficientFunds = "insufficient_funds";
        /// <summary>Mağaza uygulaması bu özelliği desteklemiyor; güncelleme gerekir.</summary>
        public const string FeatureNotSupported = "feature_not_supported";
        /// <summary>Ürün mağazada satışta değil.</summary>
        public const string ProductNotAvailable = "product_not_available";
        /// <summary>Ürün zaten satın alınmış; geri yükleme çağrılır.</summary>
        public const string ProductAlreadyOwned = "product_already_owned";
        /// <summary>Ürün kullanıcıda yok; durum yenilenir.</summary>
        public const string ProductNotOwned = "product_not_owned";
        /// <summary>Abone teklife uygun değil; teklifsiz satın alma önerilir.</summary>
        public const string OfferNotEligible = "offer_not_eligible";
        /// <summary>Teklif tanımı ya da imzası geçersiz (geliştirici hatası).</summary>
        public const string OfferInvalid = "offer_invalid";
        /// <summary>Uygulama yetkisi eksik (geliştirici hatası).</summary>
        public const string NotEntitled = "not_entitled";
        /// <summary>Mağazaya geçersiz istek gönderildi (geliştirici hatası).</summary>
        public const string DeveloperError = "developer_error";
        /// <summary>Mağazanın bilinmeyen ya da iç hatası; <see cref="MonaryoException.StoreCode"/> destek için saklanır.</summary>
        public const string StoreProblem = "store_problem";
    }
}
