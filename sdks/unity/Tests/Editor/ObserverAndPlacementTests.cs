using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using NUnit.Framework;

namespace MonaryoSdk.Tests
{
    public class ObserverAndPlacementTests : ContextFreeFixture
    {
        private const string Subscriber = "{\"subscriber\":" + Fixtures.CustomerInfo + "}";

        [TearDown]
        public void TearDown() => Monaryo.ResetForTests();

        private static FakePlatform Configure(string platform, bool observerMode = false)
        {
            var fake = new FakePlatform(platform);
            Monaryo.PlatformOverride = _ => fake;
            Monaryo.Configure(new MonaryoConfiguration("mpk_test") { ObserverMode = observerMode });
            return fake;
        }

        [Test]
        public async Task ChangeSubscriptionSendsModeAndOldProduct()
        {
            var platform = Configure("android");
            var package = (await Monaryo.GetOfferingsAsync()).Current.AvailablePackages[0];
            await Monaryo.ChangeSubscriptionAsync(package);
            await Monaryo.ChangeSubscriptionAsync(package, SubscriptionReplacementMode.Deferred, "premium_monthly");
            var prefix = $"change:{package.OfferingIdentifier}/{package.Identifier}/";
            CollectionAssert.Contains(platform.Calls, prefix + "automatic/null");
            CollectionAssert.Contains(platform.Calls, prefix + "deferred/premium_monthly");
        }

        [Test]
        public void ReplacementModesMatchBridgeValues()
        {
            var values = Enum.GetValues(typeof(SubscriptionReplacementMode)).Cast<SubscriptionReplacementMode>().Select(MonaryoClient.ReplacementModeValue);
            CollectionAssert.AreEqual(
                new[] { "automatic", "with_time_proration", "charge_prorated_price", "without_proration", "charge_full_price", "deferred" }, values);
        }

        [Test]
        public void ObserverModeReachesPlatformAndConflictsWithTestStore()
        {
            Assert.IsTrue(Configure("ios", observerMode: true).Configuration.ObserverMode);
            var error = Assert.Throws<MonaryoException>(() =>
                Monaryo.Configure(new MonaryoConfiguration("mpk_test") { ObserverMode = true, UseTestStore = true }));
            Assert.AreEqual(MonaryoErrorCode.ConfigurationError, error.Code);
        }

        [Test]
        public async Task RecordPurchaseRequiresPlatformIdentifier()
        {
            var ios = Configure("ios", observerMode: true);
            await Monaryo.RecordPurchaseAsync(new RecordPurchaseRequest("premium") { TransactionId = "2000000123" });
            CollectionAssert.Contains(ios.Calls, "record:premium/2000000123");
            var missing = Assert.ThrowsAsync<MonaryoException>(() =>
                Monaryo.RecordPurchaseAsync(new RecordPurchaseRequest("premium") { PurchaseToken = "token" }));
            Assert.AreEqual(MonaryoErrorCode.ValidationFailed, missing.Code);
            Assert.AreEqual("required", missing.Fields["transactionId"]);

            var android = Configure("android", observerMode: true);
            await Monaryo.RecordPurchaseAsync(new RecordPurchaseRequest("premium") { PurchaseToken = "token" });
            CollectionAssert.Contains(android.Calls, "record:premium/token");
        }

