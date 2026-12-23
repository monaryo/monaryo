using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using NUnit.Framework;

namespace MonaryoSdk.Tests
{
    /// <summary>Sözleşme 3.11'deki uçları bellekte uygulayan sahte sunucu.</summary>
    internal sealed class CheckoutServer : IHttpTransport
    {
        public const string CheckoutUrl = "https://checkout.stripe.com/c/pay_1#fid%2Fabc";
        public const string Web = "{\"productId\":\"premium_monthly\",\"provider\":\"stripe\",\"priceMicros\":9990000,\"currency\":\"USD\",\"period\":\"P1M\",\"trialPeriod\":\"P7D\"}";

        internal sealed class Session
        {
            public string Id;
            public string Status = "open";
            public string Owner;
            public string Key;
        }

        public List<HttpRequestData> Requests { get; } = new List<HttpRequestData>();
        /// <summary>Satın alma denemesi olayları (sözleşme 3.6.1); <see cref="Requests"/> içinde yer almaz.</summary>
        public EventRecorder Events { get; } = new EventRecorder();
        public List<Session> Sessions { get; } = new List<Session>();
        /// <summary>Sıradaki oturum açma isteklerinin yanıtları; <c>null</c> olağan yanıttır.</summary>
        public Queue<Func<HttpRequestData, HttpResponseData>> CreateOverrides { get; } = new Queue<Func<HttpRequestData, HttpResponseData>>();
        public Queue<Func<HttpRequestData, HttpResponseData>> ReadOverrides { get; } = new Queue<Func<HttpRequestData, HttpResponseData>>();
        public Queue<string> Statuses { get; } = new Queue<string>();
        public string Url { get; set; } = CheckoutUrl;
        public string RequestedAt { get; set; } = "2030-01-01T00:00:00Z";
        public string WebJson { get; set; } = Web;
        /// <summary>Verilirse ilk abone isteği bu görev bitince yanıtlanır.</summary>
        public TaskCompletionSource<HttpResponseData> HeldSubscriber { get; set; }
        public Func<HttpRequestData, HttpResponseData, HttpResponseData> Wrap { get; set; } = (_, response) => response;

        public IEnumerable<HttpRequestData> Creates => Requests.Where(item => item.Method == "POST" && item.Url.EndsWith("/sdk/v1/checkouts"));
        public IEnumerable<HttpRequestData> Reads => Requests.Where(item => item.Method == "GET" && item.Url.Contains("/sdk/v1/checkouts/"));

        public static Func<HttpRequestData, HttpResponseData> Offline =>
            _ => throw new MonaryoException(MonaryoErrorCode.NetworkError, "kapalı");

        public static Func<HttpRequestData, HttpResponseData> Reject(int status, string code, string fields = "{}") =>
            _ => new HttpResponseData(status, $"{{\"status\":{status},\"code\":\"{code}\",\"title\":\"x\",\"fields\":{fields}}}");

        public Session Add(string status, string owner = "user_42")
        {
            var session = new Session { Id = "chk_" + (Sessions.Count + 1), Status = status, Owner = owner, Key = "k" + Sessions.Count };
            Sessions.Add(session);
            return session;
        }

        public Task<HttpResponseData> SendAsync(HttpRequestData request, TimeSpan timeout)
        {
            if (Events.TryHandle(request, out var events)) return events;
            Requests.Add(request);
            if (HeldSubscriber != null && request.Url.Contains("/sdk/v1/subscribers/"))
            {
                var held = HeldSubscriber.Task;
                HeldSubscriber = null;
                return held;
            }
            try
            {
                return Task.FromResult(Wrap(request, Respond(request)));
            }
            catch (MonaryoException error)
            {
                return Task.FromException<HttpResponseData>(error);
            }
        }

        private HttpResponseData Respond(HttpRequestData request)
        {
            var uri = new Uri(request.Url);
            if (uri.AbsolutePath == "/sdk/v1/offerings") return new HttpResponseData(200, Offerings(WebJson));
            if (uri.AbsolutePath == "/sdk/v1/checkouts")
            {
                var key = request.Headers["Idempotency-Key"];
                var session = Sessions.FirstOrDefault(item => item.Key == key);
                var next = CreateOverrides.Count > 0 ? CreateOverrides.Dequeue() : null;
                if (session == null && (next == null || next.Method == Offline.Method))
                {
                    // Yanıt kaybolsa da sunucu oturumu açmış olabilir.
                    session = new Session { Id = "chk_" + (Sessions.Count + 1), Owner = Field(request, "appUserId"), Key = key };
                    Sessions.Add(session);
                }
                return next != null ? next(request) : new HttpResponseData(201, Body(session, false));
            }
            if (uri.AbsolutePath.StartsWith("/sdk/v1/checkouts/", StringComparison.Ordinal))
            {
                if (ReadOverrides.Count > 0) return ReadOverrides.Dequeue()(request);
                var owner = Uri.UnescapeDataString(uri.Query.Substring("?appUserId=".Length));
                var session = Sessions.FirstOrDefault(item => uri.AbsolutePath.EndsWith("/" + item.Id) && item.Owner == owner);
                if (session == null) return Reject(404, "checkout_not_found")(request);
                if (Statuses.Count > 0) session.Status = Statuses.Dequeue();
                return new HttpResponseData(200, Body(session, true));
            }
            var user = Uri.UnescapeDataString(uri.AbsolutePath.Substring("/sdk/v1/subscribers/".Length));
            return new HttpResponseData(200, "{\"subscriber\":" + Subscriber(user, "2029-01-01T00:00:00Z", "[]") + "}");
        }

        private string Body(Session session, bool withSubscriber)
        {
            var completed = session.Status == "completed";
            var checkout = "{\"checkout\":{\"id\":\"" + session.Id + "\",\"provider\":\"stripe\",\"status\":\"" + session.Status + "\",\"url\":\"" + Url +
                           "\",\"expiresAt\":\"2026-12-13T11:00:00Z\",\"productId\":\"premium_monthly\",\"transactionId\":" +
                           (completed ? "\"sub_1\"" : "null") + "}";
            return checkout + (completed && withSubscriber ? ",\"subscriber\":" + Subscriber(session.Owner, RequestedAt, WebSubscriptions) : string.Empty) + "}";
        }

        public const string WebSubscriptions =
            "[{\"productId\":\"premium_monthly\",\"store\":\"stripe\",\"status\":\"active\",\"willRenew\":true},{\"productId\":\"a\",\"store\":\"paddle\"}," +
            "{\"productId\":\"b\",\"store\":\"iyzico\"},{\"productId\":\"c\",\"store\":\"mollie\",\"status\":\"yeni\"}]";

        public static string Subscriber(string appUserId, string requestedAt, string subscriptions) =>
            "{\"appUserId\":\"" + appUserId + "\",\"requestedAt\":\"" + requestedAt + "\",\"entitlements\":{},\"subscriptions\":" + subscriptions +
            ",\"nonSubscriptions\":[]}";

