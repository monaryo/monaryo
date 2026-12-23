using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace MonaryoSdk
{
    /// <summary>
    /// Yerel köprüye tek yönlü çağrı kanalı. iOS'ta <c>[DllImport("__Internal")]</c>, Android'de
    /// <c>AndroidJavaClass</c> ile uygulanır. Sonuç, aynı <c>requestId</c> ile
    /// <see cref="NativeBridgePlatform.HandleResult"/>'a geri döner.
    /// </summary>
    internal interface INativeChannel
    {
        void Invoke(int requestId, string method, string argsJson);
    }

    /// <summary>
    /// iOS ve Android köprülerinin ortak protokolü (Plugins/iOS/MonaryoUnityBridge.swift,
    /// Plugins/Android/MonaryoBridge.androidlib): her çağrı <c>(requestId, method, argsJson)</c> olarak gider;
    /// sonuç <c>(requestId, success, json)</c> olarak döner. Başarılı yük <c>{ "value": metin | bool | null }</c>,
    /// hata yükü <c>{ code, message, status, traceId, detail, fields, failureReason, storeCode }</c> biçimindedir.
    /// <c>CustomerInfo</c> değişiklikleri ayrı bir olayla gelir; açık akışın bildirim izni isteği de istek kimliği taşıyan ayrı
    /// bir olaydır ve yanıtı <c>resolveFlowNotifications</c> çağrısıyla döner. iOS'ta App Store'dan başlatılan satın alma da
    /// (<c>{ productIdentifier, winBackOfferIdentifier }</c>) ayrı bir olaydır; uygulama onu <c>purchaseIntent</c> çağrısıyla
    /// tamamlar. Satın alma denemesi olaylarını (sözleşme 3.6.1) yerel SDK gönderir; köprü ayrıca olay üretmez. Protokol
    /// Unity'den bağımsızdır ve dotnet testleriyle doğrulanır.
    /// </summary>
    internal sealed class NativeBridgePlatform : IMonaryoPlatform
    {
        private readonly INativeChannel _channel;
        private readonly Dictionary<int, TaskCompletionSource<object>> _pending = new Dictionary<int, TaskCompletionSource<object>>();
        private int _nextRequestId;
        private Func<Task<bool>> _flowNotifications;

        public NativeBridgePlatform(string name, INativeChannel channel)
        {
            Name = name;
            _channel = channel ?? throw new ArgumentNullException(nameof(channel));
        }

        public string Name { get; }

        public string PushTokenAttributeKey => Name == "ios" ? "$apnsTokens" : "$fcmTokens";

        public string AdvertisingIdAttributeKey => Name == "ios" ? "$idfa" : "$gpsAdId";

        public bool SupportsAttConsent => Name == "ios";

        public event Action<string> CustomerInfoChanged;

        public event Action<string> PurchaseIntentReceived;

        /// <summary>Bekleyen çağrı sayısı (testler için).</summary>
        internal int PendingCount
        {
            get
            {
                lock (_pending) return _pending.Count;
            }
        }

        // MARK: - Yerel taraftan gelen geri çağrılar (herhangi bir iş parçacığı)

        /// <summary>Yerel çağrının sonucunu ilgili <see cref="Task"/>'e iletir. Bilinmeyen kimlik yok sayılır.</summary>
        public void HandleResult(int requestId, bool success, string json)
        {
            TaskCompletionSource<object> completion;
            lock (_pending)
            {
                if (!_pending.TryGetValue(requestId, out completion)) return;
                _pending.Remove(requestId);
            }
            try
            {
                var payload = Json.Parse(json ?? "null") as IDictionary<string, object>;
                if (payload == null)
                {
                    completion.TrySetException(new MonaryoException(MonaryoErrorCode.UnexpectedResponse, "Monaryo: köprü yanıtı JSON nesnesi değil."));
                    return;
                }
                if (success)
                {
                    completion.TrySetResult(payload.TryGetValue("value", out var value) ? value : null);
                }
                else
                {
                    completion.TrySetException(MonaryoException.FromPayload(payload));
                }
            }
            catch (FormatException error)
            {
                completion.TrySetException(new MonaryoException(MonaryoErrorCode.UnexpectedResponse, "Monaryo: köprü yanıtı çözülemedi.",
                    innerException: error));
            }
        }

        /// <summary>Yerel <c>customerInfoStream</c> / <c>customerInfoFlow</c> bildirimini iletir.</summary>
        public void HandleCustomerInfo(string json)
        {
            if (!string.IsNullOrEmpty(json)) CustomerInfoChanged?.Invoke(json);
        }

        /// <summary>
        /// App Store'dan başlatılan satın almayı (<c>{ productIdentifier, winBackOfferIdentifier }</c>) iletir. Yerel taraf
        /// satın almayı ertelemiştir; uygulama <c>purchaseIntent</c> çağrısıyla tamamlar.
        /// </summary>
        public void HandlePurchaseIntent(string json)
        {
            if (!string.IsNullOrEmpty(json)) PurchaseIntentReceived?.Invoke(json);
        }

        /// <summary>
        /// Açık akışın bildirim izni isteğini uygulamanın geri çağrısına iletir ve sonucu yerel tarafa bildirir.
        /// Geri çağrı yoksa ya da hata verirse izin verilmemiş sayılır.
        /// </summary>
        public void HandleFlowNotifications(string requestId)
        {
            if (string.IsNullOrEmpty(requestId)) return;
            Func<Task<bool>> callback;
            lock (_pending) callback = _flowNotifications;
            _ = AnswerFlowNotificationsAsync(requestId, callback);
        }

        private async Task AnswerFlowNotificationsAsync(string requestId, Func<Task<bool>> callback)
        {
            var granted = false;
            if (callback != null)
            {
                try
                {
                    granted = await callback();
                }
                catch (Exception error)
                {
                    MonaryoLog.Error("Akış bildirim izni geri çağrısı hata fırlattı: " + error);
                }
            }
            try
            {
                await CallAsync("resolveFlowNotifications", new Dictionary<string, object>
                {
                    { "requestId", requestId },
                    { "granted", granted },
                });
            }
            catch (MonaryoException)
            {
                // Akış bu arada kapandıysa yerel taraf isteği zaten izin verilmemiş olarak kapatmıştır.
            }
        }

        // MARK: - IMonaryoPlatform

        public Task ConfigureAsync(PlatformConfiguration configuration)
        {
            return CallAsync("configure", new Dictionary<string, object>
            {
                { "apiKey", configuration.ApiKey },
                { "appUserId", configuration.AppUserId },
                { "baseUrl", configuration.BaseUrl },
                { "consumableProductIds", configuration.ConsumableProductIds },
                { "entitlementVerification", VerificationModeValue(configuration.EntitlementVerification) },
                { "signingPublicKeys", configuration.SigningPublicKeys },
                { "useTestStore", configuration.UseTestStore },
                { "observerMode", configuration.ObserverMode },
                { "androidStore", configuration.AndroidStore == AndroidStore.Amazon ? "amazon" : "google" },
                { "logLevel", MonaryoLog.LevelValue(configuration.LogLevel) },
                { "handlesPurchaseIntents", configuration.HandlesPurchaseIntents },
                { "offlinePurchaseAccess", configuration.OfflinePurchaseAccess },
            });
        }

        public Task SetLogLevelAsync(LogLevel level)
        {
            return CallAsync("setLogLevel", new Dictionary<string, object> { { "logLevel", MonaryoLog.LevelValue(level) } });
        }

        /// <summary>Doğrulama kipinin köprü değeri (Swift <c>EntitlementVerificationMode</c> ham değeriyle aynı).</summary>
        internal static string VerificationModeValue(EntitlementVerificationMode mode)
        {
            switch (mode)
            {
                case EntitlementVerificationMode.Disabled: return "disabled";
                case EntitlementVerificationMode.Enforced: return "enforced";
                default: return "informational";
            }
        }

        public async Task<string> GetAppUserIdAsync()
        {
            return ExpectString(await CallAsync("getAppUserId", null), "getAppUserId");
        }

        public async Task<bool> IsAnonymousAsync()
        {
            var value = await CallAsync("isAnonymous", null);
            return value is bool flag
                ? flag
                : throw new MonaryoException(MonaryoErrorCode.UnexpectedResponse, "Monaryo: isAnonymous mantıksal değer döndürmedi.");
        }

        public async Task<string> GetCustomerInfoAsync(bool forceRefresh)
        {
            return ExpectString(await CallAsync("getCustomerInfo", new Dictionary<string, object> { { "forceRefresh", forceRefresh } }), "getCustomerInfo");
        }

        public async Task<string> GetOfferingsAsync(string placement = null)
        {
            return ExpectString(await CallAsync("getOfferings", new Dictionary<string, object> { { "placement", placement } }), "getOfferings");
        }

        public async Task<string> ChangeSubscriptionAsync(string offeringIdentifier, string packageIdentifier, string replacementMode, string oldProductId)
        {
            return ExpectString(await CallAsync("changeSubscription", new Dictionary<string, object>
            {
                { "offeringIdentifier", offeringIdentifier },
                { "packageIdentifier", packageIdentifier },
                { "replacementMode", replacementMode },
                { "oldProductId", oldProductId },
            }), "changeSubscription");
        }

        public async Task<string> RecordPurchaseAsync(RecordPurchaseRequest request)
        {
            return ExpectString(await CallAsync("recordPurchase", new Dictionary<string, object>
            {
                { "productId", request.ProductId },
                { "transactionId", request.TransactionId },
                { "purchaseToken", request.PurchaseToken },
                { "isSubscription", request.IsSubscription },
                { "presentedOfferingId", request.PresentedOfferingId },
            }), "recordPurchase");
        }

        public async Task<string> RecordAmazonPurchaseAsync(RecordAmazonPurchaseRequest request)
        {
            return ExpectString(await CallAsync("recordAmazonPurchase", new Dictionary<string, object>
            {
                { "receiptId", request.ReceiptId },
                { "amazonUserId", request.AmazonUserId },
                { "priceMicros", request.PriceMicros },
                { "currency", request.Currency },
                { "presentedOfferingId", request.PresentedOfferingId },
            }), "recordAmazonPurchase");
        }

        /// <summary>Mağazanın kendi satın alması. Web ödemesi seçenekleri burada kullanılmaz: iOS ve Android'de web ödemesi başlatılmaz.</summary>
        public async Task<string> PurchasePackageAsync(string offeringIdentifier, string packageIdentifier, PurchaseOptions options = null,
            CancellationToken cancellationToken = default)
        {
            return ExpectString(await CallAsync("purchasePackage", new Dictionary<string, object>
            {
                { "offeringIdentifier", offeringIdentifier },
                { "packageIdentifier", packageIdentifier },
            }), "purchasePackage");
        }

        public bool CanReplacePurchase => false;

        public Task<string> ResumeCheckoutAsync()
        {
            return Task.FromResult<string>(null);
        }

        public async Task<string> RestorePurchasesAsync(bool syncWithAppStore = false)
        {
            return ExpectString(await CallAsync("restorePurchases", new Dictionary<string, object> { { "syncWithAppStore", syncWithAppStore } }),
                "restorePurchases");
        }

        public async Task<string> SyncPurchasesAsync()
        {
            return ExpectString(await CallAsync("syncPurchases", null), "syncPurchases");
        }

        /// <summary>Android'de Play iletilerini, iOS'ta bekletilen App Store iletilerini gösterir.</summary>
        public Task ShowInAppMessagesAsync()
        {
            return CallAsync("showInAppMessages", null);
        }

        /// <summary>App Store iletilerini bekletmek yalnız iOS'ta vardır; Android köprüsü çağrılmaz.</summary>
        public Task DeferStoreMessagesAsync()
        {
            return Name == "ios" ? CallAsync("deferStoreMessages", null) : Task.CompletedTask;
        }

        public async Task<string> PurchaseIntentAsync(string productIdentifier)
        {
            if (Name != "ios")
                throw new MonaryoException(MonaryoErrorCode.UnsupportedPlatform,
                    "Monaryo: App Store'dan başlatılan satın alma yalnız iOS'ta vardır.");
            return ExpectString(await CallAsync("purchaseIntent", new Dictionary<string, object> { { "productIdentifier", productIdentifier } }),
                "purchaseIntent");
        }

        public async Task<string> LogInAsync(string appUserId)
        {
            return ExpectString(await CallAsync("logIn", new Dictionary<string, object> { { "appUserId", appUserId } }), "logIn");
        }

        public async Task<string> LogOutAsync()
        {
            return ExpectString(await CallAsync("logOut", null), "logOut");
        }

        public async Task<string> RedeemWebPurchaseAsync(string code)
        {
            return ExpectString(await CallAsync("redeemWebPurchase", new Dictionary<string, object> { { "codeOrUrl", code } }), "redeemWebPurchase");
        }

        public async Task<string> PurchasePackageOnWebAsync(string offeringIdentifier, string packageIdentifier, string couponCode)
        {
            var args = PackageArgs(offeringIdentifier, packageIdentifier);
            // Kırpma ve boş kodu atlama yerel SDK'da yapılır; burada yalnız verilmeyen kod gönderilmez.
            if (couponCode != null) args["couponCode"] = couponCode;
            return ExpectString(await CallAsync("purchaseOnWeb", args), "purchaseOnWeb");
        }

        public async Task<bool> IsWebPurchaseAvailableAsync(string offeringIdentifier, string packageIdentifier)
        {
            var value = await CallAsync("isWebPurchaseAvailable", PackageArgs(offeringIdentifier, packageIdentifier));
            return value is bool flag
                ? flag
                : throw new MonaryoException(MonaryoErrorCode.UnexpectedResponse, "Monaryo: isWebPurchaseAvailable mantıksal değer döndürmedi.");
        }

        private static Dictionary<string, object> PackageArgs(string offeringIdentifier, string packageIdentifier) =>
            new Dictionary<string, object> { { "offeringIdentifier", offeringIdentifier }, { "packageIdentifier", packageIdentifier } };

        public async Task<string> SetAttributesAsync(string attributesJson)
        {
            return ExpectString(await CallAsync("setAttributes", new Dictionary<string, object> { { "attributesJson", attributesJson } }), "setAttributes");
        }

        public async Task<string> CollectAppleAdsAttributionAsync()
        {
            return ExpectString(await CallAsync("collectAppleAdsAttribution", null), "collectAppleAdsAttribution");
        }

        public Task SetPaywallVariablesAsync(string variablesJson)
        {
            return CallAsync("setPaywallVariables", new Dictionary<string, object> { { "variablesJson", variablesJson } });
        }

        public async Task<string> GetWalletAsync()
        {
            return ExpectString(await CallAsync("getWallet", null), "getWallet");
        }

        public async Task<string> GetWalletTransactionsAsync(string currency, int? limit, string cursor)
        {
            return ExpectString(await CallAsync("getWalletTransactions", new Dictionary<string, object>
            {
                { "currency", currency },
                { "limit", limit },
                { "cursor", cursor },
            }), "getWalletTransactions");
        }

        public async Task<string> SpendCurrencyAsync(string currency, long amount, string reference, string idempotencyKey)
        {
            return ExpectString(await CallAsync("spendCurrency", new Dictionary<string, object>
            {
                { "currency", currency },
                { "amount", amount },
                { "reference", reference },
                { "idempotencyKey", idempotencyKey },
            }), "spendCurrency");
        }

        public async Task<string> GetOffersAsync(string productId)
        {
            return ExpectString(await CallAsync("getOffers", new Dictionary<string, object> { { "productId", productId } }), "getOffers");
        }

        public async Task<string> PurchasePackageWithOfferAsync(string offeringIdentifier, string packageIdentifier, string offerJson)
        {
            return ExpectString(await CallAsync("purchasePackageWithOffer", new Dictionary<string, object>
            {
                { "offeringIdentifier", offeringIdentifier },
                { "packageIdentifier", packageIdentifier },
                { "offer", Json.Parse(offerJson) },
            }), "purchasePackageWithOffer");
        }

        public Task PresentOfferCodeRedemptionAsync(string offerJson)
        {
            return CallAsync("presentOfferCodeRedemption", new Dictionary<string, object>
            {
                { "offer", offerJson == null ? null : Json.Parse(offerJson) },
            });
        }

        public async Task<string> PresentPaywallAsync(string offeringIdentifier, string placement = null)
        {
            return ExpectString(await CallAsync("presentPaywall", new Dictionary<string, object>
            {
                { "offeringIdentifier", offeringIdentifier },
                { "placement", placement },
            }), "presentPaywall");
        }

        public async Task<string> PresentCustomerCenterAsync(string optionsJson)
        {
            return ExpectString(await CallAsync("presentCustomerCenter", new Dictionary<string, object> { { "options", Json.Parse(optionsJson) } }),
                "presentCustomerCenter");
        }

        public async Task<string> GetFlowAsync(string flowId)
        {
            return ExpectString(await CallAsync("getFlow", new Dictionary<string, object> { { "flowId", flowId } }), "getFlow");
        }

        public async Task<string> PresentFlowAsync(string flowId, Func<Task<bool>> onRequestNotifications)
        {
            lock (_pending) _flowNotifications = onRequestNotifications;
            try
            {
                return ExpectString(await CallAsync("presentFlow", new Dictionary<string, object>
                {
                    { "flowId", flowId },
                    { "handlesNotifications", onRequestNotifications != null },
                }), "presentFlow");
            }
            finally
            {
                lock (_pending) _flowNotifications = null;
            }
        }

        // MARK: - İç işleyiş

        private Task<object> CallAsync(string method, IDictionary<string, object> args)
        {
            // Devamlar yerel iş parçacığında değil, bekleyenin bağlamında (Unity ana iş parçacığı) çalışır.
            var completion = new TaskCompletionSource<object>(TaskCreationOptions.RunContinuationsAsynchronously);
            var requestId = Interlocked.Increment(ref _nextRequestId);
            lock (_pending) _pending[requestId] = completion;
            try
            {
                _channel.Invoke(requestId, method, Json.Serialize(args ?? new Dictionary<string, object>()));
            }
            catch (Exception error)
            {
                lock (_pending) _pending.Remove(requestId);
                completion.TrySetException(error as MonaryoException ?? new MonaryoException(
                    MonaryoErrorCode.NativeModuleUnavailable,
                    "Monaryo: yerel köprü çağrılamadı. Paket iOS/Android eklentileriyle birlikte derlendi mi?",
                    innerException: error));
            }
            return completion.Task;
        }

        private static string ExpectString(object value, string method)
        {
            return value as string ?? throw new MonaryoException(MonaryoErrorCode.UnexpectedResponse, $"Monaryo: {method} metin döndürmedi.");
        }
    }
}
