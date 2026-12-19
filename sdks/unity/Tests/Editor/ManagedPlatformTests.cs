using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using NUnit.Framework;

namespace MonaryoSdk.Tests
{
    public class ManagedPlatformTests : ContextFreeFixture
    {
        private const string Subscriber = "{\"subscriber\":" + Fixtures.CustomerInfo + "}";
        private RecordingTransport _transport;
        private MemoryKeyValueStore _store;
        private DateTime _now;
        private List<TimeSpan> _delays;

        [SetUp]
        public void SetUp()
        {
            _transport = new RecordingTransport();
            _store = new MemoryKeyValueStore();
            _now = new DateTime(2026, 12, 12, 9, 30, 0, DateTimeKind.Utc);
            _delays = new List<TimeSpan>();
        }

        private ManagedPlatform Create(bool useTestStore = true, string platform = "ios")
        {
            return new ManagedPlatform(_transport, _store, platform, useTestStore, () => _now, delay =>
            {
                _delays.Add(delay);
                return Task.CompletedTask;
            });
        }

        private async Task<ManagedPlatform> Configured(string appUserId = "user_42", bool useTestStore = true, string platform = "ios")
        {
            var managed = Create(useTestStore, platform);
            await managed.ConfigureAsync(new PlatformConfiguration("mpk_test", appUserId, null, new List<string>()));
            return managed;
        }

        [Test]
        public async Task SendsContractHeadersAndEscapesUserId()
        {
            var managed = Create();
            await managed.ConfigureAsync(new PlatformConfiguration("mpk_test", "a@b:c", "http://localhost:8080", new List<string>()));
            _transport.Respond(200, Subscriber);
            await managed.GetCustomerInfoAsync(false);
            var request = _transport.Requests.Single();
            Assert.AreEqual("GET", request.Method);
            Assert.AreEqual("http://localhost:8080/sdk/v1/subscribers/a%40b%3Ac", request.Url);
            Assert.AreEqual("Bearer mpk_test", request.Headers["Authorization"]);
            Assert.AreEqual("unity/" + MonaryoVersion.Value, request.Headers["X-Monaryo-SDK"]);
            Assert.AreEqual("ios", request.Headers["X-Monaryo-Platform"]);
            Assert.IsNull(request.Body);
        }

        [Test]
        public void UnknownPlatformHeaderFallsBackToWeb()
        {
            var managed = Create(platform: "standalone");
            Assert.IsNull(managed.PushTokenAttributeKey);
            Assert.IsFalse(managed.SupportsAttConsent);
            Assert.AreEqual("$gpsAdId", Create(platform: "android").AdvertisingIdAttributeKey);
        }

        [Test]
        public async Task GetFlowDownloadsTheDocumentAsSent()
        {
            var managed = await Configured();
            _transport.Requests.Clear();
            _transport.Respond(200, "{\"flow\":{\"id\":\"onboarding\",\"version\":4,\"document\":{\"schemaVersion\":1,\"x-future\":[1,2]}}}");
            var flow = ModelParser.ParseFlow(await managed.GetFlowAsync("onboarding"));
            var request = _transport.Requests.Single();
            Assert.AreEqual("GET", request.Method);
            StringAssert.EndsWith("/sdk/v1/flows/onboarding", request.Url);
            Assert.AreEqual(4, flow.Version);
            StringAssert.Contains("\"x-future\":[1,2]", flow.DocumentJson);

            _transport.Respond(404, "{\"status\":404,\"code\":\"flow_not_found\",\"title\":\"Not Found\",\"detail\":\"\",\"trace_id\":\"t\"}");
            var missing = Assert.ThrowsAsync<MonaryoException>(() => managed.GetFlowAsync("missing"));
            Assert.AreEqual(MonaryoErrorCode.FlowNotFound, missing.Code);
        }

        [Test]
        public async Task AnonymousIdIsGeneratedAndPersisted()
        {
            var first = await Configured(null);
            var id = await first.GetAppUserIdAsync();
            Assert.IsTrue(Validation.IsAnonymousId(id));
            Assert.IsTrue(await first.IsAnonymousAsync());
            var second = await Configured(null);
            Assert.AreEqual(id, await second.GetAppUserIdAsync());
        }

        [Test]
        public void OperationsBeforeConfigureFail()
        {
            var error = Assert.ThrowsAsync<MonaryoException>(() => Create().GetCustomerInfoAsync(false));
            Assert.AreEqual(MonaryoErrorCode.NotConfigured, error.Code);
        }