        public static string Offerings(string web) =>
            "{\"currentOfferingId\":\"default\",\"offerings\":[{\"identifier\":\"default\",\"description\":\"\",\"metadata\":{},\"packages\":[" +
            "{\"identifier\":\"$annual\",\"platformProductIds\":{\"apple\":\"com.acme.annual\"}}," +
            "{\"identifier\":\"$monthly\",\"platformProductIds\":{\"apple\":\"com.acme.monthly\"},\"products\":{\"apple\":{\"productId\":\"com.acme.monthly\"},\"google\":null,\"web\":" +
            web + "}}]}]}";

        public static string Field(HttpRequestData request, string name) =>
            ((IDictionary<string, object>)Json.Parse(request.Body)).TryGetValue(name, out var value) ? value as string : null;
    }

    /// <summary>WebGL sayfasının tarayıcısı yerine geçen sahte.</summary>
    internal sealed class FakeBrowser : IWebBrowser
    {
        public const string Page = "https://app.acme.com/oyun?kampanya=1&ad=%C5%9F#paketler";

        public string Href { get; set; } = Page;
        public string Language { get; set; } = "tr-TR";
        public bool HasFocus { get; set; } = true;
        public bool PopupAllowed { get; set; } = true;
        public bool IsPopupClosed { get; set; } = true;
        public bool IsAbandoned { get; set; }
        public List<string> Navigations { get; } = new List<string>();
        public string PopupUrl { get; private set; }
        public int PopupOpenCount { get; private set; }
        public string ListeningTo { get; private set; }
        public string FinishedPopup { get; private set; }

        public void Navigate(string url) => Navigations.Add(url);

        public void ReplaceAddress(string url) => Href = url;

        public bool OpenPopup()
        {
            PopupOpenCount++;
            if (!PopupAllowed) return false;
            IsPopupClosed = false;
            return true;
        }

        public void NavigatePopup(string url) => PopupUrl = url;

        public void ClosePopup() => IsPopupClosed = true;

        public void StartListening(string checkoutId)
        {
            ListeningTo = checkoutId;
            IsAbandoned = false;
        }

        public void StopListening() => ListeningTo = null;

        public void FinishPopup(string checkoutId, bool cancelled) => FinishedPopup = checkoutId + ":" + cancelled;
    }

    public class WebCheckoutTests : ContextFreeFixture
    {
        private const string Monthly = "$monthly";
        private CheckoutServer _server;
        private MemoryKeyValueStore _store;
        private FakeBrowser _browser;
        private List<string> _opened;
        private DateTime _now;
        private int _delays;
        private Action<int> _onDelay;
        private Task _hold;

        [SetUp]
        public void SetUp()
        {
            _server = new CheckoutServer();
            _store = new MemoryKeyValueStore();
            _browser = null;
            _opened = new List<string>();
            _now = new DateTime(2026, 12, 13, 10, 0, 0, DateTimeKind.Utc);
            _delays = 0;
            _onDelay = _ => { };
            _hold = null;
            Monaryo.ResetForTests();
        }

        private ManagedPlatform Platform(bool useTestStore = false, bool webCheckout = true, CancellationToken lifetime = default)
        {
            return new ManagedPlatform(_server, _store, "web", useTestStore, () => _now, delay =>
            {
                _now += delay;
                _onDelay(++_delays);
                return _hold ?? Task.CompletedTask;
            }, urlOpener: _opened.Add, webCheckout: webCheckout, browser: _browser, lifetime: lifetime);
        }

        private async Task<MonaryoClient> Client(Action<MonaryoConfiguration> configure = null, ManagedPlatform platform = null, string appUserId = "user_42")
        {
            var configuration = new MonaryoConfiguration("mpk_test")
            {
                AppUserId = appUserId, BaseUrl = "http://localhost:8080", EntitlementVerification = EntitlementVerificationMode.Disabled,
            };
            configure?.Invoke(configuration);
            var client = new MonaryoClient(platform ?? Platform(), null);
            await client.Configure(configuration);
            return client;
        }

        private static async Task<Package> MonthlyOf(MonaryoClient client) => (await client.GetOfferingsAsync()).Current.Monthly;

        private static MonaryoException Fails(Func<Task> action) => Assert.ThrowsAsync<MonaryoException>(() => action());

        private static void AssertError(string code, string detail, Func<Task> action)
        {
            var error = Fails(action);
            Assert.AreEqual(code, error.Code);
            Assert.AreEqual(detail, error.Detail);
        }

        private string Record => _store.Get(CheckoutController.StoreKey);

        private string RecordField(string name) => JsonValues.OptionalString((IDictionary<string, object>)Json.Parse(Record), name);

        // MARK: - Teklifler

        [Test]
        public async Task WebPricesAreListedWithoutTestStore()
        {
            var packages = (await (await Client()).GetOfferingsAsync()).Current.AvailablePackages;
            var monthly = packages.Single();
            Assert.AreEqual("premium_monthly", monthly.Product.Identifier);
            Assert.AreEqual(9.99, monthly.Product.Price);
            Assert.AreEqual(9990000, monthly.Product.PriceMicros);
            Assert.AreEqual("USD", monthly.Product.CurrencyCode);
            Assert.AreEqual("P1M", monthly.Product.SubscriptionPeriod);
            Assert.IsFalse(monthly.Product.IsTestStoreProduct);
            StringAssert.Contains("$", monthly.Product.PriceString);
            Assert.AreEqual("stripe", monthly.WebProduct.Provider);
            Assert.AreEqual("P7D", monthly.WebProduct.TrialPeriod);
        }

        [TestCase("null")]
        [TestCase("\"x\"")]
        [TestCase("{\"productId\":\"p\"}")]
        [TestCase("{\"productId\":\"p\",\"provider\":\"stripe\",\"priceMicros\":\"9\",\"currency\":\"USD\"}")]
        [TestCase("{\"productId\":\"p\",\"provider\":\"stripe\",\"priceMicros\":-1,\"currency\":\"USD\"}")]
        public async Task MissingOrMalformedWebProductDoesNotBreakOfferings(string web)
        {
            _server.WebJson = web;
            var client = await Client();
            Assert.IsEmpty((await client.GetOfferingsAsync()).Current.AvailablePackages);
        }

        [Test]
        public async Task UnknownProviderAndOneTimeProductAreKept()
        {
            _server.WebJson = "{\"productId\":\"p\",\"provider\":\"mollie\",\"priceMicros\":0,\"currency\":\"EUR\",\"period\":null,\"trialPeriod\":null}";
            var package = await MonthlyOf(await Client());
            Assert.AreEqual("mollie", package.WebProduct.Provider);
            Assert.IsNull(package.Product.SubscriptionPeriod);
            Assert.IsNull(package.WebProduct.TrialPeriod);
        }

