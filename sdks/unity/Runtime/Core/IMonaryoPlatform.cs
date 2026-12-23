using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace MonaryoSdk
{
    /// <summary>Platform katmanına iletilen, doğrulanmış yapılandırma.</summary>
    internal sealed class PlatformConfiguration
    {
        public PlatformConfiguration(
            string apiKey,
            string appUserId,
            string baseUrl,
            IList<string> consumableProductIds,
            EntitlementVerificationMode entitlementVerification = EntitlementVerificationMode.Informational,
            IList<string> signingPublicKeys = null,
            bool useTestStore = false,
            CheckoutSettings checkout = null,
            bool observerMode = false,
            AndroidStore androidStore = AndroidStore.Google,
            LogLevel logLevel = LogLevel.Warn,
            bool handlesPurchaseIntents = false,
            bool? offlinePurchaseAccess = null)
        {
            ApiKey = apiKey;
            AppUserId = appUserId;
            BaseUrl = baseUrl;
            ConsumableProductIds = consumableProductIds;
            EntitlementVerification = entitlementVerification;
            SigningPublicKeys = signingPublicKeys ?? new List<string>();
            UseTestStore = useTestStore;
            Checkout = checkout ?? new CheckoutSettings();
            ObserverMode = observerMode;
            AndroidStore = androidStore;
            LogLevel = logLevel;
            HandlesPurchaseIntents = handlesPurchaseIntents;
            OfflinePurchaseAccess = offlinePurchaseAccess;
        }

        public string ApiKey { get; }
        public string AppUserId { get; }
        public string BaseUrl { get; }
        public IList<string> ConsumableProductIds { get; }
        public EntitlementVerificationMode EntitlementVerification { get; }
        /// <summary>Doğrulanmış (32 bayt, standart base64) gömülü Ed25519 açık anahtarları.</summary>
        public IList<string> SigningPublicKeys { get; }
        /// <summary>Yerel SDK'ya iletilen Test Store kipi (yönetilen platform kendi kurucusundaki değeri kullanır).</summary>
        public bool UseTestStore { get; }
        /// <summary>Web ödemesi varsayılanları; yalnız yönetilen platform kullanır.</summary>
        public CheckoutSettings Checkout { get; }
        /// <summary>Gözlemci kipi; yalnız yerel SDK'lar kullanır.</summary>
        public bool ObserverMode { get; }
        /// <summary>Android mağazası; yalnız Android köprüsü kullanır.</summary>
        public AndroidStore AndroidStore { get; }
        /// <summary>Yapılandırma anındaki günlük düzeyi; yerel SDK'ya iletilir.</summary>
        public LogLevel LogLevel { get; }
        /// <summary>
        /// Uygulama App Store'dan başlatılan satın almaları kendisi mi karşılayacak? Yalnız iOS köprüsü kullanır: doğruysa
        /// yerel <c>purchaseIntentHandler</c> kaydedilir, değilse yerel SDK'nın varsayılanı (hemen satın alma) geçerlidir.
        /// </summary>
        public bool HandlesPurchaseIntents { get; }
        /// <summary>Geçici hak seçimi; <c>null</c> ise varsayılanı yerel SDK seçer. Yalnız yerel SDK'lar kullanır.</summary>
        public bool? OfflinePurchaseAccess { get; }
    }

    /// <summary>
    /// Bir mağaza/çalışma ortamının uygulaması: iOS (MonaryoSwift köprüsü), Android (Kotlin köprüsü) ya da
    /// yönetilen C# istemcisi (Editor / masaüstü, Test Store). Yanıtlar React Native ve Capacitor köprüleriyle
    /// aynı JSON biçimindedir ve <see cref="ModelParser"/> ile çözülür. Hatalar <see cref="MonaryoException"/> olur.
    /// </summary>
    internal interface IMonaryoPlatform
    {
        /// <summary>Hata ayıklama ve öznitelik kısayolları için platform adı: <c>ios</c>, <c>android</c> ya da <c>managed</c> (Editor, masaüstü, Test Store).</summary>
        string Name { get; }

        /// <summary>Kimlik ve öznitelik kısayollarında kullanılacak itme jetonu anahtarı (<c>$apnsTokens</c> / <c>$fcmTokens</c>); yoksa <c>null</c>.</summary>
        string PushTokenAttributeKey { get; }

        /// <summary>Reklam kimliği anahtarı (<c>$idfa</c> / <c>$gpsAdId</c>); yoksa <c>null</c>.</summary>
        string AdvertisingIdAttributeKey { get; }

        /// <summary>ATT izin durumu anlamlı mı (yalnız Apple)?</summary>
        bool SupportsAttConsent { get; }

        /// <summary><c>CustomerInfo</c> JSON'u değiştiğinde (herhangi bir iş parçacığında) çağrılır.</summary>
        event Action<string> CustomerInfoChanged;

        /// <summary>
        /// App Store'dan başlatılan satın alma geldiğinde (<c>{ productIdentifier, winBackOfferIdentifier }</c>, herhangi bir
        /// iş parçacığında) çağrılır. Yalnız iOS köprüsünde ve <see cref="PlatformConfiguration.HandlesPurchaseIntents"/>
        /// doğruyken tetiklenir.
        /// </summary>
        event Action<string> PurchaseIntentReceived;

        Task ConfigureAsync(PlatformConfiguration configuration);

        /// <summary>Günlük düzeyini yerel SDK'ya iletir; yönetilen istemci ortak <see cref="MonaryoLog"/> düzeyini kullanır.</summary>
        Task SetLogLevelAsync(LogLevel level);

        Task<string> GetAppUserIdAsync();

        Task<bool> IsAnonymousAsync();

        Task<string> GetCustomerInfoAsync(bool forceRefresh);

        /// <param name="placement">Yerleşim anahtarı; <c>null</c> ise uygulamanın geçerli teklifi.</param>
        Task<string> GetOfferingsAsync(string placement = null);

        /// <summary>Etkin aboneliği değiştirir; <paramref name="replacementMode"/> ve <paramref name="oldProductId"/> yalnız Android'de kullanılır.</summary>
        Task<string> ChangeSubscriptionAsync(string offeringIdentifier, string packageIdentifier, string replacementMode, string oldProductId);

        /// <summary>Gözlemci kipinde uygulamanın kendi satın almasını bildirir.</summary>
        Task<string> RecordPurchaseAsync(RecordPurchaseRequest request);

        /// <summary>Gözlemci kipinde uygulamanın Amazon satın almasını bildirir; yalnız Android.</summary>
        Task<string> RecordAmazonPurchaseAsync(RecordAmazonPurchaseRequest request);

        /// <summary>
        /// Paketi satın alır. <paramref name="options"/> (<c>null</c> olabilir) ve <paramref name="cancellationToken"/> yalnız web
        /// ödemesinde kullanılır; mağaza köprüleri kendi akışlarını yürütür ve web ödemesi başlatmaz.
        /// </summary>
        Task<string> PurchasePackageAsync(string offeringIdentifier, string packageIdentifier, PurchaseOptions options = null,
            CancellationToken cancellationToken = default);

        /// <summary>Süren satın almanın yerine yenisi başlatılabilir mi (yalnız aynı sekmede yönlendirilen web ödemesi)?</summary>
        bool CanReplacePurchase { get; }

        /// <summary>Web ödemesinden dönüşün sonucu (<c>{ status, checkout, purchase }</c>); oturum yoksa ya da platform web ödemesi yapmıyorsa <c>null</c>.</summary>
        Task<string> ResumeCheckoutAsync();

        /// <param name="syncWithAppStore">Yalnız iOS: önce <c>AppStore.sync()</c> çağrılır (parola sorabilir); diğer platformlar yok sayar.</param>
        Task<string> RestorePurchasesAsync(bool syncWithAppStore = false);

        Task<string> SyncPurchasesAsync();

        /// <summary>
        /// Android'de Play iletilerini, iOS'ta <see cref="DeferStoreMessagesAsync"/> ile bekletilen App Store iletilerini
        /// gösterir; diğer ortamlarda hemen biter.
        /// </summary>
        Task ShowInAppMessagesAsync();

        /// <summary>iOS'ta App Store iletilerini <see cref="ShowInAppMessagesAsync"/> çağrılana kadar bekletir; diğerlerinde hemen biter.</summary>
        Task DeferStoreMessagesAsync();

        /// <summary>
        /// Ertelenen App Store satın almasını tamamlar; yalnız iOS köprüsü. Saklı niyet yoksa <c>product_not_available</c>,
        /// diğer platformlarda <c>unsupported_platform</c>.
        /// </summary>
        Task<string> PurchaseIntentAsync(string productIdentifier);

        Task<string> LogInAsync(string appUserId);

        Task<string> LogOutAsync();

        /// <summary>Web satın almasını geçerli kullanıcıya bağlar (sözleşme 3.16); yanıt <c>CustomerInfo</c> JSON'udur.</summary>
        Task<string> RedeemWebPurchaseAsync(string code);

        /// <summary>
        /// Paketi uygulamadan web ödemesiyle satar (sözleşme 3.11.7); yanıt <c>CustomerInfo</c> JSON'udur.
        /// <paramref name="couponCode"/> isteğe bağlı kupon kodudur (1.5.0); <c>null</c> ise gönderilmez.
        /// </summary>
        Task<string> PurchasePackageOnWebAsync(string offeringIdentifier, string packageIdentifier, string couponCode);

        /// <summary>Paket bu cihazda web ödemesiyle satılabilir mi (sözleşme 3.11.7).</summary>
        Task<bool> IsWebPurchaseAvailableAsync(string offeringIdentifier, string packageIdentifier);

        Task<string> SetAttributesAsync(string attributesJson);

        /// <summary>AdServices jetonunu Monaryo'ya gönderir (yalnız iOS); yanıt durum metnidir.</summary>
        Task<string> CollectAppleAdsAttributionAsync();

        /// <summary>Paywall metinlerindeki <c>{{custom.ad}}</c> değerleri (<c>{ "ad": "metin" }</c>).</summary>
        Task SetPaywallVariablesAsync(string variablesJson);

        /// <summary>Cüzdan (sözleşme 3.10.1 biçimi ve <c>verification</c>).</summary>
        Task<string> GetWalletAsync();

        /// <summary>Cüzdan hareketleri (sözleşme 3.10.3 biçimi ve <c>verification</c>); verilmeyen süzgeçler <c>null</c>.</summary>
        Task<string> GetWalletTransactionsAsync(string currency, int? limit, string cursor);

        /// <summary>Harcama (sözleşme 3.10.2 biçimi ve <c>verification</c>). Bütün denemelerde <paramref name="idempotencyKey"/> gönderilir.</summary>
        Task<string> SpendCurrencyAsync(string currency, long amount, string reference, string idempotencyKey);

        /// <summary>Teklifler (<c>{ "offers": [...] }</c>, sözleşme 3.8.1). <paramref name="productId"/> <c>null</c> ise hepsi.</summary>
        Task<string> GetOffersAsync(string productId);

        /// <summary>Paketi teklifle satın alır; <paramref name="offerJson"/> sözleşme biçimindeki teklif nesnesidir.</summary>
        Task<string> PurchasePackageWithOfferAsync(string offeringIdentifier, string packageIdentifier, string offerJson);

        /// <summary>Teklif kodu kullanım ekranını/adresini açar. <paramref name="offerJson"/> iOS'ta <c>null</c> olabilir.</summary>
        Task PresentOfferCodeRedemptionAsync(string offerJson);

        /// <summary>Yerel paywall'u modal gösterir ve kapandığında sonucu (<c>{ type, customerInfo?, error? }</c>) döndürür.</summary>
        Task<string> PresentPaywallAsync(string offeringIdentifier, string placement = null);

        /// <summary>Customer Center'ı modal gösterir ve kapandığında sonucu döndürür.</summary>
        Task<string> PresentCustomerCenterAsync(string optionsJson);

        /// <summary>
        /// Karşılama akışını modal gösterir ve kapandığında sonucu (<c>{ type, answers, lastScreenId?, error? }</c>) döndürür.
        /// Akış bildirim izni istediğinde <paramref name="onRequestNotifications"/> çağrılır; <c>null</c> ise akış izni
        /// beklemeden sürer.
        /// </summary>
        Task<string> PresentFlowAsync(string flowId, Func<Task<bool>> onRequestNotifications);

        /// <summary>Yayındaki akışı indirir; <c>{ id, version, document }</c> JSON metni döndürür (sözleşme 3.13.1).</summary>
        Task<string> GetFlowAsync(string flowId);
    }
}