        [Test]
        public async Task CustomerInfoIsCachedForFiveMinutes()
        {
            var managed = await Configured();
            var notifications = 0;
            managed.CustomerInfoChanged += _ => notifications++;
            _transport.Respond(200, Subscriber).Respond(200, Subscriber);
            await managed.GetCustomerInfoAsync(false);
            _now = _now.AddMinutes(4);
            await managed.GetCustomerInfoAsync(false);
            Assert.AreEqual(1, _transport.Requests.Count);
            _now = _now.AddMinutes(2);
            await managed.GetCustomerInfoAsync(false);
            Assert.AreEqual(2, _transport.Requests.Count);
            Assert.AreEqual(2, notifications);
        }

        [Test]
        public async Task ForceRefreshSkipsCacheAndOfflineFallsBackToCache()
        {
            var managed = await Configured();
            _transport.Respond(200, Subscriber).Fail(new MonaryoException(MonaryoErrorCode.NetworkError, "kapalı"));
            await managed.GetCustomerInfoAsync(false);
            var cached = await managed.GetCustomerInfoAsync(true);
            Assert.AreEqual(2, _transport.Requests.Count);
            Assert.AreEqual("user_42", ModelParser.ParseCustomerInfo(cached).AppUserId);
        }

        [Test]
        public async Task ExpiredEntitlementClosesWhenCacheIsOlderThanThreeDays()
        {
            var managed = await Configured();
            _transport.Respond(200, Subscriber);
            var premium = ModelParser.ParseCustomerInfo(await managed.GetCustomerInfoAsync(false)).Entitlements["premium"];
            Assert.IsTrue(premium.IsActive);
            _transport.Fail(new MonaryoException(MonaryoErrorCode.NetworkError, "kapalı"))
                .Fail(new MonaryoException(MonaryoErrorCode.NetworkError, "kapalı"));
            // Hak hâlâ geçerliyken kaydın yaşı önemsizdir.
            _now = premium.ExpiresAt.Value.AddSeconds(-1);
            Assert.IsTrue(ModelParser.ParseCustomerInfo(await managed.GetCustomerInfoAsync(true)).Entitlements["premium"].IsActive);
            _now = premium.ExpiresAt.Value.AddSeconds(1);
            Assert.IsFalse(ModelParser.ParseCustomerInfo(await managed.GetCustomerInfoAsync(true)).Entitlements["premium"].IsActive);
        }

        [Test]
        public async Task NonTransientErrorsAreNotMaskedByCache()
        {
            var managed = await Configured();
            _transport.Respond(200, Subscriber).Respond(401, "{\"status\":401,\"code\":\"invalid_api_key\",\"title\":\"Unauthorized\"}");
            await managed.GetCustomerInfoAsync(false);
            var error = Assert.ThrowsAsync<MonaryoException>(() => managed.GetCustomerInfoAsync(true));
            Assert.AreEqual(MonaryoErrorCode.InvalidApiKey, error.Code);
            Assert.AreEqual(401, error.Status);
        }

        [Test]
        public async Task RetriesTransientStatusesWithBackoff()
        {
            var managed = await Configured();
            _transport.Respond(503, "").Respond(429, "{}", "2").Respond(200, Subscriber);
            await managed.GetCustomerInfoAsync(false);
            Assert.AreEqual(3, _transport.Requests.Count);
            Assert.AreEqual(2, _delays.Count);
            Assert.That(_delays[0].TotalMilliseconds, Is.InRange(500, 625));
            Assert.That(_delays[1].TotalSeconds, Is.EqualTo(2).Within(0.001));
        }

        [Test]
        public async Task StopsAfterThreeAttempts()
        {
            var managed = await Configured();
            _transport.Respond(502, "").Respond(502, "").Respond(502, "{\"code\":\"store_unavailable\",\"status\":502,\"trace_id\":\"t1\"}");
            var error = Assert.ThrowsAsync<MonaryoException>(() => managed.GetCustomerInfoAsync(false));
            Assert.AreEqual(3, _transport.Requests.Count);
            Assert.AreEqual(MonaryoErrorCode.StoreUnavailable, error.Code);
            Assert.AreEqual("t1", error.TraceId);
            Assert.IsTrue(error.IsRetryable);
        }

        [Test]
        public async Task DoesNotRetryClientErrorsAndMapsFields()
        {
            var managed = await Configured();
            _transport.Respond(422, "{\"status\":422,\"code\":\"validation_failed\",\"title\":\"Unprocessable Entity\",\"detail\":\"\"," +
                                    "\"fields\":{\"appUserId\":\"required\"},\"trace_id\":\"6a94\"}");
            var error = Assert.ThrowsAsync<MonaryoException>(() => managed.GetCustomerInfoAsync(false));
            Assert.AreEqual(1, _transport.Requests.Count);
            Assert.AreEqual(MonaryoErrorCode.ValidationFailed, error.Code);
            Assert.AreEqual("required", error.Fields["appUserId"]);
            Assert.AreEqual("6a94", error.TraceId);
            Assert.IsNull(error.Detail);
        }