        [Test]
        public async Task AmazonStoreReachesPlatformAndPurchaseIsValidated()
        {
            var android = Configure("android", observerMode: true);
            Assert.AreEqual(AndroidStore.Google, android.Configuration.AndroidStore);
            await Monaryo.Configure(new MonaryoConfiguration("mpk_test") { ObserverMode = true, AndroidStore = AndroidStore.Amazon });
            Assert.AreEqual(AndroidStore.Amazon, android.Configuration.AndroidStore);
            await Monaryo.RecordAmazonPurchaseAsync(new RecordAmazonPurchaseRequest("r1", "amzn-user") { PriceMicros = 4990000, Currency = "USD" });
            CollectionAssert.Contains(android.Calls, "recordAmazon:r1/amzn-user");
            var invalid = Assert.ThrowsAsync<MonaryoException>(() =>
                Monaryo.RecordAmazonPurchaseAsync(new RecordAmazonPurchaseRequest("", "amzn-user") { PriceMicros = 1 }));
            Assert.AreEqual(MonaryoErrorCode.ValidationFailed, invalid.Code);
            Assert.AreEqual("required", invalid.Fields["receiptId"]);
            Assert.AreEqual("required", invalid.Fields["currency"]);
            Configure("ios", observerMode: true);
            Assert.AreEqual(MonaryoErrorCode.UnsupportedPlatform, Assert.ThrowsAsync<MonaryoException>(() =>
                Monaryo.RecordAmazonPurchaseAsync(new RecordAmazonPurchaseRequest("r1", "amzn-user"))).Code);

            var channel = new RecordingChannel();
            var platform = new NativeBridgePlatform("android", channel);
            _ = platform.ConfigureAsync(new PlatformConfiguration("mpk_test", null, null, new List<string>(), androidStore: AndroidStore.Amazon));
            _ = platform.RecordAmazonPurchaseAsync(new RecordAmazonPurchaseRequest("r1", "amzn-user"));
            Assert.AreEqual("amazon", ((IDictionary<string, object>)Json.Parse(channel.Calls[0].ArgsJson))["androidStore"]);
            Assert.AreEqual("r1", ((IDictionary<string, object>)Json.Parse(channel.Calls[1].ArgsJson))["receiptId"]);
        }

        [Test]
        public async Task PlacementReachesOfferingsAndPaywall()
        {
            var platform = Configure("ios");
            await Monaryo.GetOfferingsAsync("onboarding");
            await Monaryo.PresentPaywallForPlacementAsync("onboarding");
            CollectionAssert.Contains(platform.Calls, "offerings:onboarding");
            CollectionAssert.Contains(platform.Calls, "paywall:null@onboarding");
            Assert.AreEqual(MonaryoErrorCode.ValidationFailed,
                Assert.ThrowsAsync<MonaryoException>(() => Monaryo.GetOfferingsAsync(" ")).Code);
        }

        [Test]
        public void BridgeArgumentsCarryNewFields()
        {
            var channel = new RecordingChannel();
            var platform = new NativeBridgePlatform("android", channel);
            _ = platform.GetOfferingsAsync("onboarding");
            _ = platform.RecordPurchaseAsync(new RecordPurchaseRequest("premium") { PurchaseToken = "token", IsSubscription = true });
            _ = platform.ConfigureAsync(new PlatformConfiguration("mpk_test", null, null, new List<string>(), observerMode: true));
            var offerings = (IDictionary<string, object>)Json.Parse(channel.Calls[0].ArgsJson);
            Assert.AreEqual("onboarding", offerings["placement"]);
            var record = (IDictionary<string, object>)Json.Parse(channel.Calls[1].ArgsJson);
            Assert.AreEqual("token", record["purchaseToken"]);
            Assert.AreEqual(true, record["isSubscription"]);
            Assert.IsNull(record["transactionId"]);
            Assert.AreEqual(true, ((IDictionary<string, object>)Json.Parse(channel.Calls[2].ArgsJson))["observerMode"]);
        }

        [TestCase(null)]
        [TestCase(true)]
        [TestCase(false)]
        public void OfflinePurchaseAccessReachesBridgeAsGiven(bool? value)
        {
            var fake = new FakePlatform("ios");
            Monaryo.PlatformOverride = _ => fake;
            Monaryo.Configure(new MonaryoConfiguration("mpk_test") { OfflinePurchaseAccess = value });
            var channel = new RecordingChannel();
            _ = new NativeBridgePlatform("ios", channel).ConfigureAsync(fake.Configuration);
            Assert.AreEqual(value, ((IDictionary<string, object>)Json.Parse(channel.Calls.Single().ArgsJson))["offlinePurchaseAccess"]);
        }

        [Test]
        public void ProvisionalEntitlementIsParsedAndDefaultsToFalse()
        {
            const string entitlement = "\"identifier\":\"premium\",\"isActive\":true,\"productId\":\"p\",\"store\":\"apple\"";
            var provisional = ModelParser.ParseCustomerInfo("{\"appUserId\":\"u\",\"entitlements\":{\"premium\":{" + entitlement + ",\"isProvisional\":true}}}");
            Assert.IsTrue(provisional.Entitlements["premium"].IsProvisional);
            Assert.IsTrue(provisional.HasProvisionalEntitlements);
            var confirmed = ModelParser.ParseCustomerInfo("{\"appUserId\":\"u\",\"entitlements\":{\"premium\":{" + entitlement + "}}}");
            Assert.IsFalse(confirmed.Entitlements["premium"].IsProvisional);
            Assert.IsFalse(confirmed.HasProvisionalEntitlements);
        }

