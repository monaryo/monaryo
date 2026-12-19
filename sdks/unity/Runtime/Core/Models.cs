using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;

namespace MonaryoSdk
{
    /// <summary>Satın almanın yapıldığı mağaza. Promosyonel haklarda <see cref="Promotional"/>; tanınmayan değerlerde <see cref="Unknown"/>.</summary>
    public enum Store
    {
        Unknown,
        Apple,
        Google,
        /// <summary>Stripe ile web ödemesi (sözleşme 3.11).</summary>
        Stripe,
        Promotional,
        /// <summary>Monaryo Test Store (gerçek mağaza olmadan sandbox satın alması).</summary>
        Test,
        /// <summary>Paddle ile web ödemesi (sözleşme 3.11).</summary>
        Paddle,
        /// <summary>iyzico ile web ödemesi (sözleşme 3.11).</summary>
        Iyzico,
        /// <summary>Amazon Appstore (sözleşme 3.12); yalnız Android uygulamalarında satın alınır.</summary>
        Amazon,
    }

    /// <summary>Android oyuncusunun satın alma mağazası (<see cref="MonaryoConfiguration.AndroidStore"/>).</summary>
    public enum AndroidStore
    {
        /// <summary>Google Play (varsayılan).</summary>
        Google,
        /// <summary>Amazon Appstore; Gradle'da <c>monaryoAmazon=true</c> ister (README "Amazon Appstore").</summary>
        Amazon,
    }

    /// <summary>Dönem tipi.</summary>
    public enum PeriodType
    {
        Unknown,
        Normal,
        Trial,
        Intro,
    }

    /// <summary>Aboneliğin sunucudaki durumu.</summary>
    public enum SubscriptionStatus
    {
        Unknown,
        Active,
        InGracePeriod,
        InBillingRetry,
        Paused,
        Expired,
        Revoked,
    }

    /// <summary>Hazır paket tipleri; diğer kimlikler <see cref="Custom"/> olur.</summary>
    public enum PackageType
    {
        Custom,
        Annual,
        SixMonth,
        ThreeMonth,
        TwoMonth,
        Monthly,
        Weekly,
        Lifetime,
    }

    /// <summary>App Tracking Transparency izin durumu (<c>$attConsentStatus</c>).</summary>
    public enum AttConsentStatus
    {
        NotDetermined,
        Restricted,
        Denied,
        Authorized,
    }

    /// <summary>Apple Ads ilişkilendirme isteğinin durumu (sözleşme 3.15).</summary>
    public enum AppleAdsAttributionStatus
    {
        /// <summary>Bu SDK sürümünün tanımadığı bir değer.</summary>
        Unknown,
        /// <summary>Sunucu kaydı Apple'dan okuyacak; sonuç abonenin <c>$appleAds…</c> özniteliklerine yazılır.</summary>
        Pending,
        /// <summary>İndirme bir Apple Ads reklamından geldi.</summary>
        Attributed,
        /// <summary>İndirme bir Apple Ads reklamına bağlanmadı.</summary>
        NotAttributed,
    }

    /// <summary>İmzalı yanıt doğrulama kipi (sözleşme 3.7.3).</summary>
    public enum EntitlementVerificationMode
    {
        /// <summary>İmza istenmez ve doğrulanmaz; sonuç her zaman <see cref="VerificationResult.NotRequested"/>.</summary>
        Disabled,
        /// <summary>İmza doğrulanır, sonuç <see cref="CustomerInfo.Verification"/> alanına yazılır; haklar yine döner. Varsayılan.</summary>
        Informational,
        /// <summary>Güvenilmez yanıtta <c>signature_verification_failed</c> hatası fırlatılır ve önbellek güncellenmez.</summary>
        Enforced,
    }

    /// <summary>Yanıt imzasının doğrulama sonucu (sözleşme 3.7).</summary>
    public enum VerificationResult
    {
        /// <summary>Doğrulama yapılmadı (kip <c>Disabled</c>, eski önbellek kaydı ya da imzasız kaynak).</summary>
        NotRequested,
        /// <summary>İmza geçerli; yanıt Monaryo'dan değiştirilmeden geldi.</summary>
        Verified,
        /// <summary>İmza yok, geçersiz, süresi geçmiş ya da anahtar bulunamadı.</summary>
        Failed,
    }

    /// <summary>Teklif türü (sözleşme 3.8). Bu sürümün tanımadığı türler <see cref="Unknown"/> olur; ham değer <see cref="StoreOffer.RawKind"/>'dadır.</summary>
    public enum StoreOfferKind
    {
        Unknown,
        /// <summary>Apple promosyon teklifi (sunucu imzası gerekir).</summary>
        Promotional,
        /// <summary>Apple StoreKit 2 win-back teklifi (iOS 18+).</summary>
        WinBack,
        /// <summary>Apple teklif kodu ya da Google promosyon kodu; satın alma değil, kod kullanımıdır.</summary>
        OfferCode,
        /// <summary>Google Play temel plan teklifi.</summary>
        DeveloperOffer,
    }