        [Test]
        public async Task NetworkExceptionsBecomeNetworkError()
        {
            var managed = await Configured();
            _transport.Fail(new InvalidOperationException("soket"));
            var error = Assert.ThrowsAsync<MonaryoException>(() => managed.GetCustomerInfoAsync(false));
            Assert.AreEqual(MonaryoErrorCode.NetworkError, error.Code);
        }

        [Test]
        public async Task InvalidSuccessBodyIsUnexpectedResponse()
        {
            var managed = await Configured();
            _transport.Respond(200, "<html>");
            Assert.AreEqual(MonaryoErrorCode.UnexpectedResponse,
                Assert.ThrowsAsync<MonaryoException>(() => managed.GetCustomerInfoAsync(false)).Code);
        }

        [Test]
        public async Task LogInIdentifiesAndSwitchesUser()
        {
            var anonymous = await Configured(null);
            var anonymousId = await anonymous.GetAppUserIdAsync();
            _transport.Respond(200, "{\"subscriber\":" + Fixtures.CustomerInfo + ",\"created\":true}");
            var result = ModelParser.ParseLogInResult(await anonymous.LogInAsync("user_42"));
            Assert.IsTrue(result.Created);
            var request = _transport.Requests.Single();
            Assert.AreEqual("POST", request.Method);
            StringAssert.EndsWith("/sdk/v1/subscribers/" + Uri.EscapeDataString(anonymousId) + "/identify", request.Url);
            Assert.AreEqual("{\"newAppUserId\":\"user_42\"}", request.Body);
            Assert.AreEqual("user_42", await anonymous.GetAppUserIdAsync());
            Assert.AreEqual("user_42", _store.Get(ManagedPlatform.AppUserIdKey));
            // logIn yanıtı önbelleğe yazıldı: ikinci okuma ağa gitmez.
            await anonymous.GetCustomerInfoAsync(false);
            Assert.AreEqual(1, _transport.Requests.Count);
        }

        [Test]
        public async Task LogInWithSameUserDoesNotIdentify()
        {
            var managed = await Configured();
            _transport.Respond(200, Subscriber);
            var result = ModelParser.ParseLogInResult(await managed.LogInAsync("user_42"));
            Assert.IsFalse(result.Created);
            StringAssert.DoesNotContain("identify", _transport.Requests.Single().Url);
        }

        [Test]
        public async Task LogOutCreatesNewAnonymousIdAndClearsCache()
        {
            var managed = await Configured();
            _transport.Respond(200, Subscriber).Respond(200, Subscriber);
            await managed.GetCustomerInfoAsync(false);
            await managed.LogOutAsync();
            var id = await managed.GetAppUserIdAsync();
            Assert.IsTrue(Validation.IsAnonymousId(id));
            StringAssert.EndsWith(Uri.EscapeDataString(id), _transport.Requests[1].Url);
        }

        [Test]
        public async Task TestStoreOfferingsExposeUnpricedProducts()
        {
            var managed = await Configured();
            _transport.Respond(200, Fixtures.ServerOfferings);
            var offerings = ModelParser.ParseOfferings(await managed.GetOfferingsAsync());
            StringAssert.EndsWith("/sdk/v1/offerings?appUserId=user_42", _transport.Requests.Single().Url);
            var current = offerings.Current;
            Assert.AreEqual(3, current.AvailablePackages.Count, "Mağaza kimliği olmayan paket atlanır.");
            Assert.AreEqual("com.acme.premium.annual", current.Annual.Product.Identifier);
            Assert.AreEqual("premium_monthly", current.Monthly.Product.Identifier);
            Assert.AreEqual("P1M", current.Monthly.Product.SubscriptionPeriod);
            Assert.IsNull(current.Lifetime.Product.SubscriptionPeriod);
            Assert.IsTrue(current.Annual.Product.IsTestStoreProduct);
            Assert.AreEqual(0, current.Annual.Product.Price);
            Assert.AreEqual("dark", current.Metadata["theme"]);
        }

        [Test]
        public async Task WithoutTestStoreOfferingsHaveNoPackagesAndPurchasesFail()
        {
            var managed = await Configured(useTestStore: false);
            _transport.Respond(200, Fixtures.ServerOfferings);
            var offerings = ModelParser.ParseOfferings(await managed.GetOfferingsAsync());
            Assert.IsEmpty(offerings.Current.AvailablePackages);
            Assert.AreEqual(MonaryoErrorCode.StoreNotAvailable,
                Assert.ThrowsAsync<MonaryoException>(() => managed.PurchasePackageAsync("default", "$annual")).Code);
            Assert.AreEqual(MonaryoErrorCode.StoreNotAvailable,
                Assert.ThrowsAsync<MonaryoException>(() => managed.RestorePurchasesAsync()).Code);
        }

