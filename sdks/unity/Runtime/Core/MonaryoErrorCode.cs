using System.Collections.Generic;

namespace MonaryoSdk
{
    /// <summary>
    /// Monaryo hata kodları. Sunucu kodları sözleşme (contracts/sdk-v1.md, bölüm 1) tablosuyla birebir aynıdır;
    /// istemci kodları Swift (MonaryoSwift), Kotlin (com.monaryo), React Native ve Capacitor SDK'larıyla ortaktır.
    /// </summary>
    public static class MonaryoErrorCode
    {
        // Sunucu kodları (sözleşme bölüm 1).
        public const string InvalidApiKey = "invalid_api_key";
        public const string SecretKeyRequired = "secret_key_required";
        public const string PublicKeyNotAllowed = "public_key_not_allowed";
        public const string ValidationFailed = "validation_failed";
        public const string SubscriberNotFound = "subscriber_not_found";
        public const string StoreVerificationFailed = "store_verification_failed";
        public const string StoreNotConfigured = "store_not_configured";
        public const string StoreUnavailable = "store_unavailable";
        public const string ProductNotConfigured = "product_not_configured";
        public const string EnvironmentMismatch = "environment_mismatch";
        public const string RateLimited = "rate_limited";
        public const string TransactionNotFound = "transaction_not_found";
        public const string EntitlementNotFound = "entitlement_not_found";
        public const string StoreActionUnsupported = "store_action_unsupported";
        public const string SubscriptionNotActive = "subscription_not_active";
        public const string ApprovalRequired = "approval_required";
        /// <summary>Test Store bu uygulamada kapalı (409); konsoldan açılır.</summary>
        public const string TestStoreDisabled = "test_store_disabled";
        /// <summary><c>X-Monaryo-Nonce</c> biçimi geçersiz (400, sözleşme 3.7).</summary>
        public const string InvalidNonce = "invalid_nonce";
        /// <summary>Teklif uygulamada kayıtlı değil (404, sözleşme 3.8).</summary>
        public const string OfferNotFound = "offer_not_found";
        /// <summary>Abone teklif için uygun değil ya da teklif pasif/süresi dışında (403; yerel SDK'larda da kullanılır).</summary>
        public const string OfferNotEligible = "offer_not_eligible";

        /// <summary>Cüzdan bakiyesi yetersiz (409, sözleşme 3.10).</summary>
        public const string InsufficientBalance = "insufficient_balance";
        /// <summary>Aynı <c>Idempotency-Key</c> farklı bir gövdeyle kullanıldı (409).</summary>
        public const string IdempotencyKeyReused = "idempotency_key_reused";
        /// <summary>Uygulamada istemciden harcama kapalı (403).</summary>
        public const string ClientSpendDisabled = "client_spend_disabled";
        /// <summary>Sanal para birimi tanımlı değil ya da arşivlenmiş (404).</summary>
        public const string CurrencyNotFound = "currency_not_found";
        /// <summary>İşlem bakiyeyi izin verilen üst sınırın üzerine çıkarırdı (409).</summary>
        public const string BalanceLimitExceeded = "balance_limit_exceeded";

        /// <summary>Dönüş adresinin kökeni konsoldaki izinli listede değil (422, sözleşme 3.11).</summary>
        public const string ReturnUrlNotAllowed = "return_url_not_allowed";
        /// <summary>Ödeme sağlayıcısı alıcı bilgisi istiyor; eksikler <see cref="MonaryoException.Fields"/> içinde (422, iyzico).</summary>
        public const string BuyerRequired = "buyer_required";
        /// <summary>Aynı abonelik ürünü zaten etkin (409).</summary>
        public const string AlreadySubscribed = "already_subscribed";
        /// <summary>Uygulamaya ödeme sağlayıcısı bağlanmamış (409).</summary>
        public const string WebPaymentsNotConfigured = "web_payments_not_configured";
        /// <summary>Ödeme oturumu yok ya da başka bir aboneye ait (404).</summary>
        public const string CheckoutNotFound = "checkout_not_found";
        /// <summary>Aynı ödeme isteği sunucuda sürüyor; birkaç saniye sonra yeniden deneyin (409).</summary>
        public const string CheckoutInProgress = "checkout_in_progress";
        /// <summary>Ödeme sağlayıcısı oturumu açmayı reddetti (422).</summary>
        public const string CheckoutRejected = "checkout_rejected";
        /// <summary>Uç yalnız sunucudaki gizli anahtarla çalışır (403, sözleşme 3.11.4).</summary>
        public const string SecretKeyOnly = "secret_key_only";
        /// <summary>Abonenin web aboneliği yok (404, sözleşme 3.11.4).</summary>
        public const string NoWebSubscription = "no_web_subscription";