    /// <summary>Bir hakkın (entitlement) durumu. Zamanlar UTC'dir.</summary>
    public sealed class EntitlementInfo
    {
        internal EntitlementInfo(
            string identifier, bool isActive, string productId, Store store, PeriodType periodType,
            DateTime? purchasedAt, DateTime? expiresAt, bool willRenew, bool isSandbox,
            DateTime? billingIssueDetectedAt, DateTime? unsubscribeDetectedAt, bool isProvisional = false)
        {
            Identifier = identifier;
            IsActive = isActive;
            ProductId = productId;
            Store = store;
            PeriodType = periodType;
            PurchasedAt = purchasedAt;
            ExpiresAt = expiresAt;
            WillRenew = willRenew;
            IsSandbox = isSandbox;
            BillingIssueDetectedAt = billingIssueDetectedAt;
            UnsubscribeDetectedAt = unsubscribeDetectedAt;
            IsProvisional = isProvisional;
        }

        public string Identifier { get; }
        /// <summary>Sunucunun <c>requestedAt</c> anındaki hesaplaması.</summary>
        public bool IsActive { get; }
        public string ProductId { get; }
        public Store Store { get; }
        public PeriodType PeriodType { get; }
        public DateTime? PurchasedAt { get; }
        /// <summary>Tek seferlik / ömür boyu haklarda <c>null</c>.</summary>
        public DateTime? ExpiresAt { get; }
        public bool WillRenew { get; }
        public bool IsSandbox { get; }
        public DateTime? BillingIssueDetectedAt { get; }
        public DateTime? UnsubscribeDetectedAt { get; }
        /// <summary>
        /// Hak mağazanın cihazda doğruladığı satın almaya dayanıyor, sunucu henüz onaylamadı (sözleşme 7.7). En geç
        /// <see cref="ExpiresAt"/> anında biter; sunucuya ulaşılınca yerini sunucunun yanıtı alır.
        /// </summary>
        public bool IsProvisional { get; }
    }

    /// <summary>Abonelik kaydı.</summary>
    public sealed class SubscriptionInfo
    {
        internal SubscriptionInfo(
            string productId, Store store, SubscriptionStatus status, PeriodType periodType, DateTime? purchasedAt,
            DateTime? originalPurchasedAt, DateTime? expiresAt, bool willRenew, bool isSandbox, long? priceMicros, string currency)
        {
            ProductId = productId;
            Store = store;
            Status = status;
            PeriodType = periodType;
            PurchasedAt = purchasedAt;
            OriginalPurchasedAt = originalPurchasedAt;
            ExpiresAt = expiresAt;
            WillRenew = willRenew;
            IsSandbox = isSandbox;
            PriceMicros = priceMicros;
            Currency = currency;
        }

        public string ProductId { get; }
        public Store Store { get; }
        public SubscriptionStatus Status { get; }
        public PeriodType PeriodType { get; }
        public DateTime? PurchasedAt { get; }
        public DateTime? OriginalPurchasedAt { get; }
        public DateTime? ExpiresAt { get; }
        public bool WillRenew { get; }
        public bool IsSandbox { get; }
        /// <summary>Birim fiyat × 1.000.000; bilinmiyorsa <c>null</c>.</summary>
        public long? PriceMicros { get; }
        /// <summary>ISO 4217 para birimi; bilinmiyorsa <c>null</c>.</summary>
        public string Currency { get; }
    }

    /// <summary>Abonelik dışı (tek seferlik) satın alma.</summary>
    public sealed class NonSubscriptionTransaction
    {
        internal NonSubscriptionTransaction(string productId, Store store, DateTime? purchasedAt, string transactionId, bool isSandbox)
        {
            ProductId = productId;
            Store = store;
            PurchasedAt = purchasedAt;
            TransactionId = transactionId;
            IsSandbox = isSandbox;
        }

        public string ProductId { get; }
        public Store Store { get; }
        public DateTime? PurchasedAt { get; }
        public string TransactionId { get; }
        public bool IsSandbox { get; }
    }

    /// <summary>Abonenin hakları ve satın almaları.</summary>
    public sealed class CustomerInfo
    {
        internal CustomerInfo(
            string appUserId, string originalAppUserId, DateTime? firstSeenAt, DateTime? requestedAt, string managementUrl,
            IReadOnlyDictionary<string, EntitlementInfo> entitlements, IReadOnlyList<SubscriptionInfo> subscriptions,
            IReadOnlyList<NonSubscriptionTransaction> nonSubscriptions, string contentFingerprint,
            VerificationResult verification = VerificationResult.NotRequested)
        {
            AppUserId = appUserId;
            OriginalAppUserId = originalAppUserId;
            FirstSeenAt = firstSeenAt;
            RequestedAt = requestedAt;
            ManagementUrl = managementUrl;
            Entitlements = entitlements;
            ActiveEntitlements = entitlements.Where(pair => pair.Value.IsActive).ToDictionary(pair => pair.Key, pair => pair.Value);
            Subscriptions = subscriptions;
            NonSubscriptions = nonSubscriptions;
            ContentFingerprint = contentFingerprint;
            Verification = verification;
        }