        [Test]
        public async Task TestStoreKeepsItsBehaviour()
        {
            _server.Add("completed");
            _store.Set(CheckoutController.StoreKey,
                "{\"idempotencyKey\":\"k\",\"appUserId\":\"user_42\",\"fingerprint\":\"f\",\"createdAt\":\"2026-12-13T09:00:00Z\",\"checkoutId\":\"chk_1\"}");
            var client = await Client(platform: Platform(useTestStore: true));
            var offerings = await client.GetOfferingsAsync();
            Assert.AreEqual(2, offerings.Current.AvailablePackages.Count);
            Assert.IsTrue(offerings.Current.Monthly.Product.IsTestStoreProduct);
            Assert.AreEqual("com.acme.monthly", offerings.Current.Monthly.Product.Identifier);
            Assert.AreEqual("stripe", offerings.Current.Monthly.WebProduct.Provider);
            Assert.IsNull(await client.ResumeCheckoutAsync());
            Assert.IsEmpty(_server.Reads);
        }

        [Test]
        public async Task EnvironmentsWithoutWebCheckoutNeverStartIt()
        {
            var client = await Client(platform: Platform(webCheckout: false));
            Assert.IsEmpty((await client.GetOfferingsAsync()).Current.AvailablePackages);
            var package = new Package(Monthly, "default", null);
            Assert.AreEqual(MonaryoErrorCode.StoreNotAvailable, Fails(() => client.PurchasePackageAsync(package)).Code);
            Assert.IsNull(await client.ResumeCheckoutAsync());

            var channel = new RecordingChannel();
            var native = new NativeBridgePlatform("ios", channel);
            _ = native.PurchasePackageAsync("default", Monthly, new PurchaseOptions { SuccessUrl = "https://a.b" });
            Assert.AreEqual("purchasePackage", channel.Calls.Single().Method);
            StringAssert.DoesNotContain("https://a.b", channel.Calls.Single().ArgsJson);
            Assert.IsNull(await native.ResumeCheckoutAsync());
            Assert.IsEmpty(_opened);
            Assert.IsEmpty(_server.Creates);
        }

        [Test]
        public void PricesUseTheProductCurrency()
        {
            var invariant = (CultureInfo)CultureInfo.InvariantCulture.Clone();
            invariant.NumberFormat.CurrencyPositivePattern = 0;
            Assert.AreEqual("$9.99", WebProducts.FormatPrice(9990000, "USD", invariant));
            Assert.AreEqual("₺1,399.50", WebProducts.FormatPrice(1399500000, "TRY", invariant));
            Assert.AreEqual("¥500", WebProducts.FormatPrice(500000000, "JPY", invariant));
            StringAssert.IsMatch("^CHF\\s5\\.00$", WebProducts.FormatPrice(5000000, "chf", invariant));
            StringAssert.Contains("1.250", WebProducts.FormatPrice(1250000, "KWD", invariant));
            Assert.IsNotNull(WebProducts.CultureFor("geçersiz etiket!"));
        }

        // MARK: - Masaüstü ve Editor

        [Test]
        public async Task DesktopOpensSystemBrowserAndWaits()
        {
            var client = await Client();
            var seen = new List<CustomerInfo>();
            client.AddCustomerInfoListener(seen.Add);
            foreach (var status in new[] { "open", "processing", "gelecekteki_durum", "completed" }) _server.Statuses.Enqueue(status);
            _server.ReadOverrides.Enqueue(CheckoutServer.Offline);
            for (var index = 0; index < 3; index++) _server.ReadOverrides.Enqueue(CheckoutServer.Reject(502, "x"));
            var result = await client.PurchasePackageAsync(await MonthlyOf(client));
            Assert.AreEqual(new[] { CheckoutServer.CheckoutUrl }, _opened);
            Assert.AreEqual("premium_monthly", result.ProductIdentifier);
            Assert.AreEqual("sub_1", result.TransactionIdentifier);
            Assert.AreEqual(new[] { Store.Stripe, Store.Paddle, Store.Iyzico, Store.Unknown }, result.CustomerInfo.Subscriptions.Select(item => item.Store));
            Assert.AreEqual(1, seen.Count);
            Assert.AreEqual(4, (await client.GetCustomerInfoAsync(false)).Subscriptions.Count, "tamamlanan ödeme önbelleğe yazılır");
            Assert.IsNull(Record);

            var create = _server.Creates.Single();
            Assert.AreEqual("{\"appUserId\":\"user_42\",\"productId\":\"premium_monthly\",\"presentedOfferingId\":\"default\"}", create.Body);
            Assert.IsNotEmpty(create.Headers["Idempotency-Key"]);
            StringAssert.EndsWith("/sdk/v1/checkouts/chk_1?appUserId=user_42", _server.Reads.Last().Url);
        }

        [Test]
        public async Task DesktopSendsReturnUrlsOnlyWhenGiven()
        {
            _server.Statuses.Enqueue("completed");
            var client = await Client(configuration => configuration.SuccessUrl = "https://acme.com/tamam");
            await client.PurchasePackageAsync(await MonthlyOf(client), new PurchaseOptions { Locale = " tr " }, default);
            var create = _server.Creates.Single();
            Assert.AreEqual("https://acme.com/tamam", CheckoutServer.Field(create, "successUrl"));
            Assert.AreEqual("https://acme.com/tamam?monaryo_checkout_result=cancelled", CheckoutServer.Field(create, "cancelUrl"));
            Assert.AreEqual("tr", CheckoutServer.Field(create, "locale"));
            var error = Fails(async () => await client.PurchasePackageAsync(await MonthlyOf(client), new PurchaseOptions { SuccessUrl = "/tamam" }, default));
            Assert.AreEqual(MonaryoErrorCode.ValidationFailed, error.Code);
            Assert.AreEqual("invalid", error.Fields["successUrl"]);
        }

        [Test]
        public async Task CancellationEndsTheWaitAndKeepsTheSession()
        {
            var client = await Client();
            var package = await MonthlyOf(client);
            using (var source = new CancellationTokenSource())
            {
                // Bekleme ve istek asılı kalsa da iptal hemen döner.
                _hold = new TaskCompletionSource<bool>().Task;
                var purchase = client.PurchasePackageAsync(package, null, source.Token);
                Assert.IsFalse(purchase.IsCompleted);
                source.Cancel();
                var error = Fails(() => purchase);
                Assert.IsTrue(error.UserCancelled);
            }
            Assert.AreEqual("chk_1", RecordField("checkoutId"));
            _hold = null;
            using (var cancelled = new CancellationTokenSource())
            {
                cancelled.Cancel();
                AssertError(MonaryoErrorCode.PurchaseCancelled, "aborted", () => client.PurchasePackageAsync(package, null, cancelled.Token));
            }

            // Bu arada ödeme yapılmışsa yeniden ödeme istenmez.
            _server.Sessions[0].Status = "completed";
            Assert.AreEqual("sub_1", (await client.PurchasePackageAsync(package)).TransactionIdentifier);
            Assert.AreEqual(1, _server.Creates.Count());
            Assert.AreEqual(1, _opened.Count);
        }

