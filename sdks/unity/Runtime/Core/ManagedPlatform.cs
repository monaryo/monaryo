using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace MonaryoSdk
{
    /// <summary>
    /// Mağaza köprüsü olmayan ortamların (Unity Editor, masaüstü, WebGL) C# istemcisi: Monaryo API'sini doğrudan
    /// çağırır (sözleşme bölüm 1–3, 7). Kimlik, 5 dakikalık önbellek, çevrimdışı önbellek dönüşü ve
    /// 429/502/503/504 yeniden denemesi diğer SDK'larla aynıdır.
    ///
    /// Satın alma için uygulama mağazası yoktur: Test Store açıksa satın almalar Monaryo'nun sandbox mağazasına
    /// (<c>POST /sdk/v1/test-store/purchases</c>) yazılır ve haklar gerçek akıştaki gibi açılır; kapalıysa web fiyatı olan
    /// paketler <see cref="CheckoutController"/> ile web ödemesinden (sözleşme 3.11) satın alınır, web fiyatı olmayanlar
    /// <see cref="MonaryoErrorCode.StoreNotAvailable"/> döndürür.
    ///
    /// Bu istemci satın almayı kendi koduyla yaptığı için satın alma denemesi olaylarını da (sözleşme 3.6.1) kendisi gönderir:
    /// Test Store'da <c>store: test</c>, web ödemesinde sağlayıcı (<c>stripe</c>, <c>paddle</c>, <c>iyzico</c>). Olaylar kalıcı
    /// kuyruğa (<see cref="PurchaseAttemptEventQueue"/>) yazılır ve satın almanın sonucunu etkilemeden gönderilir.
    ///
    /// Yanıt imzaları (sözleşme 3.7) <see cref="ResponseVerifier"/> ve saf C# <see cref="Ed25519"/> doğrulamasıyla
    /// denetlenir; masaüstü ve WebGL üretim derlemeleri de bu istemciyi kullandığı için doğrulama Editor'e özgü değildir.
    /// Bu ortamlarda yerel paywall ve Customer Center arayüzü yoktur; sunum çağrıları
    /// <see cref="MonaryoErrorCode.PresentationUnavailable"/> sonucu döndürür.
    ///
    /// Unity'de bütün çağrılar ana iş parçacığından yapılır; <c>await</c> devamları bu yüzden
    /// <c>ConfigureAwait(false)</c> kullanmaz (UnityWebRequest ve PlayerPrefs ana iş parçacığı ister).
    /// </summary>
    internal sealed class ManagedPlatform : IMonaryoPlatform, ICheckoutHost
    {
        public const string DefaultBaseUrl = "https://api.monaryo.com";
        public static readonly TimeSpan RequestTimeout = TimeSpan.FromSeconds(15);
        public static readonly TimeSpan CacheLifetime = TimeSpan.FromMinutes(5);

        /// <summary>Bu süreden eski önbellek kaydında hakların bitiş zamanı cihaz saatiyle denetlenir (sözleşme bölüm 7).</summary>
        public static readonly TimeSpan CachedEntitlementGracePeriod = TimeSpan.FromDays(3);
        private const int MaxAttempts = 3;
        private static readonly TimeSpan RetryBaseDelay = TimeSpan.FromMilliseconds(500);
        private static readonly TimeSpan MaxRetryDelay = TimeSpan.FromSeconds(10);

        internal const string AppUserIdKey = "monaryo.appUserId";
        internal const string CustomerInfoKey = "monaryo.customerInfo";
        internal const string OfferingsKey = "monaryo.offerings";
        internal const string PlacementsKey = "monaryo.offerings.placements";
        /// <summary>Önbelleği tutulan en çok yerleşim; aşılırsa en uzun süredir yenilenmeyen silinir.</summary>
        internal const int MaxPlacements = 20;

        private readonly IHttpTransport _transport;
        private readonly IKeyValueStore _store;
        private readonly string _platformHeader;
        private readonly bool _useTestStore;
        private readonly Func<DateTime> _clock;
        private readonly Func<TimeSpan, Task> _delay;
        private readonly Func<string> _nonceFactory;
        private readonly Action<string> _urlOpener;
        /// <summary>Web ödemesinin yapılmadığı ortamda (ör. tvOS, konsol) <c>null</c>.</summary>
        private readonly CheckoutController _checkouts;
        private readonly IWebBrowser _browser;
        private readonly Random _jitter = new Random();
        private readonly PurchaseAttemptEventQueue _events;
        private ResponseVerifier _verifier;
        private bool _observerMode;
        private bool _flushingEvents;

        private string _apiKey;
        private string _baseUrl;
        private string _appUserId;
        private IDictionary<string, object> _lastOfferings;
        /// <summary>Yerleşimle okunan son teklifler; geçerli listenin yerini almaz, yalnız paketlerin bulunması için tutulur.</summary>
        private readonly Dictionary<string, IDictionary<string, object>> _placementOfferings = new Dictionary<string, IDictionary<string, object>>();
        /// <summary>Bu oturumda geçerli kimlik için yazılan en yeni abone bilgisinin <c>requestedAt</c> değeri.</summary>
        private DateTime? _latestRequestedAt;

        /// <param name="transport">HTTP taşıyıcısı.</param>
        /// <param name="store">Kalıcı depo.</param>
        /// <param name="platformHeader"><c>X-Monaryo-Platform</c> değeri: <c>ios</c>, <c>android</c> ya da <c>web</c>.</param>
        /// <param name="useTestStore">Satın almalar Test Store'a mı yazılsın?</param>
        /// <param name="clock">UTC saat (testlerde sabitlenir).</param>
        /// <param name="delay">Yeniden deneme beklemesi (testlerde anında döner).</param>
        /// <param name="nonceFactory"><c>X-Monaryo-Nonce</c> üreteci (testlerde sabitlenir); varsayılan 16 kriptografik rastgele bayt.</param>
        /// <param name="urlOpener">Teklif kodu ve ödeme adresini sistem tarayıcısında açar (Unity'de <c>Application.OpenURL</c>); yoksa <c>null</c>.</param>
        /// <param name="webCheckout">Bu ortamda web ödemesi yapılabilir mi (WebGL, masaüstü, Editor)?</param>
        /// <param name="browser">WebGL'de sayfanın tarayıcısı; diğer ortamlarda <c>null</c> (sistem tarayıcısı açılır).</param>
        /// <param name="lifetime">Uygulama kapanınca ödeme beklemelerini durdurur.</param>
        public ManagedPlatform(
            IHttpTransport transport,
            IKeyValueStore store,
            string platformHeader,
            bool useTestStore,
            Func<DateTime> clock = null,
            Func<TimeSpan, Task> delay = null,
            Func<string> nonceFactory = null,
            Action<string> urlOpener = null,
            bool webCheckout = false,
            IWebBrowser browser = null,
            CancellationToken lifetime = default)
        {
            _transport = transport ?? throw new ArgumentNullException(nameof(transport));
            _store = store ?? new MemoryKeyValueStore();
            _platformHeader = platformHeader == "ios" || platformHeader == "android" ? platformHeader : "web";
            _useTestStore = useTestStore;
            _clock = clock ?? (() => DateTime.UtcNow);
            _delay = delay ?? Task.Delay;
            _nonceFactory = nonceFactory ?? ResponseSignature.NewNonce;
            _urlOpener = urlOpener;
            _browser = browser;
            _events = new PurchaseAttemptEventQueue(_store);
            if (webCheckout) _checkouts = new CheckoutController(this, _store, _clock, _delay, browser, urlOpener, lifetime);
        }

        public string Name => "managed";

        public string PushTokenAttributeKey =>
            _platformHeader == "ios" ? "$apnsTokens" : _platformHeader == "android" ? "$fcmTokens" : null;

        public string AdvertisingIdAttributeKey =>
            _platformHeader == "ios" ? "$idfa" : _platformHeader == "android" ? "$gpsAdId" : null;

        public bool SupportsAttConsent => _platformHeader == "ios";

        public bool UsesTestStore => _useTestStore;

        public event Action<string> CustomerInfoChanged;

        /// <summary>App Store'dan başlatılan satın alma yalnız iOS köprüsünde vardır; bu istemcide hiç tetiklenmez.</summary>
        public event Action<string> PurchaseIntentReceived
        {
            add { }
            remove { }
        }

        // MARK: - Yapılandırma ve kimlik

        public Task ConfigureAsync(PlatformConfiguration configuration)
        {
            _apiKey = configuration.ApiKey;
            _baseUrl = configuration.BaseUrl ?? DefaultBaseUrl;
            _verifier = configuration.EntitlementVerification == EntitlementVerificationMode.Disabled
                ? null
                : new ResponseVerifier(configuration.EntitlementVerification, configuration.SigningPublicKeys, _store, FetchSigningKeysAsync, _clock);
            var stored = _store.Get(AppUserIdKey);
            var next = configuration.AppUserId;
            if (next == null)
            {
                var storedIsValid = stored != null && (Validation.IsAnonymousId(stored) || IsValidAppUserId(stored));
                next = storedIsValid ? stored : Validation.NewAnonymousId();
            }
            if (next != stored)
            {
                // Başka bir kullanıcıya geçildi: önceki kullanıcının önbelleği kullanılmaz.
                _store.Remove(CustomerInfoKey);
                RemoveOfferings();
            }
            _appUserId = next;
            _lastOfferings = null;
            _placementOfferings.Clear();
            _latestRequestedAt = null;
            _observerMode = configuration.ObserverMode;
            _store.Set(AppUserIdKey, next);
            MonaryoLog.Info("Yönetilen istemci yapılandırıldı (" + (_useTestStore ? "Test Store" : _checkouts != null ? "web ödemesi" : "mağaza yok") + ").");
            // Önceki oturumda gönderilemeyen olaylar aynı kimliklerle yeniden denenir.
            _ = FlushEventsAsync();
            if (_checkouts != null)
            {
                _checkouts.Settings = configuration.Checkout;
                if (!_useTestStore) _ = ResumeInBackgroundAsync();
            }
            return Task.CompletedTask;
        }

        /// <summary>Bu istemcinin günlüğü doğrudan ortak <see cref="MonaryoLog"/> düzeyini kullanır; iletilecek yerel SDK yoktur.</summary>
        public Task SetLogLevelAsync(LogLevel level)
        {
            return Task.CompletedTask;
        }

        public Task<string> GetAppUserIdAsync()
        {
            return Task.FromResult(RequireUser());
        }

        public Task<bool> IsAnonymousAsync()
        {
            return Task.FromResult(RequireUser().StartsWith(Validation.AnonymousPrefix, StringComparison.Ordinal));
        }

        public async Task<string> LogInAsync(string appUserId)
        {
            var current = RequireUser();
            if (current == appUserId)
            {
                var info = await GetCustomerInfoAsync(false);
                return Json.Serialize(new Dictionary<string, object> { { "customerInfo", Json.Parse(info) }, { "created", false } });
            }
            var body = Json.Serialize(new Dictionary<string, object> { { "newAppUserId", appUserId } });
            var result = await SendVerifiedAsync("POST", $"/sdk/v1/subscribers/{Escape(current)}/identify", null, body);
            var response = AsObject(result.Body);
            var subscriber = VerifiedSubscriber(result);
            SwitchUser(appUserId);
            var infoJson = Json.Serialize(subscriber);
            StoreCustomerInfo(subscriber, infoJson);
            var created = response.TryGetValue("created", out var flag) && flag is bool value && value;
            return Json.Serialize(new Dictionary<string, object> { { "customerInfo", subscriber }, { "created", created } });
        }

        public async Task<string> LogOutAsync()
        {
            RequireUser();
            SwitchUser(Validation.NewAnonymousId());
            _checkouts?.Forget();
            return await GetCustomerInfoAsync(true);
        }

        /// <summary>Bu ortamda her satın alma zaten web ödemesidir; Test Store'da web ödemesi yoktur (sözleşme 3.11.7).</summary>
        public async Task<string> PurchasePackageOnWebAsync(string offeringIdentifier, string packageIdentifier, string couponCode)
        {
            if (_useTestStore)
            {
                throw new MonaryoException(MonaryoErrorCode.UnsupportedPlatform, "Monaryo: Test Store web ödemesi açmaz.");
            }
            var options = couponCode == null ? null : new PurchaseOptions { CouponCode = couponCode };
            var result = Json.Parse(await PurchaseOnWebAsync(offeringIdentifier, packageIdentifier, options, CancellationToken.None))
                as IDictionary<string, object>;
            return Json.Serialize(result?["customerInfo"]);
        }

        public Task<bool> IsWebPurchaseAvailableAsync(string offeringIdentifier, string packageIdentifier) =>
            Task.FromResult(!_useTestStore && _checkouts != null);

        /// <summary>Aynı kullanıcı için tekrarı başarılı olduğundan ağ hatasında yinelemek güvenlidir.</summary>
        public async Task<string> RedeemWebPurchaseAsync(string code)
        {
            var appUserId = RequireUser();
            var body = Json.Serialize(new Dictionary<string, object> { { "appUserId", appUserId }, { "code", code } });
            var subscriber = VerifiedSubscriber(await SendVerifiedAsync("POST", "/sdk/v1/web-redemptions", null, body, retryNetworkErrors: true));
            var infoJson = Json.Serialize(subscriber);
            // Yanıt beklenirken kullanıcı değiştiyse eski kullanıcının yanıtı önbelleğe yazılmaz.
            if (appUserId == _appUserId) StoreCustomerInfo(subscriber, infoJson);
            return infoJson;
        }

        // MARK: - Abone bilgisi

        public async Task<string> GetCustomerInfoAsync(bool forceRefresh)
        {
            var appUserId = RequireUser();
            var cached = ReadCache(CustomerInfoKey, appUserId);
            if (!forceRefresh && cached != null && cached.IsFresh(_clock(), CacheLifetime)) return cached.Value;
            try
            {
                var result = await SendVerifiedAsync("GET", $"/sdk/v1/subscribers/{Escape(appUserId)}", null, null);
                var subscriber = VerifiedSubscriber(result);
                var infoJson = Json.Serialize(subscriber);
                // Yanıt beklenirken kullanıcı değiştiyse eski kullanıcının yanıtı önbelleğe yazılmaz.
                if (appUserId != _appUserId) return infoJson;
                // Satın alma tamamlanmadan önce yola çıkan eski yanıt, sonra yazılan güncel hakları ezmemeli.
                if (_latestRequestedAt.HasValue && RequestedAtOf(subscriber) < _latestRequestedAt)
                    return ReadCache(CustomerInfoKey, appUserId)?.Value ?? infoJson;
                StoreCustomerInfo(subscriber, infoJson);
                return infoJson;
            }
            catch (MonaryoException error) when (cached != null && IsTransient(error))
            {
                return WithoutExpiredEntitlements(cached);
            }
        }

        // MARK: - Teklifler ve satın alma

        public async Task<string> GetOfferingsAsync(string placement = null)
        {
            var appUserId = RequireUser();
            IDictionary<string, object> raw;
            var cacheKey = placement == null ? OfferingsKey : PlacementKey(placement);
            var cached = ReadCache(cacheKey, appUserId);
            if (cached != null && cached.IsFresh(_clock(), CacheLifetime))
            {
                raw = AsObject(Json.Parse(cached.Value));
            }
            else
            {
                try
                {
                    var query = "appUserId=" + Uri.EscapeDataString(appUserId);
                    if (placement != null) query += "&placement=" + Uri.EscapeDataString(placement);
                    raw = AsObject(await SendAsync("GET", "/sdk/v1/offerings", query, null));
                    if (appUserId == _appUserId)
                    {
                        WriteCache(cacheKey, appUserId, Json.Serialize(raw));
                        if (placement != null) RememberPlacement(placement);
                    }
                }
                catch (MonaryoException error) when (cached != null && IsTransient(error))
                {
                    raw = AsObject(Json.Parse(cached.Value));
                }
            }
            if (placement == null) _lastOfferings = raw;
            else _placementOfferings[placement] = raw;
            return Json.Serialize(OfferingsForBridge(raw));
        }

        private static string PlacementKey(string placement) => OfferingsKey + ".placement." + placement;

        /// <summary>Teklif önbelleği bulunan yerleşimler, en eskiden en yeniye.</summary>
        private List<string> CachedPlacements()
        {
            try
            {
                return (Json.Parse(_store.Get(PlacementsKey) ?? "[]") as IEnumerable<object>)?.OfType<string>().ToList() ?? new List<string>();
            }
            catch (FormatException)
            {
                // Bozuk dizin yalnız önbelleği etkiler; yeni yazımla düzelir.
                return new List<string>();
            }
        }

        private void RememberPlacement(string placement)
        {
            var placements = CachedPlacements();
            placements.Remove(placement);
            placements.Add(placement);
            while (placements.Count > MaxPlacements)
            {
                _store.Remove(PlacementKey(placements[0]));
                placements.RemoveAt(0);
            }
            _store.Set(PlacementsKey, Json.Serialize(placements));
        }

        private void RemoveOfferings()
        {
            _store.Remove(OfferingsKey);
            foreach (var placement in CachedPlacements()) _store.Remove(PlacementKey(placement));
            _store.Remove(PlacementsKey);
        }

        /// <summary>Paketi bellekteki tekliflerde arar: önce geçerli liste, sonra yerleşim listeleri.</summary>
        private IDictionary<string, object> FindKnownPackage(string offeringIdentifier, string packageIdentifier)
        {
            return FindPackage(_lastOfferings, offeringIdentifier, packageIdentifier) ?? _placementOfferings.Values
                .Select(offerings => FindPackage(offerings, offeringIdentifier, packageIdentifier))
                .FirstOrDefault(package => package != null);
        }

        /// <summary>Test Store'da plan değişimi olağan test satın almasıdır; web ödemesinde plan sağlayıcının sayfasından değiştirilir.</summary>
        public Task<string> ChangeSubscriptionAsync(string offeringIdentifier, string packageIdentifier, string replacementMode, string oldProductId)
        {
            if (_useTestStore) return PurchasePackageAsync(offeringIdentifier, packageIdentifier);
            throw new MonaryoException(MonaryoErrorCode.UnsupportedPlatform,
                "Monaryo: plan değişimi yalnız iOS/Android cihazda yapılabilir; web ödemesinde plan, sağlayıcının abonelik yönetim sayfasından değiştirilir.");
        }

        public Task<string> RecordPurchaseAsync(RecordPurchaseRequest request)
        {
            throw new MonaryoException(MonaryoErrorCode.UnsupportedPlatform,
                "Monaryo: RecordPurchaseAsync yalnız iOS/Android cihazda çalışır; bu ortamdaki ödemeleri Monaryo kendisi kaydeder.");
        }

        public Task<string> RecordAmazonPurchaseAsync(RecordAmazonPurchaseRequest request)
        {
            throw new MonaryoException(MonaryoErrorCode.UnsupportedPlatform,
                "Monaryo: RecordAmazonPurchaseAsync yalnız Android cihazda çalışır.");
        }

        public async Task<string> PurchasePackageAsync(string offeringIdentifier, string packageIdentifier, PurchaseOptions options = null,
            CancellationToken cancellationToken = default)
        {
            if (!_useTestStore) return await PurchaseOnWebAsync(offeringIdentifier, packageIdentifier, options, cancellationToken);
            var appUserId = RequireUser();
            // Teklifler bellekteyse paket beklemeden bulunur.
            var package = FindKnownPackage(offeringIdentifier, packageIdentifier) ??
                          await ReloadPackageAsync(offeringIdentifier, packageIdentifier);
            var productId = package == null ? null : TestStoreProductId(package);
            if (productId == null)
            {
                throw new MonaryoException(MonaryoErrorCode.ProductNotAvailable,
                    $"Monaryo: paket bulunamadı ya da mağaza ürünü tanımlı değil: {offeringIdentifier}/{packageIdentifier}");
            }
            var request = new Dictionary<string, object>
            {
                { "appUserId", appUserId },
                { "productId", productId },
                { "presentedOfferingId", offeringIdentifier },
            };
            var period = PeriodFor(packageIdentifier);
            if (period != null) request["period"] = period;
            string purchase;
            try
            {
                var result = await SendVerifiedAsync("POST", "/sdk/v1/test-store/purchases", null, Json.Serialize(request),
                    Guid.NewGuid().ToString("N", CultureInfo.InvariantCulture));
                var response = AsObject(result.Body);
                var subscriber = VerifiedSubscriber(result);
                if (appUserId == _appUserId) StoreCustomerInfo(subscriber, Json.Serialize(subscriber));
                var transaction = response.TryGetValue("transaction", out var rawTransaction) ? rawTransaction as IDictionary<string, object> : null;
                var transactionId = transaction != null ? JsonValues.OptionalString(transaction, "transactionId") : null;
                purchase = Json.Serialize(new Dictionary<string, object>
                {
                    { "customerInfo", subscriber },
                    { "productIdentifier", productId },
                    { "transactionIdentifier", transactionId ?? string.Empty },
                });
            }
            catch (MonaryoException error)
            {
                // Denemenin sonucu bir kez bildirilir; uygulamanın yakaladığı hata değişmez.
                var outcome = PurchaseAttemptEvents.PurchaseOutcomeOf(error);
                if (outcome != null)
                    ReportAttempt(outcome, appUserId, PurchaseAttemptEvents.TestStore, productId, offeringIdentifier, packageIdentifier, error);
                throw;
            }
            ReportAttempt(PurchaseAttemptEvents.PurchaseCompleted, appUserId, PurchaseAttemptEvents.TestStore, productId, offeringIdentifier,
                packageIdentifier);
            return purchase;
        }

        private async Task<IDictionary<string, object>> ReloadPackageAsync(string offeringIdentifier, string packageIdentifier)
        {
            if (_lastOfferings == null)
            {
                await GetOfferingsAsync();
                var cached = FindPackage(_lastOfferings, offeringIdentifier, packageIdentifier);
                if (cached != null) return cached;
            }
            // Önbellekteki teklifler eskimiş olabilir; bir kez tazelenir.
            _store.Remove(OfferingsKey);
            await GetOfferingsAsync();
            return FindPackage(_lastOfferings, offeringIdentifier, packageIdentifier);
        }

        // MARK: - Web ödemesi (sözleşme 3.11)

        public bool CanReplacePurchase => _checkouts != null && _checkouts.CanReplacePurchase;

        private async Task<string> PurchaseOnWebAsync(string offeringIdentifier, string packageIdentifier, PurchaseOptions options,
            CancellationToken cancellationToken)
        {
            RequireUser();
            if (_checkouts == null)
            {
                throw new MonaryoException(MonaryoErrorCode.StoreNotAvailable,
                    "Monaryo: bu ortamda mağaza yok ve web ödemesi yapılamıyor; iOS/Android cihazda deneyin.");
            }
            var package = FindKnownPackage(offeringIdentifier, packageIdentifier) ??
                          await ReloadPackageAsync(offeringIdentifier, packageIdentifier);
            if (package == null)
            {
                throw new MonaryoException(MonaryoErrorCode.ProductNotAvailable,
                    $"Monaryo: paket bulunamadı: {offeringIdentifier}/{packageIdentifier}");
            }
            var product = WebProducts.FromServerPackage(package);
            if (product == null)
            {
                throw new MonaryoException(MonaryoErrorCode.StoreNotAvailable,
                    "Monaryo: paketin web fiyatı yok. Konsolda bir ödeme sağlayıcısı bağlayıp ürünü eşleyin ya da deneme için Test Store'u " +
                    "kullanın (MonaryoConfiguration.UseTestStore).");
            }
            var outcome = await _checkouts.PurchaseAsync(offeringIdentifier, packageIdentifier, product, options, cancellationToken);
            return Json.Serialize(PurchaseObject(CheckoutController.RequireCompleted(outcome)));
        }

        public async Task<string> ResumeCheckoutAsync()
        {
            RequireUser();
            if (_checkouts == null || _useTestStore) return null;
            var outcome = await _checkouts.ResumeAsync();
            if (outcome == null) return null;
            return Json.Serialize(new Dictionary<string, object>
            {
                { "status", outcome.Status.ToString() },
                { "checkout", outcome.Checkout.ToContractObject() },
                { "purchase", outcome.Status == ResumeCheckoutStatus.Completed ? PurchaseObject(outcome) : null },
            });
        }

        /// <summary>Ödemeden dönüşü ya da yarım kalan oturumu sorar. Hata uygulamayı durdurmaz; <c>ResumeCheckoutAsync</c> çağrılınca yeniden görülür.</summary>
        private async Task ResumeInBackgroundAsync()
        {
            try
            {
                await _checkouts.ResumeAsync();
            }
            catch (MonaryoException error)
            {
                MonaryoLog.Warning("Yarım kalan ödemenin durumu okunamadı (" + error.Code + ").");
            }
        }

        private static Dictionary<string, object> PurchaseObject(CheckoutOutcome outcome)
        {
            return new Dictionary<string, object>
            {
                { "customerInfo", outcome.CustomerInfo },
                { "productIdentifier", outcome.Checkout.ProductId },
                { "transactionIdentifier", outcome.Checkout.TransactionId ?? outcome.Checkout.Id },
            };
        }

        string ICheckoutHost.CurrentAppUserId => RequireUser();

        void ICheckoutHost.ReportCheckout(string type, CheckoutEventInfo info, string appUserId, MonaryoException error)
        {
            ReportAttempt(type, appUserId ?? _appUserId, info?.Store, info?.ProductId, info?.OfferingId, info?.PackageId, error);
        }

        async Task<CheckoutSnapshot> ICheckoutHost.CreateCheckoutAsync(string bodyJson, string idempotencyKey)
        {
            return SnapshotOf(await SendVerifiedAsync("POST", "/sdk/v1/checkouts", null, bodyJson, idempotencyKey, retryNetworkErrors: true));
        }

        async Task<CheckoutSnapshot> ICheckoutHost.GetCheckoutAsync(string checkoutId, string appUserId)
        {
            return SnapshotOf(await SendVerifiedAsync("GET", "/sdk/v1/checkouts/" + Escape(checkoutId), "appUserId=" + Escape(appUserId), null));
        }

        async Task<IDictionary<string, object>> ICheckoutHost.AcceptCheckoutAsync(IDictionary<string, object> subscriber)
        {
            if (JsonValues.OptionalString(subscriber, "appUserId") == _appUserId)
            {
                StoreCustomerInfo(subscriber, Json.Serialize(subscriber));
                return subscriber;
            }
            // Ödeme sürerken kimlik değişti: başka abonenin verisi önbelleğe yazılmaz, geçerli kimliğin hakları okunur.
            return AsObject(Json.Parse(await GetCustomerInfoAsync(true)));
        }

        private static CheckoutSnapshot SnapshotOf(ApiResult result)
        {
            var body = AsObject(result.Body);
            var checkout = ModelParser.ParseCheckout(body.TryGetValue("checkout", out var raw) ? raw : null);
            if (!body.TryGetValue("subscriber", out var subscriber) || subscriber == null) return new CheckoutSnapshot(checkout, null);
            // Bozuk abone yanıtı ödeme kaydı silinmeden ve önbelleğe yazılmadan reddedilir.
            ModelParser.CustomerInfoFromValue(subscriber);
            return new CheckoutSnapshot(checkout, VerifiedSubscriber(result));
        }

        /// <summary>
        /// <paramref name="syncWithAppStore"/> yalnız iOS köprüsünde anlamlıdır; burada yok sayılır. Web ödemesinde geri
        /// yüklemenin mağazası olmadığından olay da gönderilmez.
        /// </summary>
        public Task<string> RestorePurchasesAsync(bool syncWithAppStore = false)
        {
            // Test Store işlemleri sunucudadır; geri yükleme güncel durumu sunucudan okumaktır.
            if (!_useTestStore)
            {
                throw new MonaryoException(MonaryoErrorCode.StoreNotAvailable,
                    "Monaryo: bu ortamda geri yüklenecek mağaza işlemi yok (Test Store kapalı).");
            }
            return RestoreFromTestStoreAsync();
        }

        private async Task<string> RestoreFromTestStoreAsync()
        {
            var appUserId = RequireUser();
            string info;
            try
            {
                info = await GetCustomerInfoAsync(true);
            }
            catch (MonaryoException error)
            {
                ReportAttempt(PurchaseAttemptEvents.RestoreFailed, appUserId, PurchaseAttemptEvents.TestStore, null, null, null, error);
                throw;
            }
            ReportAttempt(PurchaseAttemptEvents.RestoreCompleted, appUserId, PurchaseAttemptEvents.TestStore, null, null, null);
            return info;
        }

        public Task<string> SyncPurchasesAsync()
        {
            return RestorePurchasesAsync();
        }

        /// <summary>Mağaza iletileri yalnız iOS ve Android cihazda vardır.</summary>
        public Task ShowInAppMessagesAsync()
        {
            return Task.CompletedTask;
        }

        /// <summary>App Store iletileri yalnız iOS cihazda vardır.</summary>
        public Task DeferStoreMessagesAsync()
        {
            return Task.CompletedTask;
        }

        public Task<string> PurchaseIntentAsync(string productIdentifier)
        {
            throw new MonaryoException(MonaryoErrorCode.UnsupportedPlatform,
                "Monaryo: App Store'dan başlatılan satın alma yalnız iOS cihazda vardır.");
        }

        // MARK: - Satın alma denemesi olayları (sözleşme 3.6.1)

        /// <summary>
        /// Deneme sonucunu kalıcı kuyruğa yazar ve göndermeyi dener; gönderim beklenmez. Hata fırlatmaz: olay, satın almanın
        /// sonucunu ve uygulamanın yakaladığı hatayı hiçbir zaman değiştirmez. Gözlemci kipinde satın almayı uygulama
        /// yaptığı için olay üretilmez.
        /// </summary>
        private void ReportAttempt(string type, string appUserId, string store, string productId, string offeringId, string packageId,
            MonaryoException error = null)
        {
            if (_observerMode) return;
            try
            {
                var payload = PurchaseAttemptEvents.Create(type, appUserId, _clock(), store, productId, offeringId, packageId, EventLocale(), error);
                if (payload == null)
                {
                    MonaryoLog.Debug(type + " olayı gönderilemez (mağaza ya da ürün bilinmiyor); atlandı.");
                    return;
                }
                _events.Append(payload);
                MonaryoLog.Debug(type + " olayı kuyruğa alındı (" + store + ").");
                _ = FlushEventsAsync();
            }
            catch (Exception failure)
            {
                MonaryoLog.Warning(type + " olayı kaydedilemedi (" + failure.GetType().Name + ").");
            }
        }

        /// <summary>Cihazın yerel ayar etiketi: WebGL'de tarayıcının dili, diğer ortamlarda arayüz kültürü.</summary>
        private string EventLocale()
        {
            return _browser?.Language ?? CultureInfo.CurrentUICulture.Name;
        }

        /// <summary>
        /// Kuyruktaki olayları en çok 50'lik gruplar halinde gönderir (<c>POST /sdk/v1/events</c>). Başarıda olaylar silinir;
        /// kalıcı hatada (429 dışındaki 4xx) grup düşürülür; ağ hatası, 5xx, 429 ve doğrulanamayan imzada olaylar kuyrukta
        /// kalır ve sonraki denemede aynı <c>id</c> ile gönderilir. Hiçbir zaman hata fırlatmaz.
        /// </summary>
        internal async Task FlushEventsAsync()
        {
            if (_flushingEvents || _apiKey == null) return;
            _flushingEvents = true;
            try
            {
                var expired = _events.RemoveExpired(_clock());
                if (expired > 0) MonaryoLog.Debug(expired + " olay süresi dolduğu için gönderilmeden silindi.");
                while (true)
                {
                    var batch = _events.Load().Take(PurchaseAttemptEventQueue.MaxEventsPerRequest).ToList();
                    if (batch.Count == 0) return;
                    var ids = new HashSet<string>(batch.Select(item => JsonValues.OptionalString(item, "id")));
                    try
                    {
                        await SendVerifiedAsync("POST", "/sdk/v1/events", null,
                            Json.Serialize(new Dictionary<string, object> { { "events", batch } }));
                        _events.Remove(ids);
                        MonaryoLog.Debug(batch.Count + " olay gönderildi.");
                    }
                    catch (MonaryoException error) when (IsPermanentEventFailure(error))
                    {
                        // Aynı gövde yeniden gönderilse de kabul edilmez.
                        MonaryoLog.Error("Olaylar kalıcı hatayla reddedildi (" + (error.NativeCode ?? error.Code) + "); " + batch.Count +
                                         " olay düşürüldü.");
                        _events.Remove(ids);
                    }
                    catch (MonaryoException error) when (error.Code == MonaryoErrorCode.UnexpectedResponse && error.Status >= 200 &&
                                                         error.Status < 300)
                    {
                        // Sunucu 2xx döndürdü; olaylar kaydedildi sayılır.
                        _events.Remove(ids);
                    }
                    catch (MonaryoException error)
                    {
                        MonaryoLog.Info("Olaylar gönderilemedi (" + error.Code + "); kuyrukta bekletiliyor.");
                        return;
                    }
                }
            }
            catch (Exception error)
            {
                MonaryoLog.Warning("Olay gönderimi kesildi (" + error.GetType().Name + ").");
            }
            finally
            {
                _flushingEvents = false;
            }
        }

        private static bool IsPermanentEventFailure(MonaryoException error)
        {
            return error.Status >= 400 && error.Status < 500 && error.Status != 429 &&
                   error.Code != MonaryoErrorCode.SignatureVerificationFailed;
        }

        // MARK: - Teklifler (sözleşme 3.8)

        public async Task<string> GetOffersAsync(string productId)
        {
            var appUserId = RequireUser();
            var query = "appUserId=" + Uri.EscapeDataString(appUserId);
            if (!string.IsNullOrEmpty(productId))
            {
                // Google ürün kimliğinde temel plan eki (`:basePlanId`) sunucuya gönderilmez.
                var separator = productId.IndexOf(':');
                query += "&productId=" + Uri.EscapeDataString(separator > 0 ? productId.Substring(0, separator) : productId);
            }
            var response = AsObject(await SendAsync("GET", "/sdk/v1/offers", query, null));
            if (!response.ContainsKey("offers")) response["offers"] = new List<object>();
            return Json.Serialize(response);
        }

        public Task<string> PurchasePackageWithOfferAsync(string offeringIdentifier, string packageIdentifier, string offerJson)
        {
            if (!_useTestStore)
            {
                throw new MonaryoException(MonaryoErrorCode.StoreNotAvailable,
                    "Monaryo: web ödemesi mağaza tekliflerini desteklemez; teklifle satın alma yalnız iOS/Android cihazda yapılabilir.");
            }
            throw new MonaryoException(MonaryoErrorCode.OfferNotSupported, "Monaryo: Test Store teklifle satın almayı desteklemez.");
        }

        /// <summary>
        /// Teklif kodunun kullanım adresini (<c>redemptionUrl</c>; Google'da yoksa <c>https://play.google.com/redeem?code=…</c>)
        /// sistem tarayıcısında açar.
        /// </summary>
        public Task PresentOfferCodeRedemptionAsync(string offerJson)
        {
            var offer = offerJson == null ? null : ModelParser.ParseOffers("{\"offers\":[" + offerJson + "]}").FirstOrDefault();
            if (offer == null)
            {
                throw new MonaryoException(MonaryoErrorCode.PresentationUnavailable,
                    "Monaryo: bu ortamda sistem teklif kodu ekranı yok; kullanılacak teklif kodunu (StoreOffer) verin.");
            }
            if (offer.Kind != StoreOfferKind.OfferCode)
            {
                throw new MonaryoException(MonaryoErrorCode.OfferNotSupported, $"Monaryo: '{offer.RawKind}' teklifi kod kullanımı değildir.");
            }
            var url = offer.RedemptionUrl;
            if (url == null && offer.Store == Store.Google && offer.Code != null)
                url = "https://play.google.com/redeem?code=" + Uri.EscapeDataString(offer.Code);
            if (url == null)
            {
                throw new MonaryoException(MonaryoErrorCode.OfferNotEligible, "Monaryo: teklif kodu ya da kullanım adresi yok (abone uygun değil).");
            }
            if (_urlOpener == null)
            {
                throw new MonaryoException(MonaryoErrorCode.PresentationUnavailable, "Monaryo: bu ortamda adres açılamıyor.");
            }
            _urlOpener(url);
            return Task.CompletedTask;
        }

        // MARK: - Yerel arayüz (bu ortamda yok)

        public Task<string> PresentPaywallAsync(string offeringIdentifier, string placement = null)
        {
            return Task.FromResult(PresentationUnavailableResult(
                "Monaryo: Unity Editor, masaüstü ve WebGL'de yerel paywall yok. Paywall'u Unity arayüzüyle çizin " +
                "(Samples~/Paywall) ya da iOS/Android cihazda deneyin."));
        }

        public Task<string> PresentCustomerCenterAsync(string optionsJson)
        {
            return Task.FromResult(PresentationUnavailableResult(
                "Monaryo: Unity Editor, masaüstü ve WebGL'de yerel Customer Center yok. Abonelik bilgisini " +
                "GetCustomerInfoAsync ile okuyup Unity arayüzüyle gösterin ya da iOS/Android cihazda deneyin."));
        }

        /// <summary>Akışı API'den indirir; önbelleğe alınmaz. Belge sunucunun gönderdiği haliyle taşınır.</summary>
        public async Task<string> GetFlowAsync(string flowId)
        {
            var body = AsObject(await SendAsync("GET", $"/sdk/v1/flows/{Escape(flowId)}", null, null));
            object flow;
            if (body == null || !body.TryGetValue("flow", out flow) || !(flow is IDictionary<string, object>))
                throw new MonaryoException(MonaryoErrorCode.UnexpectedResponse, "Monaryo: akış yanıtında 'flow' nesnesi yok.");
            return Json.Serialize(flow);
        }

        public Task<string> PresentFlowAsync(string flowId, Func<Task<bool>> onRequestNotifications)
        {
            return Task.FromResult(PresentationUnavailableResult(
                "Monaryo: Unity Editor, masaüstü ve WebGL'de yerel karşılama akışı yok. Akışı iOS/Android cihazda " +
                "deneyin ya da bu ortamda kendi ilk ekranınızı gösterin."));
        }

        private static string PresentationUnavailableResult(string message)
        {
            return Json.Serialize(new Dictionary<string, object>
            {
                { "type", "error" },
                { "error", new Dictionary<string, object> { { "code", MonaryoErrorCode.PresentationUnavailable }, { "message", message } } },
            });
        }

        // MARK: - Öznitelikler

        public Task<string> CollectAppleAdsAttributionAsync()
        {
            return Task.FromException<string>(new MonaryoException(MonaryoErrorCode.UnsupportedPlatform,
                "Monaryo: Apple Ads kaynağı yalnız iOS oyuncusunda okunur."));
        }

        public async Task<string> SetAttributesAsync(string attributesJson)
        {
            var appUserId = RequireUser();
            var attributes = AsObject(Json.Parse(attributesJson));
            var body = Json.Serialize(new Dictionary<string, object> { { "attributes", attributes } });
            var response = await SendAsync("POST", $"/sdk/v1/subscribers/{Escape(appUserId)}/attributes", null, body,
                Guid.NewGuid().ToString("N", CultureInfo.InvariantCulture));
            return Json.Serialize(response);
        }

        /// <summary>Bu ortamda yerel paywall çizilmediğinden değerlerin etkisi yoktur.</summary>
        public Task SetPaywallVariablesAsync(string variablesJson)
        {
            return Task.CompletedTask;
        }

        // MARK: - Oyun cüzdanı (sözleşme 3.10)

        public async Task<string> GetWalletAsync()
        {
            return WithVerification(await SendVerifiedAsync("GET", WalletPath(), null, null));
        }

        public async Task<string> GetWalletTransactionsAsync(string currency, int? limit, string cursor)
        {
            var query = new List<string>();
            if (currency != null) query.Add("currency=" + Uri.EscapeDataString(currency));
            if (limit.HasValue) query.Add("limit=" + limit.Value.ToString(CultureInfo.InvariantCulture));
            if (cursor != null) query.Add("cursor=" + Uri.EscapeDataString(cursor));
            return WithVerification(await SendVerifiedAsync("GET", WalletPath() + "/transactions", string.Join("&", query), null));
        }

        public async Task<string> SpendCurrencyAsync(string currency, long amount, string reference, string idempotencyKey)
        {
            var body = new Dictionary<string, object> { { "currency", currency }, { "amount", amount } };
            if (reference != null) body["reference"] = reference;
            return WithVerification(await SendVerifiedAsync("POST", WalletPath() + "/spend", null, Json.Serialize(body), idempotencyKey,
                retryNetworkErrors: true));
        }

        private string WalletPath()
        {
            return $"/sdk/v1/subscribers/{Escape(RequireUser())}/wallet";
        }

        /// <summary>Sunucu gövdesine, yerel köprülerin de yazdığı <c>verification</c> alanını ekler.</summary>
        private static string WithVerification(ApiResult result)
        {
            var body = AsObject(result.Body);
            body["verification"] = ModelParser.VerificationValue(result.Verification);
            return Json.Serialize(body);
        }

        // MARK: - HTTP

        /// <summary>Çözülmüş JSON gövdesi ve imza doğrulama sonucu.</summary>
        private sealed class ApiResult
        {
            public ApiResult(object body, VerificationResult verification)
            {
                Body = body;
                Verification = verification;
            }

            public object Body { get; }
            public VerificationResult Verification { get; }
        }

        private async Task<object> SendAsync(string method, string path, string query, string body, string idempotencyKey = null)
        {
            return (await SendVerifiedAsync(method, path, query, body, idempotencyKey)).Body;
        }

        /// <summary>
        /// İsteği gönderir; 429/502/503/504'te üstel geri çekilmeyle yeniden dener. Doğrulama açıksa her denemede yeni
        /// nonce gönderilir ve son yanıtın imzası doğrulanır; <c>Enforced</c> kipinde güvenilmez yanıt (hata yanıtları
        /// dahil) <see cref="MonaryoErrorCode.SignatureVerificationFailed"/> olur ve önbelleğe hiçbir şey yazılmaz;
        /// yalnız doğrulanamayan 429/5xx, gövdesi okunmadan geçici sunucu hatası olur (sözleşme 3.7.3).
        /// <paramref name="retryNetworkErrors"/> yalnız yinelenmesi güvenli isteklerde (harcama, web satın almasını bağlama) açılır.
        /// </summary>
        private async Task<ApiResult> SendVerifiedAsync(string method, string path, string query, string body, string idempotencyKey = null,
            bool retryNetworkErrors = false)
        {
            var url = _baseUrl + path + (string.IsNullOrEmpty(query) ? string.Empty : "?" + query);
            var verifier = _verifier;
            var signed = verifier != null && verifier.ShouldSign(path);
            // İletiye temel adresin yol öneki dahil, sunucunun gördüğü tam yol girer.
            var pathAndQuery = ResponseSignature.PathAndQuery(url);
            var headers = new Dictionary<string, string>
            {
                { "Authorization", "Bearer " + _apiKey },
                { "Accept", "application/json" },
                { "X-Monaryo-SDK", "unity/" + MonaryoVersion.Value },
                { "X-Monaryo-Platform", _platformHeader },
            };
            if (body != null) headers["Content-Type"] = "application/json";
            if (idempotencyKey != null) headers["Idempotency-Key"] = idempotencyKey;

            for (var attempt = 1; ; attempt++)
            {
                var nonce = signed ? _nonceFactory() : null;
                if (nonce != null) headers[ResponseSignature.HeaderNonce] = nonce;
                var request = new HttpRequestData(method, url, new Dictionary<string, string>(headers), body);
                HttpResponseData response;
                try
                {
                    response = await _transport.SendAsync(request, RequestTimeout);
                }
                catch (Exception error) when (retryNetworkErrors && attempt < MaxAttempts &&
                                              (!(error is MonaryoException known) || known.Code == MonaryoErrorCode.NetworkError))
                {
                    await _delay(RetryDelay(attempt, null));
                    continue;
                }
                catch (MonaryoException)
                {
                    throw;
                }
                catch (Exception error)
                {
                    throw new MonaryoException(MonaryoErrorCode.NetworkError, "Monaryo: ağ hatası, sunucuya ulaşılamadı.", innerException: error);
                }

                if (IsRetryableStatus(response.Status) && attempt < MaxAttempts)
                {
                    await _delay(RetryDelay(attempt, response.RetryAfter));
                    continue;
                }
                var verification = signed
                    ? await verifier.VerifyAsync(method, pathAndQuery, nonce, response)
                    : VerificationResult.NotRequested;
                if (signed && verifier.Mode == EntitlementVerificationMode.Enforced && verification != VerificationResult.Verified)
                {
                    // Aradaki vekil sunucu imzasız 502/503 döndürebilir; gövdesine güvenilmez, yalnız durum kodu taşınır.
                    if (response.Status == 429 || response.Status >= 500) throw ErrorFrom(response, readBody: false);
                    throw new MonaryoException(MonaryoErrorCode.SignatureVerificationFailed,
                        "Monaryo: yanıtın imzası doğrulanamadı; yanıt güvenilmez sayıldı.", response.Status);
                }
                if (response.Status >= 200 && response.Status < 300)
                {
                    try
                    {
                        return new ApiResult(Json.Parse(response.Body ?? string.Empty), verification);
                    }
                    catch (FormatException error)
                    {
                        throw new MonaryoException(MonaryoErrorCode.UnexpectedResponse, "Monaryo: yanıt JSON değil.", response.Status,
                            innerException: error);
                    }
                }
                throw ErrorFrom(response);
            }
        }

        /// <summary>
        /// <c>GET /sdk/v1/keys</c> (kimlik doğrulamasız ve imzasız uç). Ağ ya da sunucu hatasında <c>null</c> döner;
        /// doğrulama bu durumda başarısız sayılır.
        /// </summary>
        private async Task<IList<SigningKey>> FetchSigningKeysAsync()
        {
            var headers = new Dictionary<string, string>
            {
                { "Accept", "application/json" },
                { "X-Monaryo-SDK", "unity/" + MonaryoVersion.Value },
                { "X-Monaryo-Platform", _platformHeader },
            };
            HttpResponseData response;
            try
            {
                response = await _transport.SendAsync(new HttpRequestData("GET", _baseUrl + ResponseSignature.KeysPath, headers, null), RequestTimeout);
            }
            catch (Exception error)
            {
                MonaryoLog.Warning("İmza anahtarları alınamadı (" + error.GetType().Name + ").");
                return null;
            }
            if (response.Status < 200 || response.Status >= 300)
            {
                MonaryoLog.Warning("İmza anahtarları alınamadı (HTTP " + response.Status + ").");
                return null;
            }
            return ResponseSignature.ParseKeys(response.Body);
        }

        private TimeSpan RetryDelay(int attempt, string retryAfter)
        {
            double jitter;
            lock (_jitter) jitter = _jitter.NextDouble();
            var backoff = TimeSpan.FromMilliseconds(RetryBaseDelay.TotalMilliseconds * Math.Pow(2, attempt - 1) +
                                                    jitter * RetryBaseDelay.TotalMilliseconds * 0.25);
            if (retryAfter != null && double.TryParse(retryAfter, NumberStyles.Float, CultureInfo.InvariantCulture, out var seconds) && seconds > 0)
            {
                var requested = TimeSpan.FromSeconds(seconds);
                if (requested > backoff) backoff = requested;
            }
            return backoff > MaxRetryDelay ? MaxRetryDelay : backoff;
        }

        private static bool IsRetryableStatus(int status)
        {
            return status == 429 || status == 502 || status == 503 || status == 504;
        }

        /// <summary>Sözleşmedeki hata gövdesini (<c>{ status, code, title, detail, fields, trace_id }</c>) tek tip hataya çevirir.</summary>
        internal static MonaryoException ErrorFrom(HttpResponseData response, bool readBody = true)
        {
            IDictionary<string, object> body = null;
            try
            {
                if (readBody) body = Json.Parse(response.Body ?? string.Empty) as IDictionary<string, object>;
            }
            catch (FormatException)
            {
                // Gövde JSON değilse yalnız durum kodu kullanılır.
            }
            var rawCode = body != null ? JsonValues.OptionalString(body, "code") : null;
            var code = MonaryoErrorCode.Normalize(rawCode, response.Status);
            var detail = body != null ? JsonValues.OptionalString(body, "detail") : null;
            var title = body != null ? JsonValues.OptionalString(body, "title") : null;
            var fields = new Dictionary<string, string>();
            if (body != null && body.TryGetValue("fields", out var rawFields) && rawFields is IDictionary<string, object> map)
            {
                foreach (var pair in map)
                {
                    if (pair.Value is string text) fields[pair.Key] = text;
                }
            }
            var reason = !string.IsNullOrEmpty(detail) ? detail : !string.IsNullOrEmpty(title) ? title : $"HTTP {response.Status}";
            return new MonaryoException(
                code,
                $"Monaryo: {reason} ({rawCode ?? code})",
                response.Status,
                body != null ? JsonValues.OptionalString(body, "trace_id") : null,
                string.IsNullOrEmpty(detail) ? null : detail,
                fields,
                rawCode);
        }

        /// <summary>Önbelleğe dönülebilecek geçici hata mı (ağ, hız sınırı, 5xx)?</summary>
        internal static bool IsTransient(MonaryoException error)
        {
            return error.Code == MonaryoErrorCode.NetworkError || error.Status == 429 || (error.Status.HasValue && error.Status.Value >= 500);
        }

        // MARK: - Teklif dönüşümü

        /// <summary>
        /// Sunucu teklif yanıtını köprü biçimine çevirir. Test Store açıksa paketler fiyatsız Test Store ürünleriyle,
        /// kapalıysa yalnız web fiyatı olan paketler sağlayıcının fiyatıyla döner (satın alınamayan paketler atlanır,
        /// sözleşme bölüm 7).
        /// </summary>
        private Dictionary<string, object> OfferingsForBridge(IDictionary<string, object> raw)
        {
            var offerings = new List<object>();
            if (raw.TryGetValue("offerings", out var rawList) && rawList is IList<object> list)
            {
                foreach (var item in list.OfType<IDictionary<string, object>>())
                {
                    var identifier = JsonValues.OptionalString(item, "identifier");
                    if (identifier == null) continue;
                    var packages = new List<object>();
                    if (item.TryGetValue("packages", out var rawPackages) && rawPackages is IList<object> packageList)
                    {
                        foreach (var package in packageList.OfType<IDictionary<string, object>>())
                        {
                            var packageId = JsonValues.OptionalString(package, "identifier");
                            var webProduct = _checkouts == null ? null : WebProducts.FromServerPackage(package);
                            var product = _useTestStore ? TestStoreProduct(package, packageId) : WebStoreProduct(webProduct);
                            if (packageId == null || product == null) continue;
                            packages.Add(new Dictionary<string, object>
                            {
                                { "identifier", packageId },
                                { "product", product },
                                { "webProduct", webProduct == null ? null : WebProducts.ToBridgeObject(webProduct) },
                            });
                        }
                    }
                    offerings.Add(new Dictionary<string, object>
                    {
                        { "identifier", identifier },
                        { "description", JsonValues.OptionalString(item, "description") ?? string.Empty },
                        { "metadata", item.TryGetValue("metadata", out var metadata) && metadata is IDictionary<string, object> ? metadata : new Dictionary<string, object>() },
                        { "availablePackages", packages },
                    });
                }
            }
            return new Dictionary<string, object>
            {
                { "currentOfferingId", raw.TryGetValue("currentOfferingId", out var current) ? current as string : null },
                { "offerings", offerings },
            };
        }

        private static Dictionary<string, object> TestStoreProduct(IDictionary<string, object> package, string packageIdentifier)
        {
            var productId = TestStoreProductId(package);
            return productId == null
                ? null
                : ProductObject(productId, 0L, 0L, string.Empty, null, PeriodFor(packageIdentifier), true);
        }

        private Dictionary<string, object> WebStoreProduct(WebProduct web)
        {
            return web == null
                ? null
                : ProductObject(web.ProductId, web.PriceMicros / 1000000d, web.PriceMicros,
                    WebProducts.FormatPrice(web.PriceMicros, web.Currency, WebProducts.CultureFor(_browser?.Language)), web.Currency, web.Period, false);
        }

        /// <summary>Köprü biçimindeki ürün. Sunucu ürün adı göndermediğinden başlık ürün kimliğidir.</summary>
        private static Dictionary<string, object> ProductObject(string productId, object price, long priceMicros, string priceString,
            string currency, string period, bool isTestStoreProduct)
        {
            return new Dictionary<string, object>
            {
                { "identifier", productId },
                { "title", productId },
                { "description", string.Empty },
                { "price", price },
                { "priceString", priceString },
                { "priceMicros", priceMicros },
                { "currencyCode", currency },
                { "subscriptionPeriod", period },
                { "basePlanId", null },
                { "isTestStoreProduct", isTestStoreProduct },
            };
        }

        private static IDictionary<string, object> FindPackage(IDictionary<string, object> raw, string offeringIdentifier, string packageIdentifier)
        {
            if (raw == null || !raw.TryGetValue("offerings", out var rawList) || !(rawList is IList<object> list)) return null;
            var offering = list.OfType<IDictionary<string, object>>().FirstOrDefault(item => JsonValues.OptionalString(item, "identifier") == offeringIdentifier);
            if (offering == null || !offering.TryGetValue("packages", out var rawPackages) || !(rawPackages is IList<object> packages)) return null;
            return packages.OfType<IDictionary<string, object>>().FirstOrDefault(item => JsonValues.OptionalString(item, "identifier") == packageIdentifier);
        }

        /// <summary>
        /// Test Store ürün kimliği: Apple kimliği, yoksa Google kimliğinin <c>productId</c> kısmı. Sunucu Test Store
        /// işlemini aynı kimlikle tanımlı Apple/Google ürününün haklarına bağlar.
        /// </summary>
        internal static string TestStoreProductId(IDictionary<string, object> package)
        {
            if (!package.TryGetValue("platformProductIds", out var rawIds) || !(rawIds is IDictionary<string, object> ids)) return null;
            var apple = JsonValues.OptionalString(ids, "apple");
            if (!string.IsNullOrEmpty(apple)) return apple;
            var google = JsonValues.OptionalString(ids, "google");
            if (string.IsNullOrEmpty(google)) return null;
            var separator = google.IndexOf(':');
            return separator > 0 ? google.Substring(0, separator) : google;
        }

        /// <summary>Hazır paket kimliğinden Test Store abonelik dönemi; ömür boyu ve özel paketlerde <c>null</c> (sunucu varsayılanı).</summary>
        internal static string PeriodFor(string packageIdentifier)
        {
            switch (packageIdentifier)
            {
                case "$annual": return "P1Y";
                case "$six_month": return "P6M";
                case "$three_month": return "P3M";
                case "$two_month": return "P2M";
                case "$monthly": return "P1M";
                case "$weekly": return "P1W";
                default: return null;
            }
        }

        // MARK: - Önbellek ve yardımcılar

        private sealed class CacheEntry
        {
            public string AppUserId;
            public DateTime SavedAt;
            public string Value;

            public bool IsFresh(DateTime now, TimeSpan lifetime)
            {
                var age = now - SavedAt;
                return age >= TimeSpan.Zero && age < lifetime;
            }
        }

        private CacheEntry ReadCache(string key, string appUserId)
        {
            var raw = _store.Get(key);
            if (raw == null) return null;
            try
            {
                var map = AsObject(Json.Parse(raw));
                var owner = JsonValues.OptionalString(map, "appUserId");
                var savedAt = JsonValues.OptionalString(map, "savedAt");
                var value = JsonValues.OptionalString(map, "value");
                if (owner != appUserId || value == null ||
                    !DateTime.TryParse(savedAt, CultureInfo.InvariantCulture, DateTimeStyles.AdjustToUniversal | DateTimeStyles.AssumeUniversal, out var saved))
                    return null;
                return new CacheEntry { AppUserId = owner, SavedAt = DateTime.SpecifyKind(saved, DateTimeKind.Utc), Value = value };
            }
            catch (Exception error) when (error is FormatException || error is MonaryoException)
            {
                // Bozuk önbellek kaydı yok sayılır ve silinir.
                _store.Remove(key);
                return null;
            }
        }

        /// <summary>
        /// Kayıt üç günden eskiyse süresi dolmuş hakları kapatır; aksi halde ağa hiç çıkmayan cihazda bitmiş bir abonelik
        /// süresiz açık kalır.
        /// </summary>
        private string WithoutExpiredEntitlements(CacheEntry entry)
        {
            var now = _clock();
            if (now - entry.SavedAt <= CachedEntitlementGracePeriod) return entry.Value;
            var subscriber = AsObject(Json.Parse(entry.Value));
            if (!subscriber.TryGetValue("entitlements", out var raw) || !(raw is IDictionary<string, object> entitlements)) return entry.Value;
            foreach (var item in entitlements.Values)
            {
                if (item is IDictionary<string, object> entitlement &&
                    DateTime.TryParse(JsonValues.OptionalString(entitlement, "expiresAt"), CultureInfo.InvariantCulture,
                        DateTimeStyles.AdjustToUniversal | DateTimeStyles.AssumeUniversal, out var expiresAt) && expiresAt <= now)
                    entitlement["isActive"] = false;
            }
            return Json.Serialize(subscriber);
        }

        private void WriteCache(string key, string appUserId, string value)
        {
            _store.Set(key, Json.Serialize(new Dictionary<string, object>
            {
                { "appUserId", appUserId },
                { "savedAt", _clock().ToUniversalTime().ToString("o", CultureInfo.InvariantCulture) },
                { "value", value },
            }));
        }

        /// <summary>Geçerli kimliğin yeni abone bilgisini önbelleğe yazar ve bildirir.</summary>
        private void StoreCustomerInfo(IDictionary<string, object> subscriber, string infoJson)
        {
            WriteCache(CustomerInfoKey, _appUserId, infoJson);
            _latestRequestedAt = RequestedAtOf(subscriber) ?? _latestRequestedAt;
            CustomerInfoChanged?.Invoke(infoJson);
        }

        private static DateTime? RequestedAtOf(IDictionary<string, object> subscriber)
        {
            return DateTime.TryParse(JsonValues.OptionalString(subscriber, "requestedAt"), CultureInfo.InvariantCulture,
                DateTimeStyles.AdjustToUniversal | DateTimeStyles.AssumeUniversal, out var date)
                ? date
                : (DateTime?)null;
        }

        private void SwitchUser(string appUserId)
        {
            _appUserId = appUserId;
            _lastOfferings = null;
            _placementOfferings.Clear();
            _latestRequestedAt = null;
            _store.Set(AppUserIdKey, appUserId);
            _store.Remove(CustomerInfoKey);
            RemoveOfferings();
        }

        private string RequireUser()
        {
            return _appUserId ?? throw new MonaryoException(MonaryoErrorCode.NotConfigured, "Monaryo: önce Monaryo.Configure çağrılmalıdır.");
        }

        private static bool IsValidAppUserId(string appUserId)
        {
            try
            {
                Validation.AppUserId(appUserId);
                return true;
            }
            catch (MonaryoException)
            {
                return false;
            }
        }

        /// <summary>Yanıttaki aboneyi imza doğrulama sonucuyla (<c>verification</c>) birlikte döndürür; önbelleğe bu biçim yazılır.</summary>
        private static IDictionary<string, object> VerifiedSubscriber(ApiResult result)
        {
            var subscriber = SubscriberOf(AsObject(result.Body));
            subscriber["verification"] = ModelParser.VerificationValue(result.Verification);
            return subscriber;
        }

        private static IDictionary<string, object> SubscriberOf(IDictionary<string, object> response)
        {
            return response.TryGetValue("subscriber", out var subscriber) && subscriber is IDictionary<string, object> map
                ? map
                : throw new MonaryoException(MonaryoErrorCode.UnexpectedResponse, "Monaryo: yanıtta 'subscriber' alanı yok.");
        }

        private static IDictionary<string, object> AsObject(object value)
        {
            return value as IDictionary<string, object>
                   ?? throw new MonaryoException(MonaryoErrorCode.UnexpectedResponse, "Monaryo: JSON nesnesi bekleniyordu.");
        }

        private static string Escape(string value)
        {
            return Uri.EscapeDataString(value);
        }
    }
}