        public string AppUserId { get; }
        public string OriginalAppUserId { get; }
        public DateTime? FirstSeenAt { get; }
        /// <summary>Sunucunun bu bilgiyi hesapladığı an.</summary>
        public DateTime? RequestedAt { get; }
        /// <summary>Kullanıcının aboneliklerini yönetebileceği adres.</summary>
        public string ManagementUrl { get; }
        /// <summary>Uygulamada tanımlı ve en az bir kez satın alınmış bütün haklar (etkin ya da değil).</summary>
        public IReadOnlyDictionary<string, EntitlementInfo> Entitlements { get; }
        /// <summary>Yalnız etkin haklar.</summary>
        public IReadOnlyDictionary<string, EntitlementInfo> ActiveEntitlements { get; }
        /// <summary>Etkin haklardan en az biri geçici mi (<see cref="EntitlementInfo.IsProvisional"/>)?</summary>
        public bool HasProvisionalEntitlements => ActiveEntitlements.Values.Any(item => item.IsProvisional);
        public IReadOnlyList<SubscriptionInfo> Subscriptions { get; }
        public IReadOnlyList<NonSubscriptionTransaction> NonSubscriptions { get; }

        /// <summary>
        /// Yanıt imzasının doğrulama sonucu (sözleşme 3.7). Önbellekten dönen değer kaydedildiği andaki sonucu taşır;
        /// <c>Disabled</c> kipinde ve eski önbellek kayıtlarında <see cref="VerificationResult.NotRequested"/>.
        /// </summary>
        public VerificationResult Verification { get; }

        /// <summary><c>requestedAt</c> dışındaki içeriğin sıradan bağımsız özeti; gereksiz bildirimleri önler.</summary>
        internal string ContentFingerprint { get; }

        /// <summary>Verilen hak etkin mi?</summary>
        public bool IsEntitlementActive(string identifier)
        {
            return identifier != null && ActiveEntitlements.ContainsKey(identifier);
        }
    }

    /// <summary>
    /// Mağaza ürününün yerel fiyat bilgisi (StoreKit <c>Product</c> / Play <c>ProductDetails</c>); Editor, masaüstü ve
    /// WebGL'de ödeme sağlayıcısındaki web fiyatı (<see cref="Package.WebProduct"/>).
    /// </summary>
    public sealed class StoreProduct
    {
        internal StoreProduct(
            string identifier, string title, string description, double price, string priceString, long priceMicros,
            string currencyCode, string subscriptionPeriod, string basePlanId, bool isTestStoreProduct = false)
        {
            Identifier = identifier;
            Title = title;
            Description = description;
            Price = price;
            PriceString = priceString;
            PriceMicros = priceMicros;
            CurrencyCode = currencyCode;
            SubscriptionPeriod = subscriptionPeriod;
            BasePlanId = basePlanId;
            IsTestStoreProduct = isTestStoreProduct;
        }

        /// <summary>Mağaza ürün kimliği (Google'da <c>productId</c>; temel plan ayrı verilir).</summary>
        public string Identifier { get; }
        public string Title { get; }
        public string Description { get; }
        /// <summary>Yerel para biriminde fiyat.</summary>
        public double Price { get; }
        /// <summary>Kullanıcıya gösterilecek biçimlendirilmiş fiyat (ör. "₺599,99").</summary>
        public string PriceString { get; }
        /// <summary>Fiyat × 1.000.000 (sözleşmedeki <c>priceMicros</c>).</summary>
        public long PriceMicros { get; }
        /// <summary>ISO 4217 para birimi.</summary>
        public string CurrencyCode { get; }
        /// <summary>Abonelikte yineleme dönemi (ISO 8601, ör. <c>P1Y</c>); tek seferlik üründe <c>null</c>.</summary>
        public string SubscriptionPeriod { get; }
        /// <summary>Google temel plan kimliği; iOS'ta ve tek seferlik üründe <c>null</c>.</summary>
        public string BasePlanId { get; }
        /// <summary>
        /// <c>true</c> ise ürün Test Store'dan gelir: mağaza fiyatı yoktur (<see cref="Price"/> 0,
        /// <see cref="PriceString"/> boş), satın alma Monaryo sandbox'ına yazılır.
        /// </summary>
        public bool IsTestStoreProduct { get; }
    }

    /// <summary>Satın alınabilir paket.</summary>
    public sealed class Package
    {
        internal Package(string identifier, string offeringIdentifier, StoreProduct product, WebProduct webProduct = null)
        {
            Identifier = identifier;
            PackageType = ModelParser.PackageTypeFor(identifier);
            OfferingIdentifier = offeringIdentifier;
            Product = product;
            WebProduct = webProduct;
        }

        /// <summary>Paket kimliği (ör. <c>$annual</c>).</summary>
        public string Identifier { get; }
        public PackageType PackageType { get; }
        /// <summary>Paketin ait olduğu teklif. Satın almada paket bu kimlikle yerel tarafta yeniden bulunur.</summary>
        public string OfferingIdentifier { get; }
        public StoreProduct Product { get; }
        /// <summary>
        /// Web ödemesi fiyatı (sözleşme 3.11.1); ödeme sağlayıcısı bağlı değilse, ürünün web fiyatı yoksa ve iOS/Android
        /// oyuncularında <c>null</c>.
        /// </summary>
        public WebProduct WebProduct { get; }
    }

    /// <summary>Bir teklif ve mağazada bulunan paketleri.</summary>
    public sealed class Offering
    {
        internal Offering(string identifier, string description, IReadOnlyDictionary<string, object> metadata, IReadOnlyList<Package> availablePackages)
        {
            Identifier = identifier;
            Description = description;
            Metadata = metadata;
            AvailablePackages = availablePackages;
        }