        [Test]
        public async Task ApplicationExitEndsTheWait()
        {
            using (var lifetime = new CancellationTokenSource())
            {
                var client = await Client(platform: Platform(lifetime: lifetime.Token));
                var package = await MonthlyOf(client);
                _onDelay = count =>
                {
                    if (count == 3) lifetime.Cancel();
                };
                Assert.AreEqual(MonaryoErrorCode.PurchaseCancelled, Fails(() => client.PurchasePackageAsync(package)).Code);
            }
        }

        [Test]
        public async Task SecondPurchaseIsRejectedWhileWaiting()
        {
            var client = await Client();
            var package = await MonthlyOf(client);
            using (var source = new CancellationTokenSource())
            {
                _hold = new TaskCompletionSource<bool>().Task;
                var first = client.PurchasePackageAsync(package, null, source.Token);
                Assert.AreEqual(MonaryoErrorCode.PurchaseInProgress, Fails(() => client.PurchasePackageAsync(package)).Code);
                source.Cancel();
                Fails(() => first);
            }
        }

        [Test]
        public async Task OutcomesMapToExistingErrorCodes()
        {
            var client = await Client();
            var package = await MonthlyOf(client);
            var started = _now;
            AssertError(MonaryoErrorCode.PaymentPending, "chk_1", () => client.PurchasePackageAsync(package));
            Assert.AreEqual(TimeSpan.FromMinutes(10), _now - started);
            Assert.AreEqual("chk_1", RecordField("checkoutId"), "bekleyen oturum saklanır");
            _server.Statuses.Enqueue("open");
            _server.Statuses.Enqueue("failed");
            AssertError(MonaryoErrorCode.StoreError, "checkout_failed", () => client.PurchasePackageAsync(package));
            Assert.IsNull(Record);
            _server.Statuses.Enqueue("expired");
            AssertError(MonaryoErrorCode.PurchaseCancelled, "checkout_expired", () => client.PurchasePackageAsync(package));
            Assert.AreEqual(2, _server.Creates.Select(item => item.Headers["Idempotency-Key"]).Distinct().Count());
        }

        [Test]
        public async Task PackageWithoutWebPriceIsStoreNotAvailable()
        {
            var client = await Client();
            await client.GetOfferingsAsync();
            Assert.AreEqual(MonaryoErrorCode.StoreNotAvailable,
                Fails(() => client.PurchasePackageAsync(new Package("$annual", "default", null))).Code);
            Assert.AreEqual(MonaryoErrorCode.ProductNotAvailable,
                Fails(() => client.PurchasePackageAsync(new Package("yok", "default", null))).Code);
            Assert.IsEmpty(_server.Creates);
        }

        [TestCase("javascript:alert(1)", false)]
        [TestCase("http://checkout.example.com/", false)]
        [TestCase("file:///etc/passwd", false)]
        [TestCase("/odeme", false)]
        [TestCase("http://localhost:3000/pay", true)]
        [TestCase("http://127.0.0.1/pay", true)]
        [TestCase("http://[::1]:80/pay", true)]
        [TestCase("https://checkout.example.com/", true)]
        public async Task OnlySafeProviderUrlsAreOpened(string url, bool opened)
        {
            _server.Url = url;
            var client = await Client();
            var package = await MonthlyOf(client);
            var error = Fails(() => client.PurchasePackageAsync(package));
            Assert.AreEqual(opened ? MonaryoErrorCode.PaymentPending : MonaryoErrorCode.UnexpectedResponse, error.Code);
            Assert.AreEqual(opened ? 1 : 0, _opened.Count);
        }

        // MARK: - Idempotency-Key ve kalıcı kayıt

        [Test]
        public async Task KeyIsStoredBeforeTheRequestAndSurvivesRestart()
        {
            string stored = null;
            _server.CreateOverrides.Enqueue(request =>
            {
                stored = RecordField("idempotencyKey");
                return CheckoutServer.Reject(503, "store_unavailable")(request);
            });
            _server.CreateOverrides.Enqueue(CheckoutServer.Reject(429, "rate_limited"));
            _server.CreateOverrides.Enqueue(CheckoutServer.Reject(500, "internal_error"));
            for (var index = 0; index < 3; index++) _server.CreateOverrides.Enqueue(CheckoutServer.Offline);
            for (var index = 0; index < 3; index++) _server.CreateOverrides.Enqueue(CheckoutServer.Reject(429, "rate_limited"));
            var first = await Client();
            var package = await MonthlyOf(first);
            Assert.AreEqual(500, Fails(() => first.PurchasePackageAsync(package)).Status);
            var offline = Fails(() => first.PurchasePackageAsync(package));
            Assert.AreEqual(MonaryoErrorCode.NetworkError, offline.Code);
            Assert.AreEqual(stored, offline.IdempotencyKey);
            Assert.AreEqual(429, Fails(() => first.PurchasePackageAsync(package)).Status);

            // Uygulama yeniden açılır; sunucu ilk isteği işlemiş olabilir.
            _server.Statuses.Enqueue("completed");
            var second = await Client();
            await second.PurchasePackageAsync(await MonthlyOf(second));
            Assert.AreEqual(new[] { stored }, _server.Creates.Select(item => item.Headers["Idempotency-Key"]).Distinct());
            Assert.AreEqual(1, _server.Sessions.Count, "sunucuda tek oturum vardır");
        }

        [Test]
        public async Task InProgressRequestIsRetriedWithTheSameKey()
        {
            for (var index = 0; index < 8; index++) _server.CreateOverrides.Enqueue(CheckoutServer.Reject(409, "checkout_in_progress"));
            var client = await Client();
            var package = await MonthlyOf(client);
            Assert.AreEqual(MonaryoErrorCode.CheckoutInProgress, Fails(() => client.PurchasePackageAsync(package)).Code);
            Assert.AreEqual(6, _server.Creates.Count());
            Assert.IsNotNull(Record);

            _server.Statuses.Enqueue("completed");
            await client.PurchasePackageAsync(package);
            Assert.AreEqual(1, _server.Creates.Select(item => item.Headers["Idempotency-Key"]).Distinct().Count());
        }

        [TestCase("tr-TR", "tr-TR")]
        [TestCase("zh-Hans-CN", "zh-Hans")]
        [TestCase("ca-valencia", "ca")]
        [TestCase("fil-PH", null)]
        [TestCase(null, null)]
        public void BrowserLanguageIsReducedToTheAcceptedForm(string language, string expected)
        {
            Assert.AreEqual(expected, CheckoutUrls.CheckoutLocale(language));
        }

