using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace MonaryoSdk
{
    /// <summary>
    /// Monaryo Unity SDK'sının giriş noktası.
    ///
    /// <code>
    /// Monaryo.Configure(new MonaryoConfiguration("mpk_…"));
    /// var info = await Monaryo.GetCustomerInfoAsync();
    /// if (info.IsEntitlementActive("premium")) { … }
    /// </code>
    ///
    /// Bütün işlemler <see cref="Task"/> döndürür ve hata durumunda <see cref="MonaryoException"/> fırlatır.
    /// Unity ana iş parçacığından çağrıldığında <c>await</c> sonrası kod ve <see cref="CustomerInfoUpdated"/>
    /// dinleyicileri ana iş parçacığında çalışır; sonuçla doğrudan UI güncellenebilir.
    ///
    /// Platform seçimi: iOS oyuncusunda MonaryoSwift (StoreKit 2), Android oyuncusunda Kotlin SDK'sı
    /// (Play Billing), Unity Editor ve diğer platformlarda Monaryo API'sini doğrudan kullanan C# istemcisi
    /// (satın almalar Test Store'a yazılır; Test Store kapalıysa web ödemesi kullanılır).
    /// </summary>
    public static partial class Monaryo
    {
        private static readonly object Gate = new object();
        private static MonaryoClient _client;

        /// <summary>Testlerde platform seçimini geçersiz kılar.</summary>
        internal static Func<MonaryoConfiguration, IMonaryoPlatform> PlatformOverride;

        /// <summary>SDK yapılandırıldı mı?</summary>
        public static bool IsConfigured
        {
            get
            {
                lock (Gate) return _client != null && _client.IsConfigured;
            }
        }

        /// <summary>Etkin platform: <c>ios</c>, <c>android</c> ya da <c>managed</c> (Editor, masaüstü, WebGL). Yapılandırılmadıysa <c>null</c>.</summary>
        public static string PlatformName
        {
            get
            {
                lock (Gate) return _client?.PlatformName;
            }
        }

        /// <summary>
        /// SDK günlüğünün ayrıntı düzeyi; varsayılan <see cref="MonaryoSdk.LogLevel.Warn"/>. <see cref="Configure"/> öncesinde de
        /// sonrasında da atanabilir: iOS ve Android'de yerel SDK'ya iletilir (yapılandırmada ve her değişiklikte), Editor,
        /// masaüstü ve WebGL'de C# istemcisinin günlüğünü belirler. Günlük anahtar, jeton ya da kişisel veri içermez.
        /// </summary>
        public static LogLevel LogLevel
        {
            get => MonaryoLog.Level;
            set
            {
                MonaryoLog.Level = value;
                Client(false)?.ForwardLogLevel(value);
            }
        }

        /// <summary>Son bilinen abone bilgisi (ağ çağrısı yapmaz); henüz alınmadıysa <c>null</c>.</summary>
        public static CustomerInfo CachedCustomerInfo => Client(false)?.CachedCustomerInfo;

        /// <summary>
        /// Abone bilgisi değiştiğinde (satın alma, yenileme, geri yükleme, kimlik değişikliği) çağrılır. Aynı içerik
        /// tekrar bildirilmez. Abone olunduğunda bilinen bir değer varsa hemen bir kez çağrılır.
        /// Yapılandırmadan önce de abone olunabilir; dinleyiciler yeniden yapılandırmada korunur.
        /// </summary>
        public static event Action<CustomerInfo> CustomerInfoUpdated
        {
            add
            {
                lock (Gate)
                {
                    if (value == null || PendingListeners.Contains(value)) return;
                    PendingListeners.Add(value);
                }
                Client(false)?.AddCustomerInfoListener(value);
            }
            remove
            {
                lock (Gate) PendingListeners.Remove(value);
                Client(false)?.RemoveCustomerInfoListener(value);
            }
        }

        private static readonly List<Action<CustomerInfo>> PendingListeners = new List<Action<CustomerInfo>>();

        /// <summary>
        /// SDK'yı yapılandırır. Uygulama açılışında bir kez, ana iş parçacığından çağrılır. Geçersiz yapılandırma
        /// (ör. <c>msk_</c> anahtarı) hemen <see cref="MonaryoException"/> fırlatır; yerel başlatma arka planda
        /// sürer ve diğer çağrılar onu bekler. Dönen <see cref="Task"/> beklenmek zorunda değildir.
        /// </summary>
        public static Task Configure(MonaryoConfiguration configuration)
        {
            if (configuration == null) throw new MonaryoException(MonaryoErrorCode.ConfigurationError, "Monaryo: yapılandırma zorunludur.");
            // Doğrulama platform oluşturulmadan yapılır: gizli anahtar yerel katmana hiç ulaşmaz.
            Validation.ApiKey(configuration.ApiKey);
            var platform = CreatePlatform(configuration);
            var client = new MonaryoClient(platform, SynchronizationContext.Current);
            var task = client.Configure(configuration);
            Action<CustomerInfo>[] listeners;
            MonaryoClient previous;
            lock (Gate)
            {
                previous = _client;
                _client = client;
                listeners = PendingListeners.ToArray();
            }
            previous?.Detach();
            foreach (var listener in listeners) client.AddCustomerInfoListener(listener);
            return task;
        }

        /// <summary>Abone bilgisini döndürür (5 dakikalık önbellek; ağ yoksa önbellekteki değer).</summary>
        /// <param name="forceRefresh"><c>true</c> ise önbellek atlanır.</param>
        public static Task<CustomerInfo> GetCustomerInfoAsync(bool forceRefresh = false) => Client(true).GetCustomerInfoAsync(forceRefresh);

        /// <summary>
        /// Teklifleri mağaza fiyatlarıyla döndürür. Mağazada bulunamayan paketler atlanır. Editor, masaüstü ve WebGL'de Test
        /// Store kapalıyken web fiyatı olan paketler (<see cref="Package.WebProduct"/>) sağlayıcının fiyatıyla gelir.
        /// </summary>
        public static Task<Offerings> GetOfferingsAsync() => Client(true).GetOfferingsAsync();

        /// <summary>
        /// Bir yerleşimin (placement) tekliflerini döndürür: <see cref="Offerings.Current"/>, konsolda bu yerleşime atanmış
        /// tekliftir. Önbellek yerleşim başınadır.
        /// </summary>
        /// <param name="placement">Konsoldaki yerleşim anahtarı (ör. <c>onboarding</c>); <c>null</c> ise <see cref="GetOfferingsAsync()"/> ile aynıdır.</param>
        public static Task<Offerings> GetOfferingsAsync(string placement) => Client(true).GetOfferingsAsync(placement);

        /// <summary>
        /// Etkin aboneliği başka bir plana geçirir (yükseltme/düşürme). Android'de eski satın alma cihazda otomatik bulunur ve
        /// <paramref name="replacementMode"/> ile Play'e bildirilir; <see cref="SubscriptionReplacementMode.Deferred"/> değişimde yeni
        /// plan dönem sonunda başlar, dönen abone bilgisi o ana dek eski ürünü gösterir. iOS'ta değişimi App Store'daki abonelik grubu
        /// yönetir: yükseltme hemen, düşürme dönem sonunda geçerli olur ve son iki değer yok sayılır. Android'de değiştirilecek
        /// abonelik yoksa <c>no_active_subscription</c>; Editor, masaüstü ve WebGL'de Test Store kapalıysa <c>unsupported_platform</c>.
        /// </summary>
        /// <param name="package">Geçilecek planın paketi.</param>
        /// <param name="replacementMode">Play değişim kipi; varsayılan Play'in önerisi.</param>
        /// <param name="oldProductId">Birden fazla etkin Play aboneliği varsa değiştirilecek olanın ürün kimliği.</param>
        public static Task<PurchaseResult> ChangeSubscriptionAsync(Package package,
            SubscriptionReplacementMode replacementMode = SubscriptionReplacementMode.Automatic, string oldProductId = null) =>
            Client(true).ChangeSubscriptionAsync(package, replacementMode, oldProductId);

        /// <summary>
        /// Gözlemci kipinde (<see cref="MonaryoConfiguration.ObserverMode"/>) uygulamanın kendi satın almasını bildirir. İşlemi
        /// bitirme/onaylama uygulamada kalır; tüketilebilir ürünü bildirmeden önce bitirmeyin ya da tüketmeyin. Kip kapalıysa
        /// <c>observer_mode_required</c>, platformun istediği kimlik yoksa <c>validation_failed</c>, işlem cihazda bulunamazsa
        /// <c>transaction_not_found</c>; Editor, masaüstü ve WebGL'de <c>unsupported_platform</c>.
        /// </summary>
        public static Task<CustomerInfo> RecordPurchaseAsync(RecordPurchaseRequest request) => Client(true).RecordPurchaseAsync(request);

        /// <summary>
        /// Gözlemci kipinde uygulamanın Amazon Appstore SDK ile yaptığı satın almayı bildirir (sözleşme 3.12).
        /// <c>notifyFulfillment</c> uygulamada kalır; onu bu çağrı başarıyla döndükten sonra yapın. Android dışında
        /// <c>unsupported_platform</c>; değerler eksikse ya da <see cref="MonaryoConfiguration.AndroidStore"/> Amazon değilse
        /// <c>validation_failed</c>.
        /// </summary>
        public static Task<CustomerInfo> RecordAmazonPurchaseAsync(RecordAmazonPurchaseRequest request) => Client(true).RecordAmazonPurchaseAsync(request);

        /// <summary>
        /// Paketi satın alır ve Monaryo'da doğrular. Kullanıcı iptal ederse <see cref="MonaryoException.UserCancelled"/>
        /// <c>true</c> olan hata fırlatılır. Aynı anda ikinci satın alma <c>purchase_in_progress</c> döndürür.
        /// </summary>
        public static Task<PurchaseResult> PurchasePackageAsync(Package package) => Client(true).PurchasePackageAsync(package);

        /// <summary>
        /// Paketi satın alır; web ödemesinde (sözleşme 3.11) <paramref name="options"/> ve iptal belirtecini kullanır. iOS ve
        /// Android'de mağazanın kendi satın alması çalışır, web ödemesi başlatılmaz ve bu iki değer başlamış satın almayı etkilemez.
        /// <list type="bullet">
        /// <item><description>Masaüstü ve Editor: ödeme sayfası sistem tarayıcısında açılır, sonuç burada beklenir.</description></item>
        /// <item><description>WebGL, <see cref="CheckoutMode.Redirect"/>: sayfadan ayrılınır; sonucu dönüşte <see cref="ResumeCheckoutAsync"/> verir.</description></item>
        /// <item><description>WebGL, <see cref="CheckoutMode.Popup"/>: yeni pencere açılır, sonuç burada beklenir.</description></item>
        /// </list>
        /// Aynı ödeme için açık oturum varsa yenisi açılmaz; sonuç her zaman sunucudan doğrulanır. Vazgeçme, iptal ve süresi dolan
        /// oturum <c>purchase_cancelled</c>, 10 dakikada sonuçlanmayan ödeme <c>payment_pending</c>, başarısız ödeme
        /// <c>store_error</c>, web fiyatı olmayan paket <c>store_not_available</c> fırlatır. Sunucu kodları: <c>buyer_required</c>,
        /// <c>already_subscribed</c>, <c>return_url_not_allowed</c>, <c>web_payments_not_configured</c>.
        /// </summary>
        /// <param name="package">Satın alınacak paket.</param>
        /// <param name="options">Web ödemesi seçenekleri; <c>null</c> olabilir.</param>
        /// <param name="cancellationToken">Beklemeyi bitirir ve ödeme penceresini kapatır; ödeme oturumu sunucuda açık kalabilir.</param>
        public static Task<PurchaseResult> PurchasePackageAsync(Package package, PurchaseOptions options, CancellationToken cancellationToken) =>
            Client(true).PurchasePackageAsync(package, options, cancellationToken);

        /// <summary>
        /// Web ödemesinden dönüşün sonucunu verir (sözleşme 3.11.6). <see cref="Configure"/> sırasında kendiliğinden başlar; bu çağrı
        /// aynı sonucu döndürür. Dönüş adresindeki <c>monaryo_checkout</c> parametresi ödeme kanıtı değildir: durum sunucudan sorulur
        /// ve kesinleşince parametre adres çubuğundan kaldırılır. Ödemeden dönülmediyse ve yarım kalan oturum yoksa <c>null</c>;
        /// yarım kalan oturumun durumu bir kez sorulur (<see cref="ResumeCheckoutStatus.Pending"/> olabilir). iOS ve Android
        /// oyuncularında ve Test Store açıkken her zaman <c>null</c>.
        /// </summary>
        public static Task<ResumeCheckoutResult> ResumeCheckoutAsync() => Client(true).ResumeCheckoutAsync();

        /// <summary>
        /// Paketi bir teklifle satın alır (sözleşme 3.8): iOS'ta Apple promosyon (sunucu imzalı) ve win-back (iOS 18+),
        /// Android'de Google temel plan teklifi (<see cref="StoreOfferKind.DeveloperOffer"/>). Teklif kodları satın alma
        /// değildir; <see cref="PresentOfferCodeRedemptionAsync"/> kullanılır. Teklif bu platformda kullanılamıyorsa
        /// <c>offer_not_supported</c>, abone uygun değilse <c>offer_not_eligible</c> fırlatılır.
        /// <paramref name="offer"/> <c>null</c> ise teklifsiz satın almayla aynıdır.
        /// </summary>
        public static Task<PurchaseResult> PurchasePackageAsync(Package package, StoreOffer offer) => Client(true).PurchasePackageAsync(package, offer);

        /// <summary>
        /// Konsolda kayıtlı etkin teklifleri ve geçerli abonenin uygunluğunu döndürür (<c>GET /sdk/v1/offers</c>).
        /// </summary>
        /// <param name="productId">Verilirse yalnız bu ürünün teklifleri (Google'da temel plan eki olmadan).</param>
        public static Task<IReadOnlyList<StoreOffer>> GetOffersAsync(string productId = null) => Client(true).GetOffersAsync(productId);

        /// <summary>
        /// Teklif kodu kullanımını başlatır. iOS'ta App Store kod kullanım ekranı açılır (<paramref name="offer"/> gerekmez);
        /// Android'de ve Editor/masaüstünde teklifin <c>RedemptionUrl</c> adresi (Google'da yoksa
        /// <c>https://play.google.com/redeem?code=…</c>) açılır, bu yüzden <see cref="StoreOfferKind.OfferCode"/> türünde
        /// bir teklif verilmelidir. Kod kullanılınca satın alma mağazadan otomatik olarak Monaryo'ya bildirilir.
        /// </summary>
        public static Task PresentOfferCodeRedemptionAsync(StoreOffer offer = null) => Client(true).PresentOfferCodeRedemptionAsync(offer);

        /// <summary>
        /// Paywall kapandığında (satın alma, geri yükleme, kapatma ya da gösterilememe) ana iş parçacığında çağrılır.
        /// <see cref="PresentPaywallAsync"/> sonucunun aynısıdır; sonucu merkezi bir yerde işlemek için kullanılır.
        /// </summary>
        public static event Action<PaywallResult> PaywallClosed;

        /// <summary>Customer Center kapandığında ana iş parçacığında çağrılır (<see cref="PresentCustomerCenterAsync"/> sonucu).</summary>
        public static event Action<CustomerCenterResult> CustomerCenterClosed;

        /// <summary>
        /// Paywall metinlerindeki özel değişkenlerin (<c>{{custom.ad}}</c>) değerlerini belirler; önceki değerlerin yerine
        /// geçer. Paywall'u göstermeden önce çağırın ve bitmesini bekleyin. Değerler düz metin olarak yazılır (en çok 200
        /// karakter), yalnız bellekte tutulur, sunucuya gönderilmez ve <see cref="LogOutAsync"/> ile silinir. Adı biçime
        /// uymayan (<c>^[a-z][A-Za-z0-9_]{0,31}$</c>) ya da boş değer yok sayılır; yerine belgedeki varsayılan metin
        /// kullanılır. Editor, masaüstü ve WebGL'de yerel paywall olmadığından etkisi yoktur.
        /// </summary>
        public static Task SetPaywallVariablesAsync(IDictionary<string, string> variables) => Client(true).SetPaywallVariablesAsync(variables);

        /// <summary>
        /// Teklifin konsolda tasarlanan paywall'unu tam ekran yerel modal olarak gösterir (iOS: <c>PaywallViewController</c>,
        /// Android: <c>Monaryo.presentPaywall</c>) ve kapandığında sonucu döndürür. Satın alma ve geri yükleme paywall
        /// içinden yapılır; sonuç <see cref="CustomerInfoUpdated"/> dinleyicilerine de yansır. Gösterilemezse hata
        /// fırlatılmaz, <see cref="PaywallResultType.Error"/> döner. Unity Editor, masaüstü ve WebGL'de yerel arayüz
        /// olmadığından sonuç <c>presentation_unavailable</c> hatasıdır.
        /// </summary>
        /// <param name="offeringId">Gösterilecek teklif; <c>null</c> ise geçerli (current) teklif.</param>
        public static Task<PaywallResult> PresentPaywallAsync(string offeringId = null) => PresentAsync(offeringId, null);

        /// <summary>Bir yerleşime (placement) konsolda atanmış paywall'u gösterir; davranışı <see cref="PresentPaywallAsync"/> ile aynıdır.</summary>
        /// <param name="placement">Konsoldaki yerleşim anahtarı (ör. <c>onboarding</c>).</param>
        public static Task<PaywallResult> PresentPaywallForPlacementAsync(string placement) => PresentAsync(null, placement);

        private static async Task<PaywallResult> PresentAsync(string offeringId, string placement)
        {
            var client = Client(true);
            var result = await client.PresentPaywallAsync(offeringId, placement);
            client.Dispatch(() => Raise(PaywallClosed, result, nameof(PaywallClosed)));
            return result;
        }

        /// <summary>
        /// Hazır abonelik yönetim ekranını (Customer Center) yerel modal olarak gösterir: etkin abonelikler, yönetim,
        /// geri yükleme, iade isteği (iOS) ve destek iletişimi. Kapandığında sonucu döndürür; gösterilemezse
        /// <see cref="CustomerCenterResultType.Error"/> döner (Editor/masaüstü/WebGL'de <c>presentation_unavailable</c>).
        /// </summary>
        public static async Task<CustomerCenterResult> PresentCustomerCenterAsync(CustomerCenterOptions options = null)
        {
            var client = Client(true);
            var result = await client.PresentCustomerCenterAsync(options);
            client.Dispatch(() => Raise(CustomerCenterClosed, result, nameof(CustomerCenterClosed)));
            return result;
        }

        /// <summary>Karşılama akışı kapandığında ana iş parçacığında çağrılır (<see cref="PresentFlowAsync"/> sonucu).</summary>
        public static event Action<FlowResult> FlowClosed;

        /// <summary>
        /// Yayındaki karşılama akışını indirir (sözleşme 3.13.1). Önbelleğe alınmaz; akışı kendi Unity arayüzünüzle çizmek
        /// ya da göstermeden önce yayında olduğunu denetlemek için kullanılır. Editor, masaüstü ve WebGL'de de çalışır.
        /// Akış yayında değilse <c>flow_not_found</c>, ağ yoksa <c>network_error</c> koduyla <see cref="MonaryoException"/> fırlatır.
        /// </summary>
        /// <param name="flowId">Konsoldaki akış kimliği (ör. <c>onboarding</c>).</param>
        public static Task<MonaryoFlow> GetFlowAsync(string flowId) => Client(true).GetFlowAsync(flowId);

        /// <summary>
        /// Konsolda tasarlanan karşılama akışını (onboarding flow) tam ekran yerel modal olarak gösterir (iOS ve Android'de
        /// yerel SDK'nın <c>presentFlow</c> çağrısı) ve kapandığında sonucu döndürür (sözleşme 7.4). Ekran ve yanıt
        /// olaylarını yerel SDK gönderir; öznitelik anahtarı tanımlı soruların yanıtları sunucuda abone özniteliğine yazılır.
        /// Akış indirilemez ya da gösterilemezse hata fırlatılmaz, <see cref="FlowResultType.Error"/> döner
        /// (Editor/masaüstü/WebGL'de <c>presentation_unavailable</c>).
        /// </summary>
        /// <param name="flowId">Konsoldaki akış kimliği (ör. <c>onboarding</c>).</param>
        /// <param name="options">Bildirim izni geri çağrısı; bkz. <see cref="FlowOptions"/>.</param>
        public static async Task<FlowResult> PresentFlowAsync(string flowId, FlowOptions options = null)
        {
            var client = Client(true);
            var result = await client.PresentFlowAsync(flowId, options);
            client.Dispatch(() => Raise(FlowClosed, result, nameof(FlowClosed)));
            return result;
        }

        /// <summary>Cihazdaki geçerli işlemleri Monaryo'ya gönderir ve güncel abone bilgisini döndürür ("Satın alımları geri yükle").</summary>
        public static Task<CustomerInfo> RestorePurchasesAsync() => Client(true).RestorePurchasesAsync(false);

        /// <summary>
        /// Geri yükleme; <paramref name="syncWithAppStore"/> doğruysa iOS'ta önce <c>AppStore.sync()</c> çağrılır. Bu çağrı
        /// kullanıcıdan App Store parolasını isteyebildiği için yalnız kullanıcı "geri yükle" düğmesine bastığında ve beklenen
        /// satın alma görünmüyorsa açın; kullanıcı parola ekranını kapatırsa <c>purchase_cancelled</c> fırlatılır. Android,
        /// Editor, masaüstü ve WebGL'de değer yok sayılır.
        /// </summary>
        public static Task<CustomerInfo> RestorePurchasesAsync(bool syncWithAppStore) => Client(true).RestorePurchasesAsync(syncWithAppStore);

        /// <summary>
        /// Mağaza iletilerini gösterir; uygulama öne geldiğinde çağrılır. Android'de Google Play'in uygulama içi iletilerini
        /// (ör. reddedilen ödemeyi düzeltme çağrısı), iOS'ta <see cref="DeferStoreMessages"/> ile bekletilen App Store
        /// iletilerini (ödeme sorunu, fiyat artışı onayı, win-back) gösterir. Hiçbir zaman hata fırlatmaz; Editor,
        /// masaüstü ve WebGL'de ve yapılandırmadan önce hiçbir şey yapmaz.
        /// </summary>
        public static void ShowInAppMessages() => Client(false)?.ShowInAppMessages();

        /// <summary>
        /// iOS (16+): App Store iletilerini kendiliğinden göstermek yerine <see cref="ShowInAppMessages"/> çağrılana kadar
        /// bekletir. Çağrılmazsa StoreKit iletileri uygulama öne gelince kendisi gösterir; iletinin oyun sırasında açılmasını
        /// önlemek için <c>Configure</c> sonrasında bir kez çağırın. Hiçbir zaman hata fırlatmaz; iOS dışında hiçbir şey yapmaz.
        /// </summary>
        public static void DeferStoreMessages() => Client(false)?.DeferStoreMessages();

        /// <summary>
        /// <see cref="MonaryoConfiguration.OnPurchaseIntent"/> ile gelen, ertelenmiş App Store satın almasını tamamlar (iOS).
        /// Sonuç ve hatalar <see cref="PurchasePackageAsync(Package)"/> ile aynıdır. Niyet artık geçerli değilse (ör. yeniden
        /// yapılandırma ya da başarılı satın almadan sonra) <c>product_not_available</c>; iOS dışında <c>unsupported_platform</c>.
        /// </summary>
        public static Task<PurchaseResult> PurchaseIntentAsync(StorePurchaseIntent intent) => Client(true).PurchaseIntentAsync(intent);

        /// <summary>
        /// Kullanıcı kimliğinden Apple <c>appAccountToken</c> değerini üretir (sözleşme 7.6): SHA-256 özetinin ilk 16 baytından
        /// kurulan, küçük harfli UUID metni. SDK kendi satın almalarında bunu zaten gönderir; gözlemci kipinde kendi StoreKit
        /// kodunuz aynı değeri verirse uygulama dışında tamamlanan satın almalar da doğru aboneye yazılır. Ağ çağrısı yapmaz
        /// ve yapılandırma gerektirmez.
        /// </summary>
        public static string AppAccountToken(string appUserId) => AccountIdentifiers.AppAccountToken(appUserId);

        /// <summary>
        /// Kullanıcı kimliğinden Google Play <c>obfuscatedAccountId</c> değerini üretir (sözleşme 7.6): SHA-256 özetinin
        /// tamamı, 64 küçük onaltılık karakter. Gözlemci kipinde kendi Play Billing kodunuzda
        /// <c>setObfuscatedAccountId</c> için kullanın. Ağ çağrısı yapmaz ve yapılandırma gerektirmez.
        /// </summary>
        public static string ObfuscatedAccountId(string appUserId) => AccountIdentifiers.ObfuscatedAccountId(appUserId);

        /// <summary>
        /// Mağaza işlemlerini kullanıcıya arayüz göstermeden Monaryo ile eşitler (ör. başka bir sistemden geçişte).
        /// iOS ve Android'de geri yüklemeyle aynı işlemleri yapar.
        /// </summary>
        public static Task<CustomerInfo> SyncPurchasesAsync() => Client(true).SyncPurchasesAsync();

        /// <summary>Geçerli kullanıcı kimliği (anonimse <c>$anon:…</c>).</summary>
        public static Task<string> GetAppUserIdAsync() => Client(true).GetAppUserIdAsync();

        /// <summary>Geçerli kimlik anonim mi?</summary>
        public static Task<bool> IsAnonymousAsync() => Client(true).IsAnonymousAsync();

        /// <summary>Anonim kimliği kendi kullanıcı kimliğinize bağlar ya da kullanıcıyı değiştirir.</summary>
        public static Task<LogInResult> LogInAsync(string appUserId) => Client(true).LogInAsync(appUserId);

        /// <summary>Oturumu kapatır ve yeni bir anonim kimliğe geçer.</summary>
        public static Task<CustomerInfo> LogOutAsync() => Client(true).LogOutAsync();

        /// <summary>
        /// Satın alma bağlantısında kimliksiz ödeyen alıcının hakkını geçerli kullanıcıya bağlar (sözleşme 3.16). Kod tek
        /// kullanımlıktır; aynı kullanıcıyla yeniden çağırmak zararsızdır. Kod yoksa istek gönderilmeden
        /// <c>validation_failed</c>; sunucudan <c>redemption_code_invalid</c>, <c>redemption_code_expired</c>,
        /// <c>redemption_code_used</c> ya da <c>rate_limited</c> döner.
        /// </summary>
        /// <param name="codeOrUrl">Alıcının ödeme sonuç sayfasında gördüğü kod ya da o sayfadaki düğmenin uygulamayı açtığı
        /// adres (<c>monaryo_code</c> parametresini taşır). Büyük küçük harf, boşluk ve tire fark etmez.</param>
        public static Task<CustomerInfo> RedeemWebPurchaseAsync(string codeOrUrl) => Client(true).RedeemWebPurchaseAsync(codeOrUrl);

        /// <summary>
        /// Paketin bu cihazda uygulamadan web ödemesiyle satılabileceğini söyler (sözleşme 3.11.7): paketin web ürünü var,
        /// konsolda uygulamadan web ödemesi açık ve mağaza ülkesi seçilen ülkeler arasında. "Web ile satın al" düğmesini
        /// yalnız <c>true</c> iken gösterin.
        /// </summary>
        public static Task<bool> IsWebPurchaseAvailableAsync(Package package) => Client(true).IsWebPurchaseAvailableAsync(package);

        /// <summary>
        /// Paketi mağaza yerine ödeme sağlayıcınızın sayfasında satar; mağaza komisyonu ödenmez (sözleşme 3.11.7). Sayfa
        /// uygulama içinde açılır (iOS'ta Safari görünümü, Android'de Custom Tab); ödeme tamamlanınca güncel
        /// <see cref="CustomerInfo"/> döner. Kullanıcı ödemeden kapatırsa <c>purchase_cancelled</c>; ayar kapalıysa
        /// <c>web_checkout_not_allowed</c>; mağaza ülkesi seçilmemişse <c>web_checkout_country_not_allowed</c>.
        /// <paramref name="couponCode"/> (1.5.0) konsolda tanımlı kupon kodudur; boşluklar kırpılır, boşsa gönderilmez.
        /// Uygulanamayan kupon ödeme sayfasını açmaz ve <c>coupon_…</c> kodlu <see cref="MonaryoException"/> fırlatılır.
        /// </summary>
        public static Task<CustomerInfo> PurchaseOnWebAsync(Package package, string couponCode = null) =>
            Client(true).PurchaseOnWebAsync(package, couponCode);

        /// <summary>
        /// Geçerli kullanıcının sanal para bakiyelerini sunucudan okur (sözleşme 3.10.1). Eski bakiye yanıltıcı olacağından
        /// önbelleğe alınmaz. Satın almadan sonra bakiyeyi yenilemek için satın alma sonucunda ya da
        /// <see cref="CustomerInfoUpdated"/> bildiriminde yeniden çağırın.
        /// </summary>
        public static Task<Wallet> GetWalletAsync() => Client(true).GetWalletAsync();

        /// <summary>Cüzdan hareketlerini yeniden eskiye sayfalar (sözleşme 3.10.3).</summary>
        /// <param name="currency">Verilirse yalnız bu para biriminin hareketleri döner.</param>
        /// <param name="limit">Sayfa boyutu, 1–200; verilmezse sunucu varsayılanı (50).</param>
        /// <param name="cursor">Önceki sayfanın <see cref="WalletTransactionPage.NextCursor"/> değeri.</param>
        public static Task<WalletTransactionPage> GetWalletTransactionsAsync(string currency = null, int? limit = null, string cursor = null) =>
            Client(true).GetWalletTransactionsAsync(currency, limit, cursor);

        /// <summary>
        /// Geçerli kullanıcının cüzdanından harcar (sözleşme 3.10.2). <c>Idempotency-Key</c> çağrı başına bir kez üretilir ve
        /// otomatik yeniden denemelerde aynı kalır. Harcama çevrimdışı kuyruğa alınmaz, yerel bakiye tahmin edilmez. Sonuç
        /// belirsiz kalırsa (ağ hatası, 5xx) aynı girdiyi <see cref="MonaryoException.IdempotencyKey"/> ile, kimlik değişmeden
        /// yeniden gönderin. Hatalar: <c>insufficient_balance</c>, <c>client_spend_disabled</c>, <c>currency_not_found</c>,
        /// <c>idempotency_key_reused</c>; geçersiz girdide istek gönderilmeden <c>validation_failed</c>.
        /// </summary>
        /// <param name="currency">Para biriminin anahtarı.</param>
        /// <param name="amount">1–1.000.000.000.</param>
        /// <param name="reference">Kendi referansınız (ör. ürün kimliği), en çok 120 karakter.</param>
        /// <param name="idempotencyKey">1–200 yazdırılabilir ASCII karakter; verilmezse SDK üretir.</param>
        public static Task<WalletOperation> SpendCurrencyAsync(string currency, long amount, string reference = null, string idempotencyKey = null) =>
            Client(true).SpendCurrencyAsync(currency, amount, reference, idempotencyKey);

        /// <summary>Öznitelikleri yazar; değeri <c>null</c> olan öznitelik silinir.</summary>
        public static Task<SetAttributesResult> SetAttributesAsync(IDictionary<string, string> attributes) => Client(true).SetAttributesAsync(attributes);

        public static Task<SetAttributesResult> SetEmailAsync(string email) => Client(true).SetSingleAttributeAsync("$email", email);

        public static Task<SetAttributesResult> SetDisplayNameAsync(string displayName) => Client(true).SetSingleAttributeAsync("$displayName", displayName);

        public static Task<SetAttributesResult> SetPhoneNumberAsync(string phoneNumber) => Client(true).SetSingleAttributeAsync("$phoneNumber", phoneNumber);

        /// <summary>İtme jetonu: iOS'ta <c>$apnsTokens</c>, Android'de <c>$fcmTokens</c>.</summary>
        public static Task<SetAttributesResult> SetPushTokenAsync(string token) => Client(true).SetPushTokenAsync(token);

        /// <summary>Reklam kimliği: iOS'ta <c>$idfa</c>, Android'de <c>$gpsAdId</c>.</summary>
        public static Task<SetAttributesResult> SetAdvertisingIdAsync(string advertisingId) => Client(true).SetAdvertisingIdAsync(advertisingId);

        /// <summary>App Tracking Transparency izin durumu (yalnız iOS).</summary>
        public static Task<SetAttributesResult> SetAttConsentStatusAsync(AttConsentStatus status) => Client(true).SetAttConsentStatusAsync(status);

        /// <summary>
        /// AdServices jetonunu alıp Monaryo'ya gönderir; sunucu indirmenin Apple Ads kaydını okuyup abonenin <c>$appleAds…</c>
        /// özniteliklerine yazar (sözleşme 3.15). SDK bunu kendiliğinden yapmaz: gizlilik bildiriminize uygun bir anda, kullanıcı
        /// başına bir kez çağırın. ATT izni gerekmez. Sonuç birkaç saniye ile 24 saat arasında oluşur ve uygulamaya dönmez.
        /// iOS oyuncusu dışında <c>unsupported_platform</c>; jeton alınamazsa <c>apple_ads_unavailable</c> (sonra yeniden deneyin).
        /// </summary>
        public static Task<AppleAdsAttributionStatus> CollectAppleAdsAttributionAsync() => Client(true).CollectAppleAdsAttributionAsync();

        private static void Raise<T>(Action<T> handlers, T value, string name)
        {
            if (handlers == null) return;
            foreach (var handler in handlers.GetInvocationList())
            {
                try
                {
                    ((Action<T>)handler)(value);
                }
                catch (Exception error)
                {
                    // Bir dinleyicinin hatası diğerlerini ve SDK'yı durdurmaz.
                    MonaryoLog.Error(name + " dinleyicisi hata fırlattı: " + error);
                }
            }
        }

        /// <summary>Unity katmanı burada iOS/Android/yönetilen platformu seçer (Runtime/Unity/MonaryoPlatformFactory.cs).</summary>
        static partial void CreateUnityPlatform(MonaryoConfiguration configuration, ref IMonaryoPlatform platform);

        private static IMonaryoPlatform CreatePlatform(MonaryoConfiguration configuration)
        {
            var factory = PlatformOverride;
            if (factory != null) return factory(configuration);
            IMonaryoPlatform platform = null;
            CreateUnityPlatform(configuration, ref platform);
            return platform ?? throw new MonaryoException(MonaryoErrorCode.NativeModuleUnavailable,
                "Monaryo: bu çalışma ortamı için platform bulunamadı.");
        }

        private static MonaryoClient Client(bool required)
        {
            MonaryoClient client;
            lock (Gate) client = _client;
            if (client == null && required)
                throw new MonaryoException(MonaryoErrorCode.NotConfigured, "Monaryo: önce Monaryo.Configure çağrılmalıdır.");
            return client;
        }

        /// <summary>Testler için durumu sıfırlar.</summary>
        internal static void ResetForTests()
        {
            lock (Gate)
            {
                _client = null;
                PendingListeners.Clear();
                PlatformOverride = null;
                PaywallClosed = null;
                CustomerCenterClosed = null;
                FlowClosed = null;
            }
            MonaryoLog.Level = LogLevel.Warn;
        }
    }

    /// <summary>
    /// SDK iç günlüğü. Unity'de <c>UnityEngine.Debug</c>'a yönlendirilir. Düzey <see cref="Monaryo.LogLevel"/> ile seçilir;
    /// yerel köprüler aynı değeri yerel SDK'ya iletir, yönetilen C# istemcisi doğrudan bu sınıfı kullanır.
    /// </summary>
    internal static class MonaryoLog
    {
        /// <summary>Yazılacak en ayrıntılı düzey; bundan ayrıntılı iletiler üretilmez.</summary>
        public static volatile LogLevel Level = LogLevel.Warn;

        public static Action<string> ErrorSink = message => Console.Error.WriteLine(message);

        /// <summary>Uyarılar (ör. <c>Informational</c> kipinde başarısız imza doğrulaması). Unity'de <c>Debug.LogWarning</c>.</summary>
        public static Action<string> WarningSink = message => Console.Error.WriteLine(message);

        /// <summary>Bilgi ve hata ayıklama iletileri. Unity'de <c>Debug.Log</c>.</summary>
        public static Action<string> InfoSink = message => Console.Error.WriteLine(message);

        public static void Error(string message)
        {
            if (Level >= LogLevel.Error) ErrorSink?.Invoke("[Monaryo] " + message);
        }

        public static void Warning(string message)
        {
            if (Level >= LogLevel.Warn) WarningSink?.Invoke("[Monaryo] " + message);
        }

        public static void Info(string message)
        {
            if (Level >= LogLevel.Info) InfoSink?.Invoke("[Monaryo] " + message);
        }

        public static void Debug(string message)
        {
            if (Level >= LogLevel.Debug) InfoSink?.Invoke("[Monaryo] " + message);
        }

        /// <summary>Düzeyin köprü değeri (Swift <c>Monaryo.LogLevel</c> ve Kotlin <c>LogLevel.value</c> ile aynı).</summary>
        public static string LevelValue(LogLevel level)
        {
            switch (level)
            {
                case LogLevel.None: return "none";
                case LogLevel.Error: return "error";
                case LogLevel.Info: return "info";
                case LogLevel.Debug: return "debug";
                default: return "warn";
            }
        }
    }
}
