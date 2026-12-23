using System;
using System.Collections.Generic;
using System.Globalization;
using System.Threading;
using System.Threading.Tasks;

namespace MonaryoSdk
{
    /// <summary>
    /// Platformdan bağımsız SDK çekirdeği: doğrulama, yapılandırma sırası, satın alma kilidi, önbellekteki
    /// <see cref="CustomerInfo"/> ve tekilleştirilmiş dinleyici bildirimleri. <see cref="Monaryo"/> statik
    /// cephesi tek bir örnek kullanır; testler doğrudan örnek oluşturur.
    /// </summary>
    internal sealed class MonaryoClient
    {
        private readonly IMonaryoPlatform _platform;
        private readonly SynchronizationContext _context;
        private readonly object _gate = new object();
        private readonly List<Action<CustomerInfo>> _listeners = new List<Action<CustomerInfo>>();
        private Task _configureTask;
        private CustomerInfo _cachedCustomerInfo;
        private object _activePurchase;
        private bool _flowOpen;
        private Action<StorePurchaseIntent> _onPurchaseIntent;

        /// <param name="platform">Mağaza/çalışma ortamı uygulaması.</param>
        /// <param name="context">Dinleyicilerin çağrılacağı bağlam (Unity'de ana iş parçacığı). <c>null</c> ise olay iş parçacığında çağrılır.</param>
        public MonaryoClient(IMonaryoPlatform platform, SynchronizationContext context)
        {
            _platform = platform ?? throw new ArgumentNullException(nameof(platform));
            _context = context;
            _platform.CustomerInfoChanged += OnPlatformCustomerInfo;
            _platform.PurchaseIntentReceived += OnPlatformPurchaseIntent;
        }

        public string PlatformName => _platform.Name;

        public bool IsConfigured
        {
            get
            {
                lock (_gate) return _configureTask != null;
            }
        }

        /// <summary>Son bilinen abone bilgisi; henüz alınmadıysa <c>null</c>.</summary>
        public CustomerInfo CachedCustomerInfo
        {
            get
            {
                lock (_gate) return _cachedCustomerInfo;
            }
        }

        /// <summary>
        /// Yeniden yapılandırmada eski örneği platform olaylarından ayırır; aynı yerel köprü yeni örnekle paylaşıldığında
        /// dinleyiciler iki kez bildirim almaz.
        /// </summary>
        public void Detach()
        {
            _platform.CustomerInfoChanged -= OnPlatformCustomerInfo;
            _platform.PurchaseIntentReceived -= OnPlatformPurchaseIntent;
            lock (_gate)
            {
                _listeners.Clear();
                _onPurchaseIntent = null;
            }
        }

        // MARK: - Yapılandırma

        /// <summary>
        /// Yapılandırmayı doğrular ve platformu başlatır. Doğrulama hataları hemen fırlatılır; platformun
        /// başlatılması arka planda sürer ve sonraki her çağrı onun bitmesini bekler.
        /// </summary>
        public Task Configure(MonaryoConfiguration configuration)
        {
            if (configuration == null) throw new MonaryoException(MonaryoErrorCode.ConfigurationError, "Monaryo: yapılandırma zorunludur.");
            if (configuration.ObserverMode && configuration.UseTestStore == true)
                throw new MonaryoException(MonaryoErrorCode.ConfigurationError, "Monaryo: ObserverMode ve UseTestStore birlikte kullanılamaz.");
            var request = new PlatformConfiguration(
                Validation.ApiKey(configuration.ApiKey),
                configuration.AppUserId == null ? null : Validation.AppUserId(configuration.AppUserId),
                Validation.BaseUrl(configuration.BaseUrl),
                Validation.ProductIds(configuration.AndroidConsumableProductIds),
                configuration.EntitlementVerification,
                Validation.SigningPublicKeys(configuration.SigningPublicKeys),
                configuration.UseTestStore == true,
                new CheckoutSettings
                {
                    Mode = configuration.CheckoutMode,
                    SuccessUrl = configuration.SuccessUrl,
                    CancelUrl = configuration.CancelUrl,
                },
                configuration.ObserverMode,
                configuration.AndroidStore,
                MonaryoLog.Level,
                configuration.OnPurchaseIntent != null,
                configuration.OfflinePurchaseAccess);
            Task task;
            lock (_gate)
            {
                _cachedCustomerInfo = null;
                _onPurchaseIntent = configuration.OnPurchaseIntent;
                task = _platform.ConfigureAsync(request);
                _configureTask = task;
            }
            return task;
        }