        [Test]
        public async Task UnresolvedKeyIsDroppedAfterADayOrForAnotherBody()
        {
            for (var index = 0; index < 9; index++) _server.CreateOverrides.Enqueue(CheckoutServer.Reject(503, "store_unavailable"));
            var client = await Client();
            var package = await MonthlyOf(client);
            var keys = new List<string>();
            foreach (var options in new[] { null, new PurchaseOptions { Locale = "tr" }, new PurchaseOptions { Locale = "tr" } })
            {
                if (keys.Count == 2) _now = _now.AddHours(25);
                keys.Add(Fails(() => client.PurchasePackageAsync(package, options, default)).IdempotencyKey);
            }
            Assert.AreEqual(3, keys.Distinct().Count());
        }

        [Test]
        public async Task DefinitiveRejectionReleasesTheKeyAndBuyerIsNeverStored()
        {
            _server.CreateOverrides.Enqueue(CheckoutServer.Reject(422, "buyer_required", "{\"phone\":\"required\"}"));
            foreach (var pair in new[] { (409, "already_subscribed"), (422, "return_url_not_allowed"), (409, "web_payments_not_configured") })
                _server.CreateOverrides.Enqueue(CheckoutServer.Reject(pair.Item1, pair.Item2));
            var client = await Client();
            var package = await MonthlyOf(client);
            var error = Fails(() => client.PurchasePackageAsync(package));
            Assert.AreEqual(MonaryoErrorCode.BuyerRequired, error.Code);
            Assert.AreEqual("required", error.Fields["phone"]);
            Assert.IsNull(Record);
            foreach (var code in new[] { MonaryoErrorCode.AlreadySubscribed, MonaryoErrorCode.ReturnUrlNotAllowed, MonaryoErrorCode.WebPaymentsNotConfigured })
                Assert.AreEqual(code, Fails(() => client.PurchasePackageAsync(package)).Code);

            var buyer = new CheckoutBuyer { Email = " ada@example.com ", Phone = "", IdentityNumber = "11111111111" };
            AssertError(MonaryoErrorCode.PaymentPending, "chk_1", () => client.PurchasePackageAsync(package, new PurchaseOptions { Buyer = buyer }, default));
            StringAssert.Contains("\"buyer\":{\"email\":\"ada@example.com\",\"identityNumber\":\"11111111111\"}", _server.Creates.Last().Body);
            StringAssert.DoesNotContain("ada@", Record);
            StringAssert.DoesNotContain("11111111111", Record);
        }

        [Test]
        public async Task CouponCodeIsTrimmedOmittedWhenEmptyAndItsErrorIsCarried()
        {
            _server.CreateOverrides.Enqueue(CheckoutServer.Reject(422, "coupon_expired"));
            var client = await Client();
            var package = await MonthlyOf(client);
            var error = Fails(() => client.PurchasePackageAsync(package, new PurchaseOptions { CouponCode = " yaz25 " }, default));
            Assert.AreEqual(MonaryoErrorCode.CouponExpired, error.Code);
            StringAssert.Contains("\"couponCode\":\"yaz25\"", _server.Creates.Last().Body);
            Assert.IsNull(Record);

            AssertError(MonaryoErrorCode.PaymentPending, "chk_1", () => client.PurchasePackageAsync(package, new PurchaseOptions { CouponCode = "   " }, default));
            StringAssert.DoesNotContain("couponCode", _server.Creates.Last().Body);
        }

        [Test]
        public async Task ExpiredOrMissingSessionGetsANewKey()
        {
            var client = await Client();
            var package = await MonthlyOf(client);
            Fails(() => client.PurchasePackageAsync(package));
            _server.Sessions[0].Status = "expired";
            Fails(() => client.PurchasePackageAsync(package));
            _server.Sessions[1].Owner = "user_7";
            Fails(() => client.PurchasePackageAsync(package));
            Assert.AreEqual(3, _server.Creates.Select(item => item.Headers["Idempotency-Key"]).Distinct().Count());
        }

        [Test]
        public async Task ReplayedCreateResponseIsConfirmedWithRead()
        {
            // Aynı anahtarın yinelenen yanıtı tamamlanmış görünebilir ama abone taşımaz: sayfa açılmadan durum sorulur.
            for (var index = 0; index < 3; index++) _server.CreateOverrides.Enqueue(CheckoutServer.Offline);
            var client = await Client();
            var package = await MonthlyOf(client);
            Fails(() => client.PurchasePackageAsync(package));
            _server.Sessions[0].Status = "completed";
            Assert.AreEqual("sub_1", (await client.PurchasePackageAsync(package)).TransactionIdentifier);
            Assert.IsEmpty(_opened);
            Assert.AreEqual(1, _server.Reads.Count());
        }

        [Test]
        public async Task CorruptRecordIsIgnored()
        {
            _store.Set(CheckoutController.StoreKey, "{bozuk");
            var client = await Client();
            Assert.IsNull(await client.ResumeCheckoutAsync());
            Assert.IsNull(Record);
        }

        [Test]
        public async Task LogOutForgetsTheSession()
        {
            var client = await Client();
            var package = await MonthlyOf(client);
            Fails(() => client.PurchasePackageAsync(package));
            Assert.IsNotNull(Record);
            await client.LogOutAsync();
            Assert.IsNull(Record);
            Assert.IsNull(await client.ResumeCheckoutAsync());
        }

        [Test]
        public async Task StaleCustomerInfoDoesNotOverwriteNewEntitlements()
        {
            var client = await Client();
            var package = await MonthlyOf(client);
            var held = new TaskCompletionSource<HttpResponseData>();
            _server.HeldSubscriber = held;
            var stale = client.GetCustomerInfoAsync(true);
            _server.Statuses.Enqueue("completed");
            await client.PurchasePackageAsync(package);
            held.SetResult(new HttpResponseData(200,
                "{\"subscriber\":" + CheckoutServer.Subscriber("user_42", "2029-12-31T23:59:59Z", "[]") + "}"));
            Assert.AreEqual(4, (await stale).Subscriptions.Count);
            Assert.AreEqual(4, client.CachedCustomerInfo.Subscriptions.Count);
            Assert.AreEqual(4, (await client.GetCustomerInfoAsync(false)).Subscriptions.Count);
        }

        // MARK: - WebGL, aynı sekme