        [Test]
        public async Task TestStorePurchasePostsProductPeriodAndIdempotencyKey()
        {
            var managed = await Configured();
            string notified = null;
            managed.CustomerInfoChanged += json => notified = json;
            _transport.Respond(200, Fixtures.ServerOfferings)
                .Respond(200, "{\"subscriber\":" + Fixtures.CustomerInfo + ",\"transaction\":{\"transactionId\":\"test_abc\",\"store\":\"test\"}}");
            var result = ModelParser.ParsePurchaseResult(await managed.PurchasePackageAsync("default", "$annual"));
            var request = _transport.Requests[1];
            StringAssert.EndsWith("/sdk/v1/test-store/purchases", request.Url);
            var body = (IDictionary<string, object>)Json.Parse(request.Body);
            Assert.AreEqual("user_42", body["appUserId"]);
            Assert.AreEqual("com.acme.premium.annual", body["productId"]);
            Assert.AreEqual("P1Y", body["period"]);
            Assert.AreEqual("default", body["presentedOfferingId"]);
            Assert.IsNotEmpty(request.Headers["Idempotency-Key"]);
            Assert.AreEqual("test_abc", result.TransactionIdentifier);
            Assert.AreEqual("com.acme.premium.annual", result.ProductIdentifier);
            Assert.IsNotNull(notified);
        }

        [Test]
        public async Task LifetimeTestStorePurchaseOmitsPeriod()
        {
            var managed = await Configured();
            _transport.Respond(200, Fixtures.ServerOfferings).Respond(200, "{\"subscriber\":" + Fixtures.CustomerInfo + "}");
            await managed.PurchasePackageAsync("default", "$lifetime");
            var body = (IDictionary<string, object>)Json.Parse(_transport.Requests[1].Body);
            Assert.IsFalse(body.ContainsKey("period"));
        }

        [Test]
        public async Task TestStoreDisabledOnServerIsTypedError()
        {
            var managed = await Configured();
            _transport.Respond(200, Fixtures.ServerOfferings)
                .Respond(409, "{\"status\":409,\"code\":\"test_store_disabled\",\"title\":\"Conflict\",\"detail\":\"Bu uygulamada Test Store kapalı\"}");
            var error = Assert.ThrowsAsync<MonaryoException>(() => managed.PurchasePackageAsync("default", "$annual"));
            Assert.AreEqual(MonaryoErrorCode.TestStoreDisabled, error.Code);
            Assert.AreEqual("Bu uygulamada Test Store kapalı", error.Detail);
        }

        [Test]
        public async Task UnknownPackageRefreshesOfferingsOnceThenFails()
        {
            var managed = await Configured();
            _transport.Respond(200, Fixtures.ServerOfferings).Respond(200, Fixtures.ServerOfferings);
            var error = Assert.ThrowsAsync<MonaryoException>(() => managed.PurchasePackageAsync("default", "$weekly"));
            Assert.AreEqual(MonaryoErrorCode.ProductNotAvailable, error.Code);
            Assert.AreEqual(2, _transport.Requests.Count);
        }

        [Test]
        public async Task SetAttributesPostsToCurrentUser()
        {
            var managed = await Configured();
            _transport.Respond(200, "{\"updated\":1,\"deleted\":1,\"ignored\":[]}");
            var result = ModelParser.ParseSetAttributesResult(await managed.SetAttributesAsync("{\"$email\":\"a@b.co\",\"plan\":null}"));
            var request = _transport.Requests.Single();
            StringAssert.EndsWith("/sdk/v1/subscribers/user_42/attributes", request.Url);
            Assert.AreEqual("{\"attributes\":{\"$email\":\"a@b.co\",\"plan\":null}}", request.Body);
            Assert.AreEqual(1, result.Deleted);
        }

        [Test]
        public async Task SwitchingConfiguredUserDropsPreviousCache()
        {
            var first = await Configured("user_a");
            _transport.Respond(200, Subscriber).Respond(200, Subscriber);
            await first.GetCustomerInfoAsync(false);
            var second = await Configured("user_b");
            await second.GetCustomerInfoAsync(false);
            Assert.AreEqual(2, _transport.Requests.Count);
            StringAssert.EndsWith("/user_b", _transport.Requests[1].Url);
        }
    }
}