        // MARK: - Abone bilgisi

        public async Task<CustomerInfo> GetCustomerInfoAsync(bool forceRefresh)
        {
            await ReadyAsync();
            return Remember(ModelParser.ParseCustomerInfo(await Guard(_platform.GetCustomerInfoAsync(forceRefresh))));
        }

        /// <summary>Dinleyiciyi ekler. Bilinen bir abone bilgisi varsa ilk bildirim hemen (bağlam üzerinden) yapılır.</summary>
        public void AddCustomerInfoListener(Action<CustomerInfo> listener)
        {
            if (listener == null) return;
            CustomerInfo snapshot;
            lock (_gate)
            {
                if (_listeners.Contains(listener)) return;
                _listeners.Add(listener);
                snapshot = _cachedCustomerInfo;
            }
            if (snapshot != null) Dispatch(() => Notify(listener, snapshot));
        }

        public void RemoveCustomerInfoListener(Action<CustomerInfo> listener)
        {
            lock (_gate) _listeners.Remove(listener);
        }

        // MARK: - Teklifler ve satın alma

        public async Task<Offerings> GetOfferingsAsync(string placement = null)
        {
            Validation.Placement(placement);
            await ReadyAsync();
            return ModelParser.ParseOfferings(await Guard(_platform.GetOfferingsAsync(placement)));
        }

        public Task<PurchaseResult> ChangeSubscriptionAsync(Package package, SubscriptionReplacementMode replacementMode, string oldProductId)
        {
            return PurchaseAsync(package, default, () => _platform.ChangeSubscriptionAsync(
                package.OfferingIdentifier, package.Identifier, ReplacementModeValue(replacementMode), oldProductId));
        }

        /// <summary>Değişim kipinin köprü değeri (Kotlin <c>SubscriptionReplacementMode.value</c> ile aynı).</summary>
        internal static string ReplacementModeValue(SubscriptionReplacementMode mode)
        {
            switch (mode)
            {
                case SubscriptionReplacementMode.WithTimeProration: return "with_time_proration";
                case SubscriptionReplacementMode.ChargeProratedPrice: return "charge_prorated_price";
                case SubscriptionReplacementMode.WithoutProration: return "without_proration";
                case SubscriptionReplacementMode.ChargeFullPrice: return "charge_full_price";
                case SubscriptionReplacementMode.Deferred: return "deferred";
                default: return "automatic";
            }
        }

        public async Task<CustomerInfo> RecordPurchaseAsync(RecordPurchaseRequest request)
        {
            Validation.RecordPurchase(request, _platform.Name);
            await ReadyAsync();
            return Remember(ModelParser.ParseCustomerInfo(await Guard(_platform.RecordPurchaseAsync(request))));
        }

        public async Task<CustomerInfo> RecordAmazonPurchaseAsync(RecordAmazonPurchaseRequest request)
        {
            if (_platform.Name != "android")
                throw new MonaryoException(MonaryoErrorCode.UnsupportedPlatform,
                    "Monaryo: RecordAmazonPurchaseAsync yalnız Android'de kullanılır; Amazon Appstore başka platformda yoktur.");
            Validation.RecordAmazonPurchase(request);
            await ReadyAsync();
            return Remember(ModelParser.ParseCustomerInfo(await Guard(_platform.RecordAmazonPurchaseAsync(request))));
        }

        public Task<PurchaseResult> PurchasePackageAsync(Package package, PurchaseOptions options = null, CancellationToken cancellationToken = default)
        {
            return PurchaseAsync(package, cancellationToken,
                () => _platform.PurchasePackageAsync(package.OfferingIdentifier, package.Identifier, options, cancellationToken));
        }

        public Task<PurchaseResult> PurchasePackageAsync(Package package, StoreOffer offer)
        {
            if (offer == null) return PurchasePackageAsync(package);
            return PurchaseAsync(package, default, () => _platform.PurchasePackageWithOfferAsync(
                package.OfferingIdentifier, package.Identifier, Json.Serialize(offer.ToContractObject())));
        }