        [Test]
        public async Task RedirectNavigatesAndResumeReturnsTheResult()
        {
            _browser = new FakeBrowser();
            _hold = new TaskCompletionSource<bool>().Task;
            var client = await Client();
            _ = client.PurchasePackageAsync(await MonthlyOf(client));
            Assert.AreEqual(new[] { CheckoutServer.CheckoutUrl }, _browser.Navigations);
            Assert.AreEqual("chk_1", _browser.ListeningTo);
            var create = _server.Creates.Single();
            Assert.AreEqual(FakeBrowser.Page, CheckoutServer.Field(create, "successUrl"));
            Assert.AreEqual("https://app.acme.com/oyun?kampanya=1&ad=%C5%9F&monaryo_checkout_result=cancelled#paketler", CheckoutServer.Field(create, "cancelUrl"));
            Assert.AreEqual("tr-TR", CheckoutServer.Field(create, "locale"));

            // Sayfa dönüş adresiyle yeniden açılır; bildirim henüz gelmemiştir.
            _hold = null;
            _server.Statuses.Enqueue("processing");
            _server.Statuses.Enqueue("completed");
            _browser = new FakeBrowser { Href = "https://app.acme.com/oyun?kampanya=1&ad=%C5%9F&monaryo_checkout=chk_1#paketler" };
            var back = await Client();
            var result = await back.ResumeCheckoutAsync();
            Assert.AreEqual(ResumeCheckoutStatus.Completed, result.Status);
            Assert.AreEqual("sub_1", result.Purchase.TransactionIdentifier);
            Assert.AreEqual("user_42", result.CustomerInfo.AppUserId);
            Assert.AreEqual(CheckoutStatus.Completed, result.Checkout.Status);
            Assert.AreEqual(new DateTime(2026, 12, 13, 11, 0, 0, DateTimeKind.Utc), result.Checkout.ExpiresAt);
            Assert.AreEqual(4, back.CachedCustomerInfo.Subscriptions.Count, "Configure sırasında kendiliğinden işlenir");
            Assert.AreEqual(FakeBrowser.Page, _browser.Href, "dönüş parametresi adres çubuğundan kaldırılır");
            Assert.IsNull(Record);
            var reads = _server.Reads.Count();
            Assert.AreEqual(ResumeCheckoutStatus.Completed, (await back.ResumeCheckoutAsync()).Status, "ikinci çağrı aynı sonucu verir");
            Assert.AreEqual(reads, _server.Reads.Count());
        }

        [Test]
        public async Task ReturnParameterIsNotProofOfPayment()
        {
            _browser = new FakeBrowser { Href = "https://app.acme.com/tamam?monaryo_checkout=chk_sahte" };
            Assert.IsNull(await (await Client()).ResumeCheckoutAsync());
            Assert.AreEqual("https://app.acme.com/tamam", _browser.Href);

            _server.Add("open");
            _browser = new FakeBrowser { Href = "https://app.acme.com/tamam?monaryo_checkout=chk_1" };
            var started = _now;
            var waiting = await (await Client()).ResumeCheckoutAsync();
            Assert.AreEqual(ResumeCheckoutStatus.Pending, waiting.Status);
            Assert.IsNull(waiting.Purchase);
            Assert.GreaterOrEqual(_now - started, TimeSpan.FromMinutes(10));

            _server.Add("completed", "user_7");
            _browser = new FakeBrowser { Href = "https://app.acme.com/?monaryo_checkout=chk_2" };
            Assert.IsNull(await (await Client()).ResumeCheckoutAsync(), "başka aboneye ait oturum sonuç vermez");

            var reads = _server.Reads.Count();
            _browser = new FakeBrowser { Href = "https://app.acme.com/?monaryo_checkout=..%2Fkeys" };
            Assert.IsNull(await (await Client()).ResumeCheckoutAsync());
            Assert.AreEqual(reads, _server.Reads.Count());
        }

        [TestCase("open", ResumeCheckoutStatus.Cancelled)]
        [TestCase("completed", ResumeCheckoutStatus.Completed)]
        [TestCase("expired", ResumeCheckoutStatus.Expired)]
        [TestCase("failed", ResumeCheckoutStatus.Failed)]
        public async Task CancelReturnIsAlwaysConfirmedByTheServer(string status, ResumeCheckoutStatus expected)
        {
            _server.Add(status);
            _browser = new FakeBrowser { Href = "https://app.acme.com/?monaryo_checkout=chk_1&monaryo_checkout_result=cancelled" };
            Assert.AreEqual(expected, (await (await Client()).ResumeCheckoutAsync()).Status);
            Assert.AreEqual("https://app.acme.com/", _browser.Href);
        }

        [Test]
        public async Task BackNavigationCancelsTheRedirect()
        {
            _browser = new FakeBrowser();
            var client = await Client();
            var package = await MonthlyOf(client);
            _onDelay = count => _browser.IsAbandoned = count == 2;
            AssertError(MonaryoErrorCode.PurchaseCancelled, "cancelled", () => client.PurchasePackageAsync(package));
            Assert.IsNull(_browser.ListeningTo);
        }

        [Test]
        public async Task StoppedRedirectCanBeReplaced()
        {
            _browser = new FakeBrowser();
            _hold = new TaskCompletionSource<bool>().Task;
            var client = await Client();
            var package = await MonthlyOf(client);
            var first = client.PurchasePackageAsync(package);
            _hold = null;
            _server.Statuses.Enqueue("open");
            _server.Statuses.Enqueue("completed");
            Assert.AreEqual("sub_1", (await client.PurchasePackageAsync(package)).TransactionIdentifier);
            Assert.IsTrue(Fails(() => first).UserCancelled);
            Assert.AreEqual(1, _server.Creates.Count());
        }

        [Test]
        public async Task InterruptedSessionIsQueriedOnceAtStartup()
        {
            var first = await Client();
            var package = await MonthlyOf(first);
            Fails(() => first.PurchasePackageAsync(package));
            var reads = _server.Reads.Count();
            var delays = _delays;
            var second = await Client();
            Assert.AreEqual(reads + 1, _server.Reads.Count());
            Assert.AreEqual(ResumeCheckoutStatus.Pending, (await second.ResumeCheckoutAsync()).Status);
            Assert.AreEqual(delays, _delays, "uygulama bekletilmez");
            _server.Sessions[0].Status = "completed";
            Assert.AreEqual(ResumeCheckoutStatus.Completed, (await second.ResumeCheckoutAsync()).Status);
        }

        [Test]
        public async Task IdentityChangeDuringPaymentReadsTheCurrentUser()
        {
            var first = await Client(appUserId: "user_old");
            var package = await MonthlyOf(first);
            Fails(() => first.PurchasePackageAsync(package));
            _server.Sessions[0].Status = "completed";
            var result = await (await Client()).ResumeCheckoutAsync();
            Assert.AreEqual(ResumeCheckoutStatus.Completed, result.Status);
            Assert.AreEqual("user_42", result.CustomerInfo.AppUserId);
            StringAssert.DoesNotContain("user_old", _store.Get(ManagedPlatform.CustomerInfoKey));
        }

        [Test]
        public async Task NonHttpPageNeedsSuccessUrl()
        {
            _browser = new FakeBrowser { Href = "file:///oyun/index.html" };
            var client = await Client();
            var package = await MonthlyOf(client);
            Assert.AreEqual(MonaryoErrorCode.ConfigurationError, Fails(() => client.PurchasePackageAsync(package)).Code);
            Assert.IsEmpty(_server.Creates);
        }