        // İstemci kodları.
        public const string ConfigurationError = "configuration_error";
        public const string SecretKeyNotAllowed = "secret_key_not_allowed";
        public const string InvalidAppUserId = "invalid_app_user_id";
        public const string NotConfigured = "not_configured";
        public const string NativeModuleUnavailable = "native_module_unavailable";
        public const string NetworkError = "network_error";
        public const string UnexpectedResponse = "unexpected_response";
        public const string PurchaseCancelled = "purchase_cancelled";
        public const string PaymentPending = "payment_pending";
        public const string PurchaseInProgress = "purchase_in_progress";
        public const string ProductNotAvailable = "product_not_available";
        public const string ProductAlreadyOwned = "product_already_owned";
        public const string StoreError = "store_error";
        public const string StoreNotAvailable = "store_not_available";
        public const string UnsupportedPlatform = "unsupported_platform";
        /// <summary>SDK gözlemci kipinde; satın alma uygulamanın kendi koduyla yapılıp <c>RecordPurchaseAsync</c> ile bildirilir.</summary>
        public const string ObserverModeEnabled = "observer_mode_enabled";
        /// <summary><c>RecordPurchaseAsync</c> yalnız <c>ObserverMode = true</c> ile kullanılabilir.</summary>
        public const string ObserverModeRequired = "observer_mode_required";
        /// <summary>Değiştirilecek etkin Play aboneliği yok; <c>PurchasePackageAsync</c> kullanın.</summary>
        public const string NoActiveSubscription = "no_active_subscription";
        public const string UnknownError = "unknown_error";
        /// <summary>AdServices ilişkilendirme jetonu bu cihazda ya da şu anda alınamadı (<c>CollectAppleAdsAttributionAsync</c>).</summary>
        public const string AppleAdsUnavailable = "apple_ads_unavailable";
        /// <summary>Yanıt imzası doğrulanamadı (<c>EntitlementVerification = Enforced</c>, sözleşme 3.7.3).</summary>
        public const string SignatureVerificationFailed = "signature_verification_failed";
        /// <summary>Teklif bu platformda ya da bu yolla kullanılamıyor (ör. Android'de Apple teklifi, Test Store'da teklif).</summary>
        public const string OfferNotSupported = "offer_not_supported";
        /// <summary>Yerel ekran gösterilemedi (etkin pencere/Activity yok ya da ortamda yerel arayüz yok: Editor, masaüstü, WebGL).</summary>
        public const string PresentationUnavailable = "presentation_unavailable";
        /// <summary>Teklifte yayınlanmış paywall yok ya da geçerli (current) teklif tanımlı değil.</summary>
        public const string PaywallNotAvailable = "paywall_not_available";
        /// <summary>Paywall'un mağazada bulunan hiç paketi yok.</summary>
        public const string PaywallNoPackages = "paywall_no_packages";
        /// <summary>Paywall şema sürümü bu SDK sürümünde desteklenmiyor.</summary>
        public const string UnsupportedPaywallSchema = "unsupported_paywall_schema";
        /// <summary>Paywall belgesi bozuk.</summary>
        public const string InvalidPaywall = "invalid_paywall";
        /// <summary>Akış bulunamadı ya da yayında değil (404, sözleşme 3.13).</summary>
        public const string FlowNotFound = "flow_not_found";
        /// <summary>Kullanma kodu yanlış ya da bilinmiyor (404, sözleşme 3.16).</summary>
        public const string RedemptionCodeInvalid = "redemption_code_invalid";
        /// <summary>Kullanma kodunun süresi doldu; alıcı ödeme sonuç sayfasını yenileyince yeni kod alır (409).</summary>
        public const string RedemptionCodeExpired = "redemption_code_expired";
        /// <summary>Web satın alması başka bir kullanıcıya bağlanmış (409).</summary>
        public const string RedemptionCodeUsed = "redemption_code_used";
        /// <summary>Uygulamadan web ödemesi bu uygulamada kapalı (403, sözleşme 3.11.7).</summary>
        public const string WebCheckoutNotAllowed = "web_checkout_not_allowed";
        /// <summary>Uygulamadan web ödemesi bu mağaza ülkesinde kapalı (403, sözleşme 3.11.7).</summary>
        public const string WebCheckoutCountryNotAllowed = "web_checkout_country_not_allowed";
        /// <summary>Web ödemesi sağlayıcıda tamamlanmadı (sözleşme 3.11.5).</summary>
        public const string CheckoutFailed = "checkout_failed";
        /// <summary>Kupon yok ya da kapalı (422, sözleşme 3.11.2, 1.5.0).</summary>
        public const string CouponInvalid = "coupon_invalid";
        /// <summary>Kupon geçerlilik aralığı dışında (422).</summary>
        public const string CouponExpired = "coupon_expired";
        /// <summary>Kuponun toplam kullanım sınırı doldu (422).</summary>
        public const string CouponLimitReached = "coupon_limit_reached";
        /// <summary>Kuponun kişi başı kullanım sınırı doldu (422).</summary>
        public const string CouponCustomerLimit = "coupon_customer_limit";
        /// <summary>Kupon bu ürüne uygulanamaz (422).</summary>
        public const string CouponNotApplicable = "coupon_not_applicable";
        /// <summary>Kuponun para birimi ürünün fiyatıyla eşleşmiyor (422).</summary>
        public const string CouponCurrencyMismatch = "coupon_currency_mismatch";
        /// <summary>Kupon indirimi fiyattan büyük (422).</summary>
        public const string CouponAmountTooHigh = "coupon_amount_too_high";
        /// <summary>Ödeme sağlayıcısı bu kuponu desteklemiyor (422; ör. iyzico aboneliği).</summary>
        public const string CouponProviderUnsupported = "coupon_provider_unsupported";
        /// <summary>Çok dönemli indirim bu planda uygulanamaz (422).</summary>
        public const string CouponDurationUnsupported = "coupon_duration_unsupported";
        /// <summary>Denemeli planda yalnız sürekli indirim uygulanır (422).</summary>
        public const string CouponTrialUnsupported = "coupon_trial_unsupported";
        /// <summary>Sağlayıcı anahtarının kupon yazma izni yok (409).</summary>
        public const string CouponProviderPermission = "coupon_provider_permission";