        /// <summary>
        /// Satın almayı tek tek yürütür. Yapılandırma bittiyse <paramref name="purchase"/> beklemeden çalışır; WebGL'de ödeme
        /// penceresi bu sayede kullanıcı hareketine en yakın anda açılır.
        /// </summary>
        private async Task<PurchaseResult> PurchaseAsync(Package package, CancellationToken cancellationToken, Func<Task<string>> purchase)
        {
            if (package == null) throw new MonaryoException(MonaryoErrorCode.ProductNotAvailable, "Monaryo: paket zorunludur.");
            return await RunPurchaseAsync(cancellationToken, purchase);
        }

        /// <summary>
        /// <see cref="MonaryoConfiguration.OnPurchaseIntent"/> ile bildirilen, yerel tarafta ertelenmiş App Store satın almasını
        /// tamamlar. Paketli satın almalarla aynı kilidi kullanır: aynı anda yalnız bir satın alma yürür.
        /// </summary>
        public async Task<PurchaseResult> PurchaseIntentAsync(StorePurchaseIntent intent)
        {
            if (intent == null) throw new MonaryoException(MonaryoErrorCode.ProductNotAvailable, "Monaryo: satın alma niyeti zorunludur.");
            if (_platform.Name != "ios") return await Unsupported<PurchaseResult>("App Store'dan başlatılan satın alma (yalnız iOS)");
            return await RunPurchaseAsync(default, () => _platform.PurchaseIntentAsync(intent.ProductIdentifier));
        }

        private async Task<PurchaseResult> RunPurchaseAsync(CancellationToken cancellationToken, Func<Task<string>> purchase)
        {
            await ReadyAsync();
            if (cancellationToken.IsCancellationRequested)
            {
                throw new MonaryoException(MonaryoErrorCode.PurchaseCancelled, "Monaryo: satın alma başlamadan iptal edildi.", detail: "aborted")
                {
                    FailureReason = PurchaseFailureReason.Cancelled,
                };
            }
            var current = new object();
            lock (_gate)
            {
                if (_activePurchase != null && !_platform.CanReplacePurchase)
                    throw new MonaryoException(MonaryoErrorCode.PurchaseInProgress, "Monaryo: başka bir satın alma sürüyor.");
                _activePurchase = current;
            }
            try
            {
                var result = ModelParser.ParsePurchaseResult(await Guard(purchase()));
                Remember(result.CustomerInfo);
                return result;
            }
            finally
            {
                lock (_gate)
                {
                    if (_activePurchase == current) _activePurchase = null;
                }
            }
        }

        /// <summary>Web ödemesinden dönüşün sonucu; oturum yoksa ve web ödemesi yapmayan platformda <c>null</c>.</summary>
        public async Task<ResumeCheckoutResult> ResumeCheckoutAsync()
        {
            await ReadyAsync();
            return ModelParser.ParseResumeCheckoutResult(await Guard(_platform.ResumeCheckoutAsync()));
        }

        public async Task<IReadOnlyList<StoreOffer>> GetOffersAsync(string productId)
        {
            await ReadyAsync();
            return ModelParser.ParseOffers(await Guard(_platform.GetOffersAsync(string.IsNullOrWhiteSpace(productId) ? null : productId.Trim())));
        }

        public async Task PresentOfferCodeRedemptionAsync(StoreOffer offer)
        {
            await ReadyAsync();
            await Guard(_platform.PresentOfferCodeRedemptionAsync(offer == null ? null : Json.Serialize(offer.ToContractObject())));
        }

        // MARK: - Yerel paywall ve Customer Center

        /// <summary>Boş (null) değerler gönderilmez; ad biçimini ve uzunluğu yerel SDK denetler.</summary>
        public async Task SetPaywallVariablesAsync(IDictionary<string, string> variables)
        {
            if (variables == null)
                throw new MonaryoException(MonaryoErrorCode.ValidationFailed, "Monaryo: paywall değişkenleri sözlüğü zorunludur.");
            var values = new Dictionary<string, string>();
            foreach (var pair in variables)
                if (pair.Value != null) values[pair.Key] = pair.Value;
            var json = Json.Serialize(values);
            await ReadyAsync();
            await Guard(_platform.SetPaywallVariablesAsync(json));
        }