        public string Identifier { get; }
        public string Description { get; }
        /// <summary>Konsolda tanımlanan serbest JSON metadata (değerler JSON türleridir).</summary>
        public IReadOnlyDictionary<string, object> Metadata { get; }
        /// <summary>Mağazada bulunan paketler (sunucudaki sırayla); bulunamayanlar atlanır.</summary>
        public IReadOnlyList<Package> AvailablePackages { get; }

        public Package Annual => ByType(PackageType.Annual);
        public Package SixMonth => ByType(PackageType.SixMonth);
        public Package ThreeMonth => ByType(PackageType.ThreeMonth);
        public Package TwoMonth => ByType(PackageType.TwoMonth);
        public Package Monthly => ByType(PackageType.Monthly);
        public Package Weekly => ByType(PackageType.Weekly);
        public Package Lifetime => ByType(PackageType.Lifetime);

        /// <summary>Kimliğe göre paket; yoksa <c>null</c>.</summary>
        public Package GetPackage(string identifier)
        {
            return AvailablePackages.FirstOrDefault(item => item.Identifier == identifier);
        }

        private Package ByType(PackageType type)
        {
            return AvailablePackages.FirstOrDefault(item => item.PackageType == type);
        }
    }

    /// <summary>Uygulamanın bütün teklifleri.</summary>
    public sealed class Offerings
    {
        internal Offerings(Offering current, IReadOnlyDictionary<string, Offering> all)
        {
            Current = current;
            All = all;
        }

        /// <summary>Paneldeki geçerli teklif; yoksa <c>null</c>.</summary>
        public Offering Current { get; }
        /// <summary>Kimliğe göre bütün teklifler.</summary>
        public IReadOnlyDictionary<string, Offering> All { get; }

        /// <summary>Kimliğe göre teklif; yoksa <c>null</c>.</summary>
        public Offering this[string identifier] => identifier != null && All.TryGetValue(identifier, out var offering) ? offering : null;
    }

    /// <summary><c>PurchasePackageAsync</c> sonucu.</summary>
    public sealed class PurchaseResult
    {
        internal PurchaseResult(CustomerInfo customerInfo, string productIdentifier, string transactionIdentifier)
        {
            CustomerInfo = customerInfo;
            ProductIdentifier = productIdentifier;
            TransactionIdentifier = transactionIdentifier;
        }

        /// <summary>Monaryo doğrulamasından sonraki güncel durum.</summary>
        public CustomerInfo CustomerInfo { get; }
        public string ProductIdentifier { get; }
        /// <summary>Mağaza işlem kimliği (Apple <c>transactionID</c>, Google <c>orderId</c> ya da satın alma jetonu, web ödemesinde sağlayıcının işlem kimliği).</summary>
        public string TransactionIdentifier { get; }
    }

    /// <summary>Konsolda kayıtlı bir mağaza teklifi ve abonenin ona uygunluğu (<c>GET /sdk/v1/offers</c>, sözleşme 3.8.1).</summary>
    public sealed class StoreOffer
    {
        internal StoreOffer(
            Store store, string rawStore, StoreOfferKind kind, string rawKind, string productId, string offerIdentifier,
            string displayName, bool isEligible, bool requiresSignature, string code, string redemptionUrl)
        {
            Store = store;
            RawStore = rawStore;
            Kind = kind;
            RawKind = rawKind;
            ProductId = productId;
            OfferIdentifier = offerIdentifier;
            DisplayName = displayName;
            IsEligible = isEligible;
            RequiresSignature = requiresSignature;
            Code = code;
            RedemptionUrl = redemptionUrl;
        }

        /// <summary>Teklifin mağazası (<see cref="MonaryoSdk.Store.Apple"/> ya da <see cref="MonaryoSdk.Store.Google"/>).</summary>
        public Store Store { get; }
        /// <summary>Sunucunun gönderdiği ham mağaza değeri (ör. <c>apple</c>).</summary>
        public string RawStore { get; }
        public StoreOfferKind Kind { get; }
        /// <summary>Sunucunun gönderdiği ham tür değeri (ör. <c>win_back</c>); bilinmeyen türlerde de korunur.</summary>
        public string RawKind { get; }
        /// <summary>Mağaza ürün kimliği (Google'da temel plan eki olmadan).</summary>
        public string ProductId { get; }
        /// <summary>Mağazadaki teklif kimliği (Google'da temel plan teklifinin <c>offerId</c> değeri).</summary>
        public string OfferIdentifier { get; }
        /// <summary>Konsolda girilen görünen ad.</summary>
        public string DisplayName { get; }
        /// <summary>Abone sunucu kurallarına göre uygun mu (JSON <c>eligible</c>)? Win-back için nihai kararı StoreKit verir.</summary>
        public bool IsEligible { get; }
        /// <summary>Satın almadan önce sunucu imzası gerekir mi (Apple promosyon teklifi)?</summary>
        public bool RequiresSignature { get; }
        /// <summary>Teklif kodu; yalnız uygun aboneye ve yalnız <see cref="StoreOfferKind.OfferCode"/> türünde dolu.</summary>
        public string Code { get; }
        /// <summary>Kod kullanım adresi; yalnız uygun aboneye ve yalnız <see cref="StoreOfferKind.OfferCode"/> türünde dolu.</summary>
        public string RedemptionUrl { get; }