        // MARK: - WebGL, yeni pencere

        [Test]
        public async Task PopupOpensBeforeTheRequestAndWaitsInPlace()
        {
            _browser = new FakeBrowser();
            var client = await Client(configuration => configuration.CheckoutMode = CheckoutMode.Popup);
            var package = await MonthlyOf(client);
            var openedBeforeRequest = false;
            _server.CreateOverrides.Enqueue(request =>
            {
                openedBeforeRequest = _browser.PopupOpenCount == 1;
                return CheckoutServer.Reject(503, "store_unavailable")(request);
            });
            foreach (var status in new[] { "open", "processing", "completed" }) _server.Statuses.Enqueue(status);
            await client.PurchasePackageAsync(package);
            Assert.IsTrue(openedBeforeRequest);
            Assert.AreEqual(CheckoutServer.CheckoutUrl, _browser.PopupUrl);
            Assert.IsTrue(_browser.IsPopupClosed, "pencere sonuçtan sonra kapatılır");
            Assert.IsEmpty(_browser.Navigations);
            Assert.IsNull(_browser.ListeningTo);
            var create = _server.Creates.Last();
            StringAssert.EndsWith("&monaryo_checkout_popup=1#paketler", CheckoutServer.Field(create, "successUrl"));
            StringAssert.Contains("monaryo_checkout_result=cancelled&monaryo_checkout_popup=1", CheckoutServer.Field(create, "cancelUrl"));
        }

        [Test]
        public async Task BlockedPopupFallsBackToRedirect()
        {
            _browser = new FakeBrowser { PopupAllowed = false };
            var client = await Client();
            var package = await MonthlyOf(client);
            _server.Statuses.Enqueue("completed");
            await client.PurchasePackageAsync(package, new PurchaseOptions { CheckoutMode = CheckoutMode.Popup }, default);
            Assert.AreEqual(new[] { CheckoutServer.CheckoutUrl }, _browser.Navigations);
            Assert.AreEqual(FakeBrowser.Page, CheckoutServer.Field(_server.Creates.Single(), "successUrl"));
        }

        [Test]
        public async Task ClosedPopupIsCancellationOnlyWithFocusAndTwoOpenReads()
        {
            _browser = new FakeBrowser { HasFocus = false };
            var client = await Client(configuration => configuration.CheckoutMode = CheckoutMode.Popup);
            var package = await MonthlyOf(client);
            _onDelay = count =>
            {
                _browser.IsPopupClosed = count >= 2;
                _browser.HasFocus = count >= 10;
            };
            AssertError(MonaryoErrorCode.PurchaseCancelled, "cancelled", () => client.PurchasePackageAsync(package));
            Assert.AreEqual(11, _delays, "COOP nedeniyle kapalı görünen pencere odak dönene kadar vazgeçme sayılmaz");
        }

        [Test]
        public async Task ReturnPageInsidePopupNotifiesTheOpener()
        {
            _server.Add("open");
            _browser = new FakeBrowser
            {
                Href = "https://app.acme.com/?monaryo_checkout=chk_1&monaryo_checkout_result=cancelled&monaryo_checkout_popup=1",
            };
            await Client();
            Assert.AreEqual("chk_1:True", _browser.FinishedPopup);
            Assert.AreEqual("https://app.acme.com/", _browser.Href);
        }

        // MARK: - İmza doğrulama

        [Test]
        public async Task EnforcedModeRejectsUnsignedCheckoutAndKeepsTheKey()
        {
            var seed = Convert.FromBase64String(SignatureVectors.TestSeed);
            var sign = true;
            _server.Wrap = (request, response) => sign ? TestSigner.Response(request, response.Status, response.Body, seed, _now) : response;
            var client = await Client(configuration =>
            {
                configuration.EntitlementVerification = EntitlementVerificationMode.Enforced;
                configuration.SigningPublicKeys.Add(SignatureVectors.PublicKey);
            });
            var package = await MonthlyOf(client);
            sign = false;
            Assert.AreEqual(MonaryoErrorCode.SignatureVerificationFailed, Fails(() => client.PurchasePackageAsync(package)).Code);
            _server.CreateOverrides.Enqueue(CheckoutServer.Reject(409, "already_subscribed"));
            Assert.AreEqual(MonaryoErrorCode.SignatureVerificationFailed, Fails(() => client.PurchasePackageAsync(package)).Code);
            Assert.IsEmpty(_opened);
            Assert.IsNotNull(Record);
            Assert.IsTrue(_server.Creates.All(item => item.Headers.ContainsKey(ResponseSignature.HeaderNonce)));
            sign = true;
            _server.Statuses.Enqueue("completed");
            Assert.AreEqual(VerificationResult.Verified, (await client.PurchasePackageAsync(package)).CustomerInfo.Verification);
            Assert.AreEqual(1, _server.Creates.Select(item => item.Headers["Idempotency-Key"]).Distinct().Count());
        }

        // MARK: - Satın alma denemesi olayları (sözleşme 3.6.1)

        private List<IDictionary<string, object>> Events => _server.Events.Sent;

        private static string[] Types(IEnumerable<IDictionary<string, object>> events) => events.Select(item => (string)item["type"]).ToArray();

        [Test]
        public async Task CompletedCheckoutReportsTheProviderAsStore()
        {
            _server.Statuses.Enqueue("completed");
            var client = await Client();
            await client.PurchasePackageAsync(await MonthlyOf(client));
            var sent = Events.Single();
            Assert.AreEqual("purchase_completed", sent["type"]);
            Assert.AreEqual("stripe", sent["store"]);
            Assert.AreEqual("premium_monthly", sent["productId"]);
            Assert.AreEqual("default", sent["offeringId"]);
            Assert.AreEqual(Monthly, sent["packageId"]);
            Assert.AreEqual("user_42", sent["appUserId"]);
            Assert.IsFalse(sent.ContainsKey("errorCode"));
            Assert.IsNull(_store.Get(PurchaseAttemptEventQueue.StoreKey));
            Assert.AreEqual(1, _server.Creates.Count(), "olay isteği ödeme isteklerine karışmaz");
        }

        [TestCase("paddle")]
        [TestCase("iyzico")]
        public async Task OtherProvidersAreReportedUnderTheirOwnStore(string provider)
        {
            _server.WebJson = CheckoutServer.Web.Replace("\"stripe\"", "\"" + provider + "\"");
            _server.Statuses.Enqueue("completed");
            var client = await Client();
            await client.PurchasePackageAsync(await MonthlyOf(client));
            Assert.AreEqual(provider, Events.Single()["store"]);
        }

        [Test]
        public async Task UnknownProviderSendsNoEvent()
        {
            _server.WebJson = CheckoutServer.Web.Replace("\"stripe\"", "\"mollie\"");
            _server.Statuses.Enqueue("completed");
            var client = await Client();
            await client.PurchasePackageAsync(await MonthlyOf(client));
            Assert.IsEmpty(_server.Events.Requests, "sunucunun tanımadığı mağaza olayı reddettirirdi");
        }

