using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace MonaryoSdk.Tests
{
    /// <summary>
    /// <c>POST /sdk/v1/events</c> isteklerini öteki isteklerden ayrı kaydeder. Olaylar satın almanın yanında, beklenmeden
    /// gönderildiği için sıradaki yanıtları tüketmez ve istek sayımlarına girmez; yanıt verilmezse <c>200</c> döner.
    /// </summary>
    internal sealed class EventRecorder
    {
        public List<HttpRequestData> Requests { get; } = new List<HttpRequestData>();

        /// <summary>Sıradaki olay isteklerinin yanıtları; boşsa <c>200 { accepted, duplicates }</c>.</summary>
        public Queue<Func<HttpRequestData, HttpResponseData>> Responses { get; } = new Queue<Func<HttpRequestData, HttpResponseData>>();

        /// <summary>Gönderilen bütün olaylar, istek sırasıyla (yeniden gönderilenler yinelenir).</summary>
        public List<IDictionary<string, object>> Sent => Requests.SelectMany(BatchOf).ToList();

        public static List<IDictionary<string, object>> BatchOf(HttpRequestData request)
        {
            var body = (IDictionary<string, object>)Json.Parse(request.Body);
            return ((IList<object>)body["events"]).Cast<IDictionary<string, object>>().ToList();
        }

        public EventRecorder Respond(int status, string body)
        {
            Responses.Enqueue(_ => new HttpResponseData(status, body));
            return this;
        }

        public EventRecorder Fail(Exception error)
        {
            Responses.Enqueue(_ => throw error);
            return this;
        }

        public bool TryHandle(HttpRequestData request, out Task<HttpResponseData> response)
        {
            response = null;
            if (request.Method != "POST" || !new Uri(request.Url).AbsolutePath.EndsWith("/sdk/v1/events", StringComparison.Ordinal)) return false;
            Requests.Add(request);
            try
            {
                response = Task.FromResult(Responses.Count > 0
                    ? Responses.Dequeue()(request)
                    : new HttpResponseData(200, "{\"accepted\":" + BatchOf(request).Count + ",\"duplicates\":0}"));
            }
            catch (Exception error)
            {
                response = Task.FromException<HttpResponseData>(error);
            }
            return true;
        }
    }

    /// <summary>İstekleri kaydeden ve sıradaki yanıtları döndüren HTTP taşıyıcısı.</summary>
    internal sealed class RecordingTransport : IHttpTransport
    {
        private readonly Queue<Func<HttpRequestData, HttpResponseData>> _responses = new Queue<Func<HttpRequestData, HttpResponseData>>();

        public List<HttpRequestData> Requests { get; } = new List<HttpRequestData>();

        /// <summary>Satın alma denemesi olayları (sözleşme 3.6.1); <see cref="Requests"/> içinde yer almaz.</summary>
        public EventRecorder Events { get; } = new EventRecorder();

        public RecordingTransport Respond(int status, string body, string retryAfter = null)
        {
            _responses.Enqueue(_ => new HttpResponseData(status, body, retryAfter));
            return this;
        }

        /// <summary>Yanıtı isteğe göre üretir (ör. isteğin nonce'uyla imzalanmış yanıt).</summary>
        public RecordingTransport RespondWith(Func<HttpRequestData, HttpResponseData> response)
        {
            _responses.Enqueue(response);
            return this;
        }

        public RecordingTransport Fail(Exception error)
        {
            _responses.Enqueue(_ => throw error);
            return this;
        }

        public Task<HttpResponseData> SendAsync(HttpRequestData request, TimeSpan timeout)
        {
            if (Events.TryHandle(request, out var events)) return events;
            Requests.Add(request);
            if (_responses.Count == 0) throw new InvalidOperationException("Beklenmeyen istek: " + request.Method + " " + request.Url);
            try
            {
                return Task.FromResult(_responses.Dequeue()(request));
            }
            catch (Exception error)
            {
                var failed = new TaskCompletionSource<HttpResponseData>();
                failed.SetException(error);
                return failed.Task;
            }
        }
    }

    /// <summary>Yerel köprü çağrılarını kaydeden kanal.</summary>
    internal sealed class RecordingChannel : INativeChannel
    {
        public List<(int RequestId, string Method, string ArgsJson)> Calls { get; } = new List<(int, string, string)>();

        public Exception ThrowOnInvoke { get; set; }

        public void Invoke(int requestId, string method, string argsJson)
        {
            if (ThrowOnInvoke != null) throw ThrowOnInvoke;
            Calls.Add((requestId, method, argsJson));
        }
    }

    /// <summary>Yanıtları elle verilen platform; <see cref="MonaryoClient"/> testleri için.</summary>
    internal sealed class FakePlatform : IMonaryoPlatform
    {
        public FakePlatform(string name = "ios")
        {
            Name = name;
        }

        public string Name { get; }
        public string PushTokenAttributeKey => Name == "ios" ? "$apnsTokens" : Name == "android" ? "$fcmTokens" : null;
        public string AdvertisingIdAttributeKey => Name == "ios" ? "$idfa" : Name == "android" ? "$gpsAdId" : null;
        public bool SupportsAttConsent => Name == "ios";

        public event Action<string> CustomerInfoChanged;

        public event Action<string> PurchaseIntentReceived;

        public PlatformConfiguration Configuration { get; private set; }
        public int ConfigureCount { get; private set; }
        public string CustomerInfoJson { get; set; } = Fixtures.CustomerInfo;
        public string LastAttributesJson { get; private set; }
        public TaskCompletionSource<string> PendingPurchase { get; set; }
        public List<string> Calls { get; } = new List<string>();
        public string OffersJson { get; set; } = Fixtures.Offers;
        public string PaywallResultJson { get; set; } = "{\"type\":\"cancelled\"}";
        public string CustomerCenterResultJson { get; set; } = "{\"type\":\"dismissed\"}";
        public string FlowResultJson { get; set; } = Fixtures.FlowCompleted;
        /// <summary>Verilirse akış bu görev bitene dek açık kalır.</summary>
        public TaskCompletionSource<string> PendingFlow { get; set; }
        /// <summary>Son <c>PresentFlowAsync</c> çağrısına verilen bildirim izni geri çağrısı.</summary>
        public Func<Task<bool>> FlowNotifications { get; private set; }
        public string LastOfferJson { get; private set; }
        public string LastOptionsJson { get; private set; }

        public void Emit(string json) => CustomerInfoChanged?.Invoke(json);

        public void EmitPurchaseIntent(string json) => PurchaseIntentReceived?.Invoke(json);

        /// <summary>Verilirse <c>ShowInAppMessagesAsync</c> ve <c>SetLogLevelAsync</c> bu hatayla biter.</summary>
        public Exception QuietCallError { get; set; }

        public Task SetLogLevelAsync(LogLevel level)
        {
            Calls.Add("logLevel:" + MonaryoLog.LevelValue(level));
            return QuietCallError == null ? Task.CompletedTask : Task.FromException(QuietCallError);
        }

        public Task ShowInAppMessagesAsync()
        {
            Calls.Add("inAppMessages");
            return QuietCallError == null ? Task.CompletedTask : Task.FromException(QuietCallError);
        }

        public Task DeferStoreMessagesAsync()
        {
            Calls.Add("deferStoreMessages");
            return QuietCallError == null ? Task.CompletedTask : Task.FromException(QuietCallError);
        }

        /// <summary><c>GetFlowAsync</c> yanıtı; <see cref="FlowError"/> verilirse çağrı bu hatayla biter.</summary>
        public string FlowJson { get; set; } = "{\"id\":\"onboarding\",\"version\":3,\"document\":{\"schemaVersion\":1,\"x-future\":true}}";
        public Exception FlowError { get; set; }

        public Task<string> GetFlowAsync(string flowId)
        {
            Calls.Add("getFlow:" + flowId);
            return FlowError == null ? Task.FromResult(FlowJson) : Task.FromException<string>(FlowError);
        }

        public Task<string> PurchaseIntentAsync(string productIdentifier)
        {
            Calls.Add("purchaseIntent:" + productIdentifier);
            if (PendingPurchase != null) return PendingPurchase.Task;
            return Task.FromResult(PurchaseJson());
        }

        public Task ConfigureAsync(PlatformConfiguration configuration)
        {
            Configuration = configuration;
            ConfigureCount++;
            Calls.Add("configure");
            return Task.CompletedTask;
        }

        public Task<string> GetAppUserIdAsync() => Task.FromResult("user_42");

        public Task<bool> IsAnonymousAsync() => Task.FromResult(false);

        public Task<string> GetCustomerInfoAsync(bool forceRefresh)
        {
            Calls.Add("getCustomerInfo:" + forceRefresh);
            return Task.FromResult(CustomerInfoJson);
        }

        public Task<string> GetOfferingsAsync(string placement = null)
        {
            if (placement != null) Calls.Add("offerings:" + placement);
            return Task.FromResult(Fixtures.Offerings);
        }

        public Task<string> ChangeSubscriptionAsync(string offeringIdentifier, string packageIdentifier, string replacementMode, string oldProductId)
        {
            Calls.Add($"change:{offeringIdentifier}/{packageIdentifier}/{replacementMode}/{oldProductId ?? "null"}");
            return Task.FromResult(PurchaseJson());
        }

        public Task<string> RecordPurchaseAsync(RecordPurchaseRequest request)
        {
            Calls.Add($"record:{request.ProductId}/{request.TransactionId ?? request.PurchaseToken}");
            return Task.FromResult(CustomerInfoJson);
        }

        public Task<string> RecordAmazonPurchaseAsync(RecordAmazonPurchaseRequest request)
        {
            Calls.Add($"recordAmazon:{request.ReceiptId}/{request.AmazonUserId}");
            return Task.FromResult(CustomerInfoJson);
        }

        public bool CanReplacePurchase { get; set; }

        public Task<string> ResumeCheckoutAsync() => Task.FromResult<string>(null);

        public Task<string> PurchasePackageAsync(string offeringIdentifier, string packageIdentifier, PurchaseOptions options = null,
            CancellationToken cancellationToken = default)
        {
            Calls.Add($"purchase:{offeringIdentifier}/{packageIdentifier}");
            if (PendingPurchase != null) return PendingPurchase.Task;
            return Task.FromResult(PurchaseJson());
        }

        /// <summary>Son <c>RestorePurchasesAsync</c> çağrısının <c>syncWithAppStore</c> değeri.</summary>
        public bool? LastRestoreSync { get; private set; }

        public Task<string> RestorePurchasesAsync(bool syncWithAppStore = false)
        {
            LastRestoreSync = syncWithAppStore;
            return Task.FromResult(CustomerInfoJson);
        }

        public Task<string> SyncPurchasesAsync()
        {
            Calls.Add("sync");
            return Task.FromResult(CustomerInfoJson);
        }

        public Task<string> LogInAsync(string appUserId) =>
            Task.FromResult("{\"customerInfo\":" + CustomerInfoJson + ",\"created\":true}");

        public Task<string> LogOutAsync() => Task.FromResult(CustomerInfoJson);

        public Task<string> PurchasePackageOnWebAsync(string offeringIdentifier, string packageIdentifier, string couponCode)
        {
            Calls.Add("purchaseOnWeb:" + offeringIdentifier + "/" + packageIdentifier + (couponCode == null ? "" : "?coupon=" + couponCode));
            return Task.FromResult(CustomerInfoJson);
        }

        public bool WebPurchaseAvailable { get; set; }

        public Task<bool> IsWebPurchaseAvailableAsync(string offeringIdentifier, string packageIdentifier) =>
            Task.FromResult(WebPurchaseAvailable);

        public Task<string> RedeemWebPurchaseAsync(string code)
        {
            Calls.Add("redeem:" + code);
            return Task.FromResult(CustomerInfoJson);
        }

        public Task<string> SetAttributesAsync(string attributesJson)
        {
            LastAttributesJson = attributesJson;
            return Task.FromResult("{\"updated\":1,\"deleted\":0,\"ignored\":[]}");
        }

        public Task<string> CollectAppleAdsAttributionAsync()
        {
            Calls.Add("appleAds");
            return Task.FromResult("pending");
        }

        public Task SetPaywallVariablesAsync(string variablesJson)
        {
            Calls.Add("paywallVariables:" + variablesJson);
            return Task.CompletedTask;
        }

        public string WalletResponseJson { get; set; } = Fixtures.WalletOperation;
        public Exception WalletError { get; set; }

        public Task<string> GetWalletAsync() => Task.FromResult(Fixtures.Wallet);

        public Task<string> GetWalletTransactionsAsync(string currency, int? limit, string cursor)
        {
            Calls.Add($"walletTransactions:{currency ?? "null"}/{(limit.HasValue ? limit.Value.ToString() : "null")}/{cursor ?? "null"}");
            return Task.FromResult("{\"transactions\":[]}");
        }

        public Task<string> SpendCurrencyAsync(string currency, long amount, string reference, string idempotencyKey)
        {
            Calls.Add("spend:" + idempotencyKey);
            return WalletError == null ? Task.FromResult(WalletResponseJson) : Task.FromException<string>(WalletError);
        }

        public Task<string> GetOffersAsync(string productId)
        {
            Calls.Add("getOffers:" + (productId ?? "null"));
            return Task.FromResult(OffersJson);
        }

        public Task<string> PurchasePackageWithOfferAsync(string offeringIdentifier, string packageIdentifier, string offerJson)
        {
            Calls.Add($"purchaseWithOffer:{offeringIdentifier}/{packageIdentifier}");
            LastOfferJson = offerJson;
            return Task.FromResult(PurchaseJson());
        }

        public Task PresentOfferCodeRedemptionAsync(string offerJson)
        {
            Calls.Add("offerCode");
            LastOfferJson = offerJson;
            return Task.CompletedTask;
        }

        public Task<string> PresentPaywallAsync(string offeringIdentifier, string placement = null)
        {
            Calls.Add("paywall:" + (offeringIdentifier ?? "null") + (placement == null ? "" : "@" + placement));
            return Task.FromResult(PaywallResultJson);
        }

        public Task<string> PresentCustomerCenterAsync(string optionsJson)
        {
            Calls.Add("customerCenter");
            LastOptionsJson = optionsJson;
            return Task.FromResult(CustomerCenterResultJson);
        }

        public Task<string> PresentFlowAsync(string flowId, Func<Task<bool>> onRequestNotifications)
        {
            Calls.Add("flow:" + flowId + (onRequestNotifications == null ? "" : "+notifications"));
            FlowNotifications = onRequestNotifications;
            return PendingFlow != null ? PendingFlow.Task : Task.FromResult(FlowResultJson);
        }

        public string PurchaseJson() =>
            "{\"customerInfo\":" + CustomerInfoJson + ",\"productIdentifier\":\"com.acme.premium.annual\",\"transactionIdentifier\":\"2000000123\"}";
    }
}