        /// <summary>Köprülere gönderilen sözleşme biçimi (<c>productId</c>, <c>eligible</c>, <c>redemptionUrl</c> …).</summary>
        internal Dictionary<string, object> ToContractObject()
        {
            return new Dictionary<string, object>
            {
                { "store", RawStore },
                { "kind", RawKind },
                { "productId", ProductId },
                { "offerIdentifier", OfferIdentifier },
                { "displayName", DisplayName },
                { "eligible", IsEligible },
                { "requiresSignature", RequiresSignature },
                { "code", Code },
                { "redemptionUrl", RedemptionUrl },
            };
        }
    }

    /// <summary>
    /// Google Play plan değişiminin nasıl ücretlendirileceği (<c>ChangeSubscriptionAsync</c>). iOS'ta değişimi App Store'daki
    /// abonelik grubu yönetir; değer yok sayılır.
    /// </summary>
    public enum SubscriptionReplacementMode
    {
        /// <summary>Play'in önerisi: daha pahalı plana geçişte oransal ücret, daha ucuza geçişte dönem sonu, aynı fiyatta süre aktarımı.</summary>
        Automatic,
        /// <summary>Yeni plan hemen başlar; kalan süre fiyat oranında yeni plana aktarılır.</summary>
        WithTimeProration,
        /// <summary>Yeni plan hemen başlar, yenileme tarihi değişmez; kalan sürenin fiyat farkı alınır (yalnız yükseltme).</summary>
        ChargeProratedPrice,
        /// <summary>Yeni plan hemen başlar; yeni fiyat bir sonraki yenilemede alınır.</summary>
        WithoutProration,
        /// <summary>Yeni plan hemen başlar ve tam fiyatı hemen alınır; kalan değer süre olarak aktarılır.</summary>
        ChargeFullPrice,
        /// <summary>Yeni plan mevcut dönemin sonunda başlar.</summary>
        Deferred,
    }

    /// <summary>Gözlemci kipinde bildirilen satın alma (<c>RecordPurchaseAsync</c>).</summary>
    public sealed class RecordPurchaseRequest
    {
        public RecordPurchaseRequest(string productId)
        {
            ProductId = productId;
        }

        /// <summary>Mağaza ürün kimliği.</summary>
        public string ProductId { get; }

        /// <summary>iOS'ta zorunlu: StoreKit işlem kimliği (Unity IAP'de <c>Product.transactionID</c>).</summary>
        public string TransactionId { get; set; }

        /// <summary>Android'de zorunlu: Play satın alma jetonu (<c>purchaseToken</c>).</summary>
        public string PurchaseToken { get; set; }

        /// <summary>Android: ürün abonelik mi? <c>null</c> ise SDK cihazdaki satın almalardan bulur.</summary>
        public bool? IsSubscription { get; set; }

        /// <summary>Satın almanın yapıldığı teklifin kimliği (raporlama için).</summary>
        public string PresentedOfferingId { get; set; }
    }

    /// <summary>Gözlemci kipinde bildirilen Amazon Appstore satın alması (<c>RecordAmazonPurchaseAsync</c>).</summary>
    public sealed class RecordAmazonPurchaseRequest
    {
        public RecordAmazonPurchaseRequest(string receiptId, string amazonUserId)
        {
            ReceiptId = receiptId;
            AmazonUserId = amazonUserId;
        }

        /// <summary>Amazon makbuz kimliği (<c>Receipt.getReceiptId()</c>).</summary>
        public string ReceiptId { get; }

        /// <summary>Aynı yanıttaki Amazon kullanıcı kimliği (<c>UserData.getUserId()</c>).</summary>
        public string AmazonUserId { get; }

        /// <summary>Birim × 1.000.000; <see cref="Currency"/> ile birlikte verilir. Verilmezse satış raporlara tutarsız girer.</summary>
        public long? PriceMicros { get; set; }

        /// <summary>ISO 4217 para birimi.</summary>
        public string Currency { get; set; }

        /// <summary>Satın almanın yapıldığı teklifin kimliği (raporlama için).</summary>
        public string PresentedOfferingId { get; set; }
    }

    /// <summary>Yerel paywall sunumunun sonucu.</summary>
    public enum PaywallResultType
    {
        /// <summary>Satın alma Monaryo'da doğrulandı; <see cref="PaywallResult.CustomerInfo"/> güncel durumdur.</summary>
        Purchased,
        /// <summary>Satın alımlar geri yüklendi; hakların durumu <see cref="PaywallResult.CustomerInfo"/> ile denetlenmelidir.</summary>
        Restored,
        /// <summary>Kullanıcı paywall'u satın almadan kapattı.</summary>
        Cancelled,
        /// <summary>Paywall gösterilemedi; ayrıntı <see cref="PaywallResult.Error"/>'dadır.</summary>
        Error,
    }

    /// <summary><c>PresentPaywallAsync</c> sonucu.</summary>
    public sealed class PaywallResult
    {
        internal PaywallResult(PaywallResultType type, CustomerInfo customerInfo, MonaryoException error)
        {
            Type = type;
            CustomerInfo = customerInfo;
            Error = error;
        }