        private static readonly HashSet<string> Known = new HashSet<string>
        {
            InvalidApiKey, SecretKeyRequired, PublicKeyNotAllowed, ValidationFailed, SubscriberNotFound,
            StoreVerificationFailed, StoreNotConfigured, StoreUnavailable, ProductNotConfigured, EnvironmentMismatch,
            RateLimited, TransactionNotFound, EntitlementNotFound, StoreActionUnsupported, SubscriptionNotActive,
            ReturnUrlNotAllowed, BuyerRequired, AlreadySubscribed, WebPaymentsNotConfigured, CheckoutNotFound,
            CheckoutInProgress, CheckoutRejected, SecretKeyOnly, NoWebSubscription,
            InsufficientBalance, IdempotencyKeyReused, ClientSpendDisabled, CurrencyNotFound, BalanceLimitExceeded,
            ApprovalRequired, TestStoreDisabled, InvalidNonce, OfferNotFound, OfferNotEligible, ConfigurationError, SecretKeyNotAllowed, InvalidAppUserId, NotConfigured,
            NativeModuleUnavailable, NetworkError, UnexpectedResponse, PurchaseCancelled, PaymentPending,
            PurchaseInProgress, ProductNotAvailable, ProductAlreadyOwned, StoreError, StoreNotAvailable,
            UnsupportedPlatform, ObserverModeEnabled, ObserverModeRequired, NoActiveSubscription, UnknownError, SignatureVerificationFailed, OfferNotSupported, PresentationUnavailable,
            PaywallNotAvailable, PaywallNoPackages, UnsupportedPaywallSchema, InvalidPaywall, FlowNotFound, AppleAdsUnavailable,
            RedemptionCodeInvalid, RedemptionCodeExpired, RedemptionCodeUsed,
            WebCheckoutNotAllowed, WebCheckoutCountryNotAllowed, CheckoutFailed,
            CouponInvalid, CouponExpired, CouponLimitReached, CouponCustomerLimit, CouponNotApplicable, CouponCurrencyMismatch,
            CouponAmountTooHigh, CouponProviderUnsupported, CouponDurationUnsupported, CouponTrialUnsupported, CouponProviderPermission,
        };

        /// <summary>Yerel SDK'ların farklı adlandırdığı kodların tek tip karşılıkları (solda yerel kod).</summary>
        public static readonly IReadOnlyDictionary<string, string> NativeAliases = new Dictionary<string, string>
        {
            // Swift (MonaryoSwift)
            { "invalid_configuration", ConfigurationError },
            { "decoding_failed", UnexpectedResponse },
            { "paywall_unavailable", PaywallNotAvailable },
            // Kotlin (com.monaryo)
            { "purchase_pending", PaymentPending },
            { "invalid_response", UnexpectedResponse },
            { "store_problem", StoreError },
            { "billing_unavailable", StoreNotAvailable },
            // Genel
            { "timeout", NetworkError },
            { "http_error", UnexpectedResponse },
        };

        /// <summary>Ham kodu (sunucu, yerel ya da köprü) bu paketin koduna çevirir.</summary>
        public static string Normalize(string rawCode, int? status = null)
        {
            if (!string.IsNullOrEmpty(rawCode))
            {
                if (Known.Contains(rawCode)) return rawCode;
                if (NativeAliases.TryGetValue(rawCode, out var alias)) return alias;
            }
            if (status.HasValue && status.Value > 0)
            {
                // Sözleşmede olmayan yeni bir sunucu kodu: tip güvenliği için genelleştirilir, ham kod saklanır.
                return status.Value == 429 ? RateLimited : UnexpectedResponse;
            }
            return UnknownError;
        }
    }
}