        /// <summary>
        /// Paywall'u gösterir ve kapandığında sonucu döndürür. Sunum hataları fırlatılmaz, <see cref="PaywallResultType.Error"/>
        /// sonucu olur (yalnız yapılandırma eksikliği fırlatılır). Satın alma ve geri yüklemede önbellek ve dinleyiciler güncellenir.
        /// </summary>
        public async Task<PaywallResult> PresentPaywallAsync(string offeringIdentifier, string placement = null)
        {
            Validation.Placement(placement);
            await ReadyAsync();
            PaywallResult result;
            try
            {
                result = ModelParser.ParsePaywallResult(await Guard(_platform.PresentPaywallAsync(
                    string.IsNullOrWhiteSpace(offeringIdentifier) ? null : offeringIdentifier.Trim(), placement)));
            }
            catch (MonaryoException error)
            {
                result = new PaywallResult(PaywallResultType.Error, null, error);
            }
            if (result.CustomerInfo != null) Remember(result.CustomerInfo);
            return result;
        }

        /// <summary>Customer Center'ı gösterir ve kapandığında sonucu döndürür; sunum hataları <see cref="CustomerCenterResultType.Error"/> olur.</summary>
        public async Task<CustomerCenterResult> PresentCustomerCenterAsync(CustomerCenterOptions options)
        {
            await ReadyAsync();
            CustomerCenterResult result;
            try
            {
                var json = Json.Serialize((options ?? new CustomerCenterOptions()).ToBridgeObject());
                result = ModelParser.ParseCustomerCenterResult(await Guard(_platform.PresentCustomerCenterAsync(json)));
            }
            catch (MonaryoException error)
            {
                result = new CustomerCenterResult(CustomerCenterResultType.Error, null, error);
            }
            if (result.CustomerInfo != null) Remember(result.CustomerInfo);
            return result;
        }

        // MARK: - Karşılama akışı (sözleşme 7.4)

        /// <summary>Yayındaki akışı indirir; önbelleğe alınmaz (sözleşme 3.13.1). Hatalar istisna olarak fırlatılır.</summary>
        public async Task<MonaryoFlow> GetFlowAsync(string flowId)
        {
            Validation.FlowId(flowId);
            await ReadyAsync();
            return ModelParser.ParseFlow(await Guard(_platform.GetFlowAsync(flowId)));
        }

        /// <summary>
        /// Akışı gösterir ve kapandığında sonucu döndürür. İndirme ve gösterim hataları fırlatılmaz,
        /// <see cref="FlowResultType.Error"/> sonucu olur (yalnız geçersiz kimlik ve yapılandırma eksikliği fırlatılır).
        /// Yanıtlar sunucuda <c>flow_answer</c> olaylarından abone özniteliklerine yazılır; ayrıca öznitelik gönderilmez.
        /// </summary>
        public async Task<FlowResult> PresentFlowAsync(string flowId, FlowOptions options)
        {
            Validation.FlowId(flowId);
            await ReadyAsync();
            lock (_gate)
            {
                if (_flowOpen)
                {
                    return new FlowResult(FlowResultType.Error, null, null,
                        new MonaryoException(MonaryoErrorCode.PresentationUnavailable, "Monaryo: başka bir akış zaten açık."));
                }
                _flowOpen = true;
            }
            try
            {
                var callback = options?.OnRequestNotifications;
                Func<Task<bool>> onRequestNotifications = null;
                if (callback != null) onRequestNotifications = () => AskNotifications(callback);
                return ModelParser.ParseFlowResult(await Guard(_platform.PresentFlowAsync(flowId, onRequestNotifications)));
            }
            catch (MonaryoException error)
            {
                return new FlowResult(FlowResultType.Error, null, null, error);
            }
            finally
            {
                lock (_gate) _flowOpen = false;
            }
        }

        /// <summary>Uygulamanın izin geri çağrısını yapılandırma anındaki bağlamda (Unity ana iş parçacığı) çalıştırır.</summary>
        private Task<bool> AskNotifications(Func<Task<bool>> callback)
        {
            var completion = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
            Dispatch(() => _ = AnswerNotificationsAsync(callback, completion));
            return completion.Task;
        }