        public PaywallResultType Type { get; }
        /// <summary><see cref="PaywallResultType.Purchased"/> ve <see cref="PaywallResultType.Restored"/> sonuçlarında dolu.</summary>
        public CustomerInfo CustomerInfo { get; }
        /// <summary>Yalnız <see cref="PaywallResultType.Error"/> sonucunda dolu.</summary>
        public MonaryoException Error { get; }
    }

    /// <summary>Karşılama akışının (onboarding flow) kapanma sonucu.</summary>
    public enum FlowResultType
    {
        /// <summary>Kullanıcı akışı tamamladı.</summary>
        Completed,
        /// <summary>Kullanıcı akışı bitirmeden kapattı.</summary>
        Dismissed,
        /// <summary>Akış indirilemedi ya da gösterilemedi; ayrıntı <see cref="FlowResult.Error"/>'dadır.</summary>
        Error,
    }

    /// <summary><c>PresentFlowAsync</c> sonucu (sözleşme 7.4).</summary>
    public sealed class FlowResult
    {
        internal FlowResult(FlowResultType type, IReadOnlyDictionary<string, IReadOnlyList<string>> answers, string lastScreenId,
            MonaryoException error)
        {
            Type = type;
            Answers = answers ?? new Dictionary<string, IReadOnlyList<string>>();
            LastScreenId = lastScreenId;
            Error = error;
        }

        public FlowResultType Type { get; }
        /// <summary>Verilen yanıtlar: soru kimliği → seçilen seçenek kimlikleri. Hata sonucunda boştur.</summary>
        public IReadOnlyDictionary<string, IReadOnlyList<string>> Answers { get; }
        /// <summary>Kapanırken görünen ekran; akış daha yüklenirken kapatıldıysa ya da gösterilemediyse <c>null</c>.</summary>
        public string LastScreenId { get; }
        /// <summary>Yalnız <see cref="FlowResultType.Error"/> sonucunda dolu.</summary>
        public MonaryoException Error { get; }
    }

    /// <summary>
    /// <c>GetFlowAsync</c> sonucu: yayındaki karşılama akışı (sözleşme 3.13.1). Akışı kendi Unity arayüzünüzle çizmek ya da
    /// göstermeden önce yayında olduğunu denetlemek içindir; hazır gösterim için <c>PresentFlowAsync</c> kullanılır.
    /// </summary>
    public sealed class MonaryoFlow
    {
        internal MonaryoFlow(string id, int version, string documentJson)
        {
            Id = id;
            Version = version;
            DocumentJson = documentJson;
        }

        /// <summary>Konsoldaki kalıcı kimlik.</summary>
        public string Id { get; }
        /// <summary>Yayınlanmış sürüm numarası.</summary>
        public int Version { get; }
        /// <summary>Akış belgesi (<c>contracts/flow-v1.json</c>), sunucunun gönderdiği haliyle JSON metni.</summary>
        public string DocumentJson { get; }
    }

    /// <summary><c>PresentFlowAsync</c> seçenekleri.</summary>
    public sealed class FlowOptions
    {
        /// <summary>
        /// Akıştaki "bildirim izni iste" eylemi için ana iş parçacığında çağrılır; uygulama sistem iznini kendi sorar ve
        /// izin verildiyse <c>true</c> döndürür. SDK izni kendisi istemez. Verilmezse ya da hata fırlatırsa akış izin
        /// verilmemiş sayarak sürer.
        /// </summary>
        public Func<Task<bool>> OnRequestNotifications { get; set; }
    }

    /// <summary>Customer Center ekranının kapanma sonucu.</summary>
    public enum CustomerCenterResultType
    {
        /// <summary>Kullanıcı ekranı kapattı; ekran açıkken geri yükleme yapılmadı.</summary>
        Dismissed,
        /// <summary>Ekran açıkken satın alımlar geri yüklendi; <see cref="CustomerCenterResult.CustomerInfo"/> son durumdur.</summary>
        Restored,
        /// <summary>Ekran gösterilemedi; ayrıntı <see cref="CustomerCenterResult.Error"/>'dadır.</summary>
        Error,
    }

    /// <summary><c>PresentCustomerCenterAsync</c> sonucu.</summary>
    public sealed class CustomerCenterResult
    {
        internal CustomerCenterResult(CustomerCenterResultType type, CustomerInfo customerInfo, MonaryoException error)
        {
            Type = type;
            CustomerInfo = customerInfo;
            Error = error;
        }

        public CustomerCenterResultType Type { get; }
        /// <summary>Yalnız <see cref="CustomerCenterResultType.Restored"/> sonucunda dolu.</summary>
        public CustomerInfo CustomerInfo { get; }
        /// <summary>Yalnız <see cref="CustomerCenterResultType.Error"/> sonucunda dolu.</summary>
        public MonaryoException Error { get; }
    }

    /// <summary>Hazır abonelik yönetim ekranının (Customer Center) seçenekleri.</summary>
    public sealed class CustomerCenterOptions
    {
        /// <summary>Destek e-postası; verilirse "Destekle iletişime geç" konu satırında <c>appUserId</c> bulunan <c>mailto:</c> açar.</summary>
        public string SupportEmail { get; set; }

        /// <summary>Destek adresi (https); e-posta verilmediyse kullanılır. İkisi de yoksa destek satırı gizlenir.</summary>
        public string SupportUrl { get; set; }