        [Test]
        public async Task AppleAdsTokenIsCollectedOnlyOnDemandAndOnlyOnIos()
        {
            var ios = Configure("ios");
            CollectionAssert.DoesNotContain(ios.Calls, "appleAds");
            Assert.AreEqual(AppleAdsAttributionStatus.Pending, await Monaryo.CollectAppleAdsAttributionAsync());
            CollectionAssert.Contains(ios.Calls, "appleAds");
            Assert.AreEqual(AppleAdsAttributionStatus.NotAttributed, ModelParser.ParseAppleAdsStatus("not_attributed"));
            Assert.AreEqual(AppleAdsAttributionStatus.Unknown, ModelParser.ParseAppleAdsStatus("later"));

            var android = Configure("android");
            Assert.AreEqual(MonaryoErrorCode.UnsupportedPlatform,
                Assert.ThrowsAsync<MonaryoException>(() => Monaryo.CollectAppleAdsAttributionAsync()).Code);
            CollectionAssert.DoesNotContain(android.Calls, "appleAds");
        }

        private static string OfferingsFor(string identifier) =>
            "{\"currentOfferingId\":\"" + identifier + "\",\"offerings\":[{\"identifier\":\"" + identifier +
            "\",\"description\":\"\",\"metadata\":{},\"packages\":[{\"identifier\":\"$annual\",\"platformProductIds\":{\"apple\":\"com.acme.annual\"}}]}]}";

        [Test]
        public async Task ManagedPlatformCachesPerPlacementAndClearsOnUserSwitch()
        {
            var transport = new RecordingTransport();
            var store = new MemoryKeyValueStore();
            var managed = new ManagedPlatform(transport, store, "ios", true, () => new DateTime(2026, 12, 14, 9, 0, 0, DateTimeKind.Utc), _ => Task.CompletedTask);
            await managed.ConfigureAsync(new PlatformConfiguration("mpk_test", "user_42", null, new List<string>()));
            transport.Respond(200, OfferingsFor("default")).Respond(200, OfferingsFor("onboarding"));
            StringAssert.Contains("\"default\"", await managed.GetOfferingsAsync());
            StringAssert.Contains("\"onboarding\"", await managed.GetOfferingsAsync("onboarding"));
            StringAssert.Contains("\"default\"", await managed.GetOfferingsAsync());
            await managed.GetOfferingsAsync("onboarding");
            Assert.AreEqual(2, transport.Requests.Count, "Yerleşimler kendi önbelleğinden okunmalı.");
            StringAssert.EndsWith("&placement=onboarding", transport.Requests[1].Url);
            Assert.IsNotNull(store.Get(ManagedPlatform.OfferingsKey + ".placement.onboarding"));

            // Yerleşim teklifinin paketi yeni istek atılmadan satın alınır.
            transport.Respond(200, Subscriber.TrimEnd('}') + "},\"transaction\":{\"transactionId\":\"t1\"}}");
            await managed.PurchasePackageAsync("onboarding", "$annual");
            StringAssert.Contains("/test-store/purchases", transport.Requests[2].Url);

            transport.Respond(200, Subscriber);
            await managed.LogOutAsync();
            Assert.IsNull(store.Get(ManagedPlatform.OfferingsKey + ".placement.onboarding"));
        }

        [Test]
        public async Task ManagedPlatformRejectsStoreOnlyCalls()
        {
            var managed = new ManagedPlatform(new RecordingTransport(), new MemoryKeyValueStore(), "web", false);
            await managed.ConfigureAsync(new PlatformConfiguration("mpk_test", "user_42", null, new List<string>()));
            Assert.AreEqual(MonaryoErrorCode.UnsupportedPlatform,
                Assert.ThrowsAsync<MonaryoException>(() => managed.ChangeSubscriptionAsync("default", "$annual", "automatic", null)).Code);
            Assert.AreEqual(MonaryoErrorCode.UnsupportedPlatform,
                Assert.ThrowsAsync<MonaryoException>(() => managed.RecordPurchaseAsync(new RecordPurchaseRequest("premium"))).Code);
        }
    }
}