        private static async Task AnswerNotificationsAsync(Func<Task<bool>> callback, TaskCompletionSource<bool> completion)
        {
            try
            {
                completion.TrySetResult(await callback());
            }
            catch (Exception error)
            {
                // İzin sorulamadıysa akış izin verilmemiş sayarak sürer; hata uygulama günlüğünde görünür.
                MonaryoLog.Error("OnRequestNotifications hata fırlattı: " + error);
                completion.TrySetResult(false);
            }
        }

        public async Task<CustomerInfo> RestorePurchasesAsync(bool syncWithAppStore = false)
        {
            await ReadyAsync();
            return Remember(ModelParser.ParseCustomerInfo(await Guard(_platform.RestorePurchasesAsync(syncWithAppStore))));
        }

        public async Task<CustomerInfo> SyncPurchasesAsync()
        {
            await ReadyAsync();
            return Remember(ModelParser.ParseCustomerInfo(await Guard(_platform.SyncPurchasesAsync())));
        }

        // MARK: - Uygulama içi iletiler ve günlük

        /// <summary>Mağaza iletilerini gösterir. Sonuç beklenmez ve hiçbir hata çağırana ulaşmaz.</summary>
        public void ShowInAppMessages()
        {
            _ = Quietly(() => _platform.ShowInAppMessagesAsync(), "Uygulama içi iletiler gösterilemedi");
        }

        /// <summary>iOS'ta App Store iletilerini bekletir. Sonuç beklenmez ve hiçbir hata çağırana ulaşmaz.</summary>
        public void DeferStoreMessages()
        {
            _ = Quietly(() => _platform.DeferStoreMessagesAsync(), "App Store iletileri bekletilemedi");
        }

        /// <summary>Günlük düzeyi değişikliğini yapılandırma bittikten sonra platforma iletir; yapılandırılmadıysa bir şey yapmaz.</summary>
        public void ForwardLogLevel(LogLevel level)
        {
            if (!IsConfigured) return;
            _ = Quietly(() => _platform.SetLogLevelAsync(level), "Günlük düzeyi yerel SDK'ya iletilemedi");
        }

        /// <summary>Sonucu uygulamayı ilgilendirmeyen platform çağrısını yürütür; hata yalnız günlüğe yazılır.</summary>
        private async Task Quietly(Func<Task> operation, string failure)
        {
            try
            {
                await ReadyAsync();
                await operation();
            }
            catch (Exception error)
            {
                MonaryoLog.Warning(failure + " (" + ((error as MonaryoException)?.Code ?? error.GetType().Name) + ").");
            }
        }

        // MARK: - Kimlik

        public async Task<string> GetAppUserIdAsync()
        {
            await ReadyAsync();
            return await Guard(_platform.GetAppUserIdAsync());
        }

        public async Task<bool> IsAnonymousAsync()
        {
            await ReadyAsync();
            return await Guard(_platform.IsAnonymousAsync());
        }

        public async Task<LogInResult> LogInAsync(string appUserId)
        {
            Validation.AppUserId(appUserId);
            await ReadyAsync();
            var result = ModelParser.ParseLogInResult(await Guard(_platform.LogInAsync(appUserId)));
            Remember(result.CustomerInfo);
            return result;
        }

        public async Task<CustomerInfo> LogOutAsync()
        {
            await ReadyAsync();
            return Remember(ModelParser.ParseCustomerInfo(await Guard(_platform.LogOutAsync())));
        }

        public async Task<CustomerInfo> RedeemWebPurchaseAsync(string codeOrUrl)
        {
            var code = Validation.WebRedemptionCode(codeOrUrl);
            await ReadyAsync();
            return Remember(ModelParser.ParseCustomerInfo(await Guard(_platform.RedeemWebPurchaseAsync(code))));
        }

        // MARK: - Uygulamadan web ödemesi (sözleşme 3.11.7)

        public async Task<bool> IsWebPurchaseAvailableAsync(Package package)
        {
            if (package == null) throw new ArgumentNullException(nameof(package));
            await ReadyAsync();
            return await Guard(_platform.IsWebPurchaseAvailableAsync(package.OfferingIdentifier, package.Identifier));
        }