        /// <summary>Metin dili (ör. <c>de</c> ya da <c>pt-BR</c>); verilmezse cihaz dili. SDK'da metni olmayan dil İngilizceye düşer.</summary>
        public string LocaleOverride { get; set; }

        /// <summary>Anahtar bazında metin geçersiz kılmaları (anahtarlar yerel SDK'larla aynıdır).</summary>
        public IDictionary<string, string> Strings { get; set; } = new Dictionary<string, string>();

        /// <summary>Köprülere gönderilen biçim.</summary>
        internal Dictionary<string, object> ToBridgeObject()
        {
            var strings = new Dictionary<string, object>();
            if (Strings != null)
            {
                foreach (var pair in Strings)
                {
                    if (pair.Key != null && pair.Value != null) strings[pair.Key] = pair.Value;
                }
            }
            return new Dictionary<string, object>
            {
                { "supportEmail", string.IsNullOrWhiteSpace(SupportEmail) ? null : SupportEmail.Trim() },
                { "supportUrl", string.IsNullOrWhiteSpace(SupportUrl) ? null : SupportUrl.Trim() },
                { "localeOverride", string.IsNullOrWhiteSpace(LocaleOverride) ? null : LocaleOverride.Trim() },
                { "strings", strings },
            };
        }
    }

    /// <summary><c>LogInAsync</c> sonucu.</summary>
    public sealed class LogInResult
    {
        internal LogInResult(CustomerInfo customerInfo, bool created)
        {
            CustomerInfo = customerInfo;
            Created = created;
        }

        public CustomerInfo CustomerInfo { get; }
        /// <summary><c>true</c> ise bu kimlikle yeni bir abone oluşturuldu.</summary>
        public bool Created { get; }
    }

    /// <summary><c>SetAttributesAsync</c> sonucu (sözleşme bölüm 3.5).</summary>
    public sealed class SetAttributesResult
    {
        internal SetAttributesResult(int updated, int deleted, IReadOnlyList<string> ignored)
        {
            Updated = updated;
            Deleted = deleted;
            Ignored = ignored;
        }

        public int Updated { get; }
        public int Deleted { get; }
        /// <summary>Sunucunun saklamadığı anahtarlar (ör. <c>$ip</c>).</summary>
        public IReadOnlyList<string> Ignored { get; }
    }

    /// <summary>
    /// SDK günlüğünün ayrıntı düzeyi (<see cref="Monaryo.LogLevel"/>). Her düzey kendinden önemlileri de içerir; varsayılan
    /// <see cref="Warn"/>. iOS ve Android'de yerel SDK'ya iletilir; Editor, masaüstü ve WebGL'de C# istemcisinin günlüğünü belirler.
    /// </summary>
    public enum LogLevel
    {
        /// <summary>Hiçbir şey yazılmaz.</summary>
        None,
        /// <summary>Yalnız hatalar.</summary>
        Error,
        /// <summary>Hatalar ve uyarılar (varsayılan).</summary>
        Warn,
        /// <summary>Önemli adımlar (yapılandırma, satın alma sonucu).</summary>
        Info,
        /// <summary>Hata ayıklama ayrıntıları (olay kuyruğu, ağ denemeleri). Yayın derlemesinde açmayın.</summary>
        Debug,
    }

    /// <summary>
    /// App Store'dan başlatılan satın alma (ürün sayfasındaki uygulama içi satın alma tanıtımı ya da win-back teklifi; iOS).
    /// <see cref="MonaryoConfiguration.OnPurchaseIntent"/> ile gelir ve <see cref="Monaryo.PurchaseIntentAsync"/> ile tamamlanır.
    /// </summary>
    public sealed class StorePurchaseIntent
    {
        internal StorePurchaseIntent(string productIdentifier, string winBackOfferIdentifier)
        {
            ProductIdentifier = productIdentifier;
            WinBackOfferIdentifier = winBackOfferIdentifier;
        }

        /// <summary>Satın alınmak istenen App Store ürününün kimliği.</summary>
        public string ProductIdentifier { get; }

        /// <summary>Satın alma bir win-back teklifiyle başladıysa teklifin kimliği (iOS 18+); yoksa <c>null</c>.</summary>
        public string WinBackOfferIdentifier { get; }
    }

    /// <summary><c>Monaryo.Configure</c> seçenekleri.</summary>
    public sealed class MonaryoConfiguration
    {
        public MonaryoConfiguration(string apiKey)
        {
            ApiKey = apiKey;
        }

        /// <summary>Herkese açık anahtar (<c>mpk_</c>). Gizli anahtar (<c>msk_</c>) reddedilir.</summary>
        public string ApiKey { get; }

        /// <summary>Kendi kullanıcı kimliğiniz. Verilmezse kalıcı bir anonim kimlik (<c>$anon:&lt;uuid&gt;</c>) kullanılır.</summary>
        public string AppUserId { get; set; }

        /// <summary>API adresi. Varsayılan <c>https://api.monaryo.com</c>.</summary>
        public string BaseUrl { get; set; }

        /// <summary>Android: satın alındıktan sonra tüketilecek (consume) tek seferlik Play ürün kimlikleri.</summary>
        public IList<string> AndroidConsumableProductIds { get; set; } = new List<string>();