        [Test]
        public async Task EachCheckoutAttemptReportsItsOutcomeOnce()
        {
            var client = await Client();
            var package = await MonthlyOf(client);
            Fails(() => client.PurchasePackageAsync(package));
            _server.Statuses.Enqueue("open");
            _server.Statuses.Enqueue("failed");
            Fails(() => client.PurchasePackageAsync(package));
            _server.Statuses.Enqueue("expired");
            Fails(() => client.PurchasePackageAsync(package));
            CollectionAssert.AreEqual(new[] { "purchase_pending", "purchase_failed", "purchase_cancelled" }, Types(Events));
            Assert.AreEqual("store_problem", Events[1]["errorCode"]);
            Assert.IsFalse(Events[0].ContainsKey("errorCode"));
            Assert.IsFalse(Events[2].ContainsKey("errorCode"));
            Assert.AreEqual(3, Events.Select(item => (string)item["id"]).Distinct().Count());
        }

        [Test]
        public async Task CancellationAndServerRejectionAreReported()
        {
            var client = await Client();
            var package = await MonthlyOf(client);
            using (var source = new CancellationTokenSource())
            {
                _hold = new TaskCompletionSource<bool>().Task;
                var purchase = client.PurchasePackageAsync(package, null, source.Token);
                source.Cancel();
                Assert.AreEqual(PurchaseFailureReason.Cancelled, Fails(() => purchase).FailureReason);
            }
            _hold = null;
            Assert.AreEqual("purchase_cancelled", Events.Single()["type"]);

            _server.Sessions[0].Status = "expired";
            _server.CreateOverrides.Enqueue(CheckoutServer.Reject(422, "product_not_configured"));
            Fails(() => client.PurchasePackageAsync(package));
            Assert.AreEqual("purchase_failed", Events.Last()["type"]);
            Assert.AreEqual("product_not_configured", Events.Last()["errorCode"], "Monaryo'nun reddinde sunucunun kendi kodu");
        }

        [Test]
        public async Task PreconditionsBeforeTheCheckoutReportNothing()
        {
            var client = await Client();
            var package = await MonthlyOf(client);
            Fails(() => client.PurchasePackageAsync(package, new PurchaseOptions { SuccessUrl = "/tamam" }, default));
            Fails(() => client.PurchasePackageAsync(new Package("$annual", "default", null)));
            using (var cancelled = new CancellationTokenSource())
            {
                cancelled.Cancel();
                Fails(() => client.PurchasePackageAsync(package, null, cancelled.Token));
            }
            Assert.IsEmpty(_server.Events.Requests);
        }

        [Test]
        public async Task RedirectedPaymentIsReportedOnceOnReturn()
        {
            _browser = new FakeBrowser();
            _hold = new TaskCompletionSource<bool>().Task;
            var client = await Client();
            _ = client.PurchasePackageAsync(await MonthlyOf(client));
            Assert.IsEmpty(_server.Events.Requests, "sayfa ödemeye gitti; sonuç henüz bilinmiyor");

            _hold = null;
            _server.Statuses.Enqueue("completed");
            _browser = new FakeBrowser { Href = "https://app.acme.com/oyun?monaryo_checkout=chk_1" };
            var back = await Client();
            Assert.AreEqual(ResumeCheckoutStatus.Completed, (await back.ResumeCheckoutAsync()).Status);
            Assert.AreEqual(ResumeCheckoutStatus.Completed, (await back.ResumeCheckoutAsync()).Status);
            var sent = Events.Single();
            Assert.AreEqual("purchase_completed", sent["type"]);
            Assert.AreEqual("stripe", sent["store"]);
            Assert.AreEqual("premium_monthly", sent["productId"]);
            Assert.AreEqual("default", sent["offeringId"], "paket bağlamı saklanan oturumdan gelir");
            Assert.AreEqual(Monthly, sent["packageId"]);
        }

        [Test]
        public async Task PendingSessionIsNotReportedAgainUntilItCompletes()
        {
            var first = await Client();
            var package = await MonthlyOf(first);
            Fails(() => first.PurchasePackageAsync(package));
            CollectionAssert.AreEqual(new[] { "purchase_pending" }, Types(Events));

            // Uygulama yeniden açılır: süren ödeme yeni bir sonuç değildir.
            var second = await Client();
            Assert.AreEqual(ResumeCheckoutStatus.Pending, (await second.ResumeCheckoutAsync()).Status);
            Assert.AreEqual(1, Events.Count);
            _server.Sessions[0].Status = "completed";
            Assert.AreEqual(ResumeCheckoutStatus.Completed, (await second.ResumeCheckoutAsync()).Status);
            Assert.AreEqual(ResumeCheckoutStatus.Completed, (await second.ResumeCheckoutAsync()).Status);
            CollectionAssert.AreEqual(new[] { "purchase_pending", "purchase_completed" }, Types(Events));
            Assert.AreEqual(Monthly, Events[1]["packageId"]);
        }

        [Test]
        public async Task ObserverModeSendsNoCheckoutEvents()
        {
            _server.Statuses.Enqueue("completed");
            var client = await Client(configuration => configuration.ObserverMode = true);
            await client.PurchasePackageAsync(await MonthlyOf(client));
            Assert.IsEmpty(_server.Events.Requests);
        }

        [Test]
        public void ServerCodesAreKnown()
        {
            foreach (var code in new[]
                     {
                         "return_url_not_allowed", "buyer_required", "already_subscribed", "web_payments_not_configured", "checkout_not_found",
                         "checkout_in_progress", "checkout_rejected", "secret_key_only", "no_web_subscription",
                         "coupon_invalid", "coupon_expired", "coupon_limit_reached", "coupon_customer_limit", "coupon_not_applicable",
                         "coupon_currency_mismatch", "coupon_amount_too_high", "coupon_provider_unsupported", "coupon_duration_unsupported",
                         "coupon_trial_unsupported", "coupon_provider_permission",
                     })
                Assert.AreEqual(code, MonaryoErrorCode.Normalize(code, 422));
        }

        [Test]
        public void ExistingOverloadsStayUnambiguous()
        {
            Monaryo.PlatformOverride = _ => new FakePlatform();
            Monaryo.Configure(new MonaryoConfiguration("mpk_test"));
            Assert.DoesNotThrowAsync(() => Monaryo.PurchasePackageAsync(new Package("$annual", "default", null), null));
            Assert.DoesNotThrowAsync(() => Monaryo.PurchasePackageAsync(new Package("$annual", "default", null), null, CancellationToken.None));
            Assert.DoesNotThrowAsync(async () => Assert.IsNull(await Monaryo.ResumeCheckoutAsync()));
            Monaryo.ResetForTests();
        }
    }
}