        public async Task<CustomerInfo> PurchaseOnWebAsync(Package package, string couponCode = null)
        {
            if (package == null) throw new ArgumentNullException(nameof(package));
            await ReadyAsync();
            return Remember(ModelParser.ParseCustomerInfo(
                await Guard(_platform.PurchasePackageOnWebAsync(package.OfferingIdentifier, package.Identifier, couponCode))));
        }

        // MARK: - Oyun cüzdanı (sözleşme 3.10)

        public async Task<Wallet> GetWalletAsync()
        {
            await ReadyAsync();
            return ModelParser.ParseWallet(await Guard(_platform.GetWalletAsync()));
        }

        public async Task<WalletTransactionPage> GetWalletTransactionsAsync(string currency, int? limit, string cursor)
        {
            Validation.WalletPage(currency, limit, cursor);
            await ReadyAsync();
            return ModelParser.ParseWalletPage(await Guard(_platform.GetWalletTransactionsAsync(currency, limit, cursor)));
        }

        /// <summary>Anahtar burada bir kez üretilir ve hataya eklenir; platform bütün denemelerde aynısını gönderir.</summary>
        public async Task<WalletOperation> SpendCurrencyAsync(string currency, long amount, string reference, string idempotencyKey)
        {
            var key = idempotencyKey ?? Guid.NewGuid().ToString("D", CultureInfo.InvariantCulture);
            Validation.Spend(currency, amount, key);
            await ReadyAsync();
            try
            {
                return ModelParser.ParseWalletOperation(await Guard(_platform.SpendCurrencyAsync(currency, amount, reference, key)));
            }
            catch (MonaryoException error)
            {
                error.IdempotencyKey = key;
                throw;
            }
        }

        // MARK: - Öznitelikler

        public async Task<SetAttributesResult> SetAttributesAsync(IDictionary<string, string> attributes)
        {
            var validated = Validation.Attributes(attributes);
            await ReadyAsync();
            var json = Json.Serialize(validated);
            return ModelParser.ParseSetAttributesResult(await Guard(_platform.SetAttributesAsync(json)));
        }

        public Task<SetAttributesResult> SetSingleAttributeAsync(string key, string value)
        {
            return SetAttributesAsync(new Dictionary<string, string> { { key, value } });
        }

        public Task<SetAttributesResult> SetPushTokenAsync(string token)
        {
            var key = _platform.PushTokenAttributeKey;
            if (key == null) return Unsupported<SetAttributesResult>("itme jetonu");
            return SetSingleAttributeAsync(key, token);
        }

        public Task<SetAttributesResult> SetAdvertisingIdAsync(string advertisingId)
        {
            var key = _platform.AdvertisingIdAttributeKey;
            if (key == null) return Unsupported<SetAttributesResult>("reklam kimliği");
            return SetSingleAttributeAsync(key, advertisingId);
        }

        public Task<SetAttributesResult> SetAttConsentStatusAsync(AttConsentStatus status)
        {
            if (!_platform.SupportsAttConsent) return Unsupported<SetAttributesResult>("ATT izin durumu (yalnız iOS)");
            return SetSingleAttributeAsync("$attConsentStatus", AttValue(status));
        }

        public async Task<AppleAdsAttributionStatus> CollectAppleAdsAttributionAsync()
        {
            // ATT gibi AdServices de yalnız iOS oyuncusundadır.
            if (!_platform.SupportsAttConsent) return await Unsupported<AppleAdsAttributionStatus>("Apple Ads kaynağı (yalnız iOS)");
            await ReadyAsync();
            return ModelParser.ParseAppleAdsStatus(await Guard(_platform.CollectAppleAdsAttributionAsync()));
        }

        internal static string AttValue(AttConsentStatus status)
        {
            switch (status)
            {
                case AttConsentStatus.Restricted: return "restricted";
                case AttConsentStatus.Denied: return "denied";
                case AttConsentStatus.Authorized: return "authorized";
                default: return "notDetermined";
            }
        }

        // MARK: - İç işleyiş

        private Task ReadyAsync()
        {
            Task task;
            lock (_gate) task = _configureTask;
            if (task == null)
                throw new MonaryoException(MonaryoErrorCode.NotConfigured, "Monaryo: önce Monaryo.Configure çağrılmalıdır.");
            return Guard(task);
        }