        /// <summary>
        /// Test Store kullanımı. <c>null</c> (varsayılan): Unity Editor'de açık, cihazda kapalı (cihazda StoreKit /
        /// Play Billing kullanılır). <c>true</c>: cihazda da Test Store kullanılır (QA derlemeleri için).
        /// Test Store'un konsolda uygulama için açılmış olması gerekir; kapalıysa <c>test_store_disabled</c> döner.
        /// </summary>
        public bool? UseTestStore { get; set; }

        /// <summary>
        /// Gözlemci kipi: uygulama kendi satın alma kodunu korur, Monaryo işlemleri yalnız kaydeder. SDK işlem bitirmez,
        /// onaylamaz (acknowledge) ve tüketmez; satın almayı <c>RecordPurchaseAsync</c> ile bildirin. Satın alma, plan değişimi ve
        /// yerel paywall <c>observer_mode_enabled</c> verir. <see cref="UseTestStore"/> = <c>true</c> ile birlikte kullanılamaz.
        /// Yalnız iOS ve Android oyuncularında etkilidir; Editor, masaüstü ve WebGL'de yok sayılır.
        /// </summary>
        public bool ObserverMode { get; set; }

        /// <summary>
        /// Monaryo sunucusuna ulaşılamazken (ağ hatası ya da 5xx) yapılan satın alma, mağazanın cihazda doğruladığı işleme ve
        /// sunucunun önceden imzalayıp gönderdiği ürün-hak eşlemesine dayanarak geçici hak açsın mı (sözleşme 7.7)? En çok 3 gün
        /// sürer, hakta <see cref="EntitlementInfo.IsProvisional"/> görünür; sunucuya ulaşılınca sunucunun yanıtı geçerli olur.
        /// Verilmezse <c>Informational</c> kipinde açık, <c>Enforced</c> kipinde kapalıdır. <c>Disabled</c> kipinde, gözlemci
        /// kipinde, Test Store'da ve Amazon'da her zaman kapalıdır. Yalnız iOS ve Android oyuncularında etkilidir.
        /// </summary>
        public bool? OfflinePurchaseAccess { get; set; }

        /// <summary>
        /// Android oyuncusunun mağazası; varsayılan Google Play. <see cref="MonaryoSdk.AndroidStore.Amazon"/> yalnız Amazon
        /// Appstore'a çıkan yapıda kullanılır ve Gradle'da <c>monaryoAmazon=true</c> ister. iOS, WebGL, masaüstü ve Editor'de
        /// Amazon yoktur; değer yok sayılır.
        /// </summary>
        public AndroidStore AndroidStore { get; set; } = AndroidStore.Google;

        /// <summary>
        /// İmzalı yanıt doğrulama kipi (sözleşme 3.7). Varsayılan <see cref="EntitlementVerificationMode.Informational"/>:
        /// sonuç <see cref="CustomerInfo.Verification"/> alanına yazılır, haklar yine döner.
        /// </summary>
        public EntitlementVerificationMode EntitlementVerification { get; set; } = EntitlementVerificationMode.Informational;

        /// <summary>
        /// Uygulamaya gömülü Ed25519 açık anahtarları (32 bayt, standart base64). Verilirse yalnız bunlar kullanılır;
        /// boşsa anahtarlar <c>GET /sdk/v1/keys</c> ile alınıp cihazda saklanır.
        /// </summary>
        public IList<string> SigningPublicKeys { get; set; } = new List<string>();

        /// <summary>
        /// Web ödemesinin (sözleşme 3.11) WebGL'deki açılış biçimi. Masaüstü ve Editor her zaman sistem tarayıcısını açar;
        /// iOS ve Android oyuncularında web ödemesi başlatılmaz.
        /// </summary>
        public CheckoutMode CheckoutMode { get; set; } = CheckoutMode.Redirect;

        /// <summary>
        /// Web ödemesinden sonraki varsayılan dönüş adresi; kökeni konsoldaki izinli dönüş adreslerinde olmalıdır. WebGL'de
        /// verilmezse bulunulan sayfa, masaüstünde verilmezse Monaryo'nun dönüş sayfası kullanılır.
        /// </summary>
        public string SuccessUrl { get; set; }

        /// <summary>Vazgeçince varsayılan dönüş adresi; verilmezse <see cref="SuccessUrl"/>. Masaüstünde yalnız <see cref="SuccessUrl"/> ile birlikte gönderilir.</summary>
        public string CancelUrl { get; set; }

        /// <summary>
        /// App Store'dan başlatılan satın almaları (iOS) uygulamanın karşılaması için dinleyici. Verilirse SDK satın almayı
        /// <b>erteler</b> ve niyeti ana iş parçacığında bu dinleyiciye bildirir; uygulama hazır olduğunda (ör. oturum açıldıktan,
        /// açılış ekranı geçtikten sonra) <see cref="Monaryo.PurchaseIntentAsync"/> ile tamamlar. Hemen satın almak için
        /// dinleyicinin içinde çağırın. Verilmezse yerel SDK'nın varsayılanı geçerlidir: satın alma hemen başlar. Android,
        /// Editor, masaüstü ve WebGL'de hiç çağrılmaz.
        /// </summary>
        public Action<StorePurchaseIntent> OnPurchaseIntent { get; set; }
    }
}