        private Task<T> Unsupported<T>(string what)
        {
            var source = new TaskCompletionSource<T>();
            source.SetException(new MonaryoException(MonaryoErrorCode.UnsupportedPlatform,
                $"Monaryo: {what} bu platformda ({_platform.Name}) desteklenmiyor."));
            return source.Task;
        }

        /// <summary>Platformdan gelen beklenmeyen hataları tek tip <see cref="MonaryoException"/>'a çevirir.</summary>
        private static async Task Guard(Task task)
        {
            try
            {
                await task;
            }
            catch (MonaryoException)
            {
                throw;
            }
            catch (OperationCanceledException error)
            {
                throw new MonaryoException(MonaryoErrorCode.UnknownError, "Monaryo: işlem iptal edildi.", innerException: error);
            }
            catch (Exception error)
            {
                throw new MonaryoException(MonaryoErrorCode.UnknownError, "Monaryo: beklenmeyen hata: " + error.Message, innerException: error);
            }
        }

        private static async Task<T> Guard<T>(Task<T> task)
        {
            await Guard((Task)task);
            return task.Result;
        }

        private CustomerInfo Remember(CustomerInfo info)
        {
            Publish(info);
            return info;
        }

        private void OnPlatformCustomerInfo(string json)
        {
            CustomerInfo info;
            try
            {
                info = ModelParser.ParseCustomerInfo(json);
            }
            catch (MonaryoException)
            {
                // Çözülemeyen bildirim dinleyicilere iletilmez; aynı veri sonraki çağrıda hata olarak görünür.
                return;
            }
            Publish(info);
        }

        /// <summary>
        /// App Store'dan başlatılan satın almayı uygulamanın dinleyicisine ana iş parçacığında bildirir. Yerel taraf satın
        /// almayı ertelemiştir; dinleyici ne zaman dönerse dönsün App Store bekletilmez.
        /// </summary>
        private void OnPlatformPurchaseIntent(string json)
        {
            Action<StorePurchaseIntent> listener;
            lock (_gate) listener = _onPurchaseIntent;
            if (listener == null) return;
            StorePurchaseIntent intent;
            try
            {
                intent = ModelParser.ParsePurchaseIntent(json);
            }
            catch (MonaryoException error)
            {
                MonaryoLog.Error("Satın alma niyeti çözülemedi: " + error.Message);
                return;
            }
            Dispatch(() =>
            {
                try
                {
                    listener(intent);
                }
                catch (Exception error)
                {
                    // Dinleyicinin hatası SDK'yı durdurmaz; niyet yerel tarafta saklı kalır ve sonra tamamlanabilir.
                    MonaryoLog.Error("OnPurchaseIntent dinleyicisi hata fırlattı: " + error);
                }
            });
        }

        /// <summary>İçerik değiştiyse önbelleği günceller ve dinleyicilere bildirir (yalnız <c>requestedAt</c> farkı bildirim üretmez).</summary>
        private void Publish(CustomerInfo info)
        {
            Action<CustomerInfo>[] listeners;
            lock (_gate)
            {
                var changed = _cachedCustomerInfo == null || _cachedCustomerInfo.ContentFingerprint != info.ContentFingerprint;
                _cachedCustomerInfo = info;
                if (!changed) return;
                listeners = _listeners.ToArray();
            }
            if (listeners.Length == 0) return;
            Dispatch(() =>
            {
                foreach (var listener in listeners) Notify(listener, info);
            });
        }

        private void Notify(Action<CustomerInfo> listener, CustomerInfo info)
        {
            lock (_gate)
            {
                if (!_listeners.Contains(listener)) return;
            }
            try
            {
                listener(info);
            }
            catch (Exception error)
            {
                // Bir dinleyicinin hatası diğerlerini ve SDK'yı durdurmaz; uygulama günlüğünde görünür.
                MonaryoLog.Error("CustomerInfo dinleyicisi hata fırlattı: " + error);
            }
        }

        /// <summary>Eylemi yapılandırma anındaki bağlamda (Unity ana iş parçacığı) çalıştırır.</summary>
        internal void Dispatch(Action action)
        {
            if (_context != null) _context.Post(_ => action(), null);
            else action();
        }
    }
}
