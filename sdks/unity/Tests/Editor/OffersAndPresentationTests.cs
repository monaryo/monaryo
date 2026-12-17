using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using NUnit.Framework;

namespace MonaryoSdk.Tests
{
    public class OfferModelTests
    {
        [Test]
        public void ParsesContractOffersWithForwardCompatibleKind()
        {
            var offers = ModelParser.ParseOffers(Fixtures.Offers);
            Assert.AreEqual(4, offers.Count);

            var promotional = offers[0];
            Assert.AreEqual(Store.Apple, promotional.Store);
            Assert.AreEqual(StoreOfferKind.Promotional, promotional.Kind);
            Assert.AreEqual("com.acme.premium.annual", promotional.ProductId);
            Assert.AreEqual("comeback50", promotional.OfferIdentifier);
            Assert.AreEqual("Geri dön %50", promotional.DisplayName);
            Assert.IsTrue(promotional.IsEligible);
            Assert.IsTrue(promotional.RequiresSignature);
            Assert.IsNull(promotional.Code);

            var code = offers[1];
            Assert.AreEqual(StoreOfferKind.OfferCode, code.Kind);
            Assert.AreEqual("BASIN2026", code.Code);
            Assert.AreEqual("https://play.google.com/redeem?code=BASIN2026", code.RedemptionUrl);

            Assert.AreEqual(StoreOfferKind.DeveloperOffer, offers[2].Kind);
            Assert.IsFalse(offers[2].IsEligible);
            Assert.IsNull(offers[2].RedemptionUrl, "Boş adres null olmalı.");

            Assert.AreEqual(StoreOfferKind.Unknown, offers[3].Kind);
            Assert.AreEqual("future_kind", offers[3].RawKind);
        }

        [Test]
        public void ContractObjectRoundTripsThroughParser()
        {
            var original = ModelParser.ParseOffers(Fixtures.Offers)[1];
            var json = Json.Serialize(original.ToContractObject());
            StringAssert.Contains("\"eligible\":true", json);
            StringAssert.Contains("\"productId\":\"premium_annual\"", json);
            var copy = ModelParser.ParseOffers("{\"offers\":[" + json + "]}").Single();
            Assert.AreEqual(original.Kind, copy.Kind);
            Assert.AreEqual(original.Code, copy.Code);
            Assert.AreEqual(original.RedemptionUrl, copy.RedemptionUrl);
        }

        [Test]
        public void MissingOffersListIsEmptyAndMalformedOfferIsUnexpected()
        {
            Assert.AreEqual(0, ModelParser.ParseOffers("{}").Count);
            var error = Assert.Throws<MonaryoException>(() => ModelParser.ParseOffers("{\"offers\":[{\"store\":\"apple\"}]}"));
            Assert.AreEqual(MonaryoErrorCode.UnexpectedResponse, error.Code);
        }

        [Test]
        public void ParsesPresentationResults()
        {
            var purchased = ModelParser.ParsePaywallResult("{\"type\":\"purchased\",\"customerInfo\":" + Fixtures.CustomerInfo + "}");
            Assert.AreEqual(PaywallResultType.Purchased, purchased.Type);
            Assert.IsTrue(purchased.CustomerInfo.IsEntitlementActive("premium"));
            Assert.AreEqual(PaywallResultType.Cancelled, ModelParser.ParsePaywallResult("{\"type\":\"cancelled\"}").Type);

            // Swift `paywall_unavailable` ve Kotlin `paywall_not_available` aynı koda çevrilir.
            var error = ModelParser.ParsePaywallResult("{\"type\":\"error\",\"error\":{\"code\":\"paywall_unavailable\",\"message\":\"yok\"}}");
            Assert.AreEqual(PaywallResultType.Error, error.Type);
            Assert.AreEqual(MonaryoErrorCode.PaywallNotAvailable, error.Error.Code);
            Assert.AreEqual("paywall_unavailable", error.Error.NativeCode);

            var restored = ModelParser.ParseCustomerCenterResult("{\"type\":\"restored\",\"customerInfo\":" + Fixtures.CustomerInfo + "}");
            Assert.AreEqual(CustomerCenterResultType.Restored, restored.Type);
            Assert.AreEqual("user_42", restored.CustomerInfo.AppUserId);
            Assert.AreEqual(CustomerCenterResultType.Dismissed, ModelParser.ParseCustomerCenterResult("{\"type\":\"dismissed\"}").Type);
            Assert.Throws<MonaryoException>(() => ModelParser.ParsePaywallResult("{\"type\":\"bilinmeyen\"}"));
        }

        [Test]
        public void CustomerCenterOptionsBridgeObjectDropsBlankValues()
        {
            var options = new CustomerCenterOptions
            {
                SupportEmail = " destek@ornek.com ",
                SupportUrl = "  ",
                LocaleOverride = "tr-TR",
                Strings = new Dictionary<string, string> { { "title", "Aboneliğim" }, { "empty", null } },
            };
            var json = (IDictionary<string, object>)Json.Parse(Json.Serialize(options.ToBridgeObject()));
            Assert.AreEqual("destek@ornek.com", json["supportEmail"]);
            Assert.IsNull(json["supportUrl"]);
            Assert.AreEqual("tr-TR", json["localeOverride"]);
            var strings = (IDictionary<string, object>)json["strings"];
            Assert.AreEqual(1, strings.Count);
            Assert.AreEqual("Aboneliğim", strings["title"]);
        }

        [Test]
        public void NewErrorCodesAreKnown()
        {
            foreach (var code in new[]
                     {
                         "invalid_nonce", "offer_not_found", "offer_not_eligible", "signature_verification_failed", "offer_not_supported",
                         "presentation_unavailable", "paywall_not_available", "paywall_no_packages", "unsupported_paywall_schema", "invalid_paywall",
                     })
            {
                Assert.AreEqual(code, MonaryoErrorCode.Normalize(code), code);
            }
            Assert.AreEqual(MonaryoErrorCode.PaywallNotAvailable, MonaryoErrorCode.Normalize("paywall_unavailable"));
        }
    }

    public class OffersBridgeTests : ContextFreeFixture
    {
        private static string Value(string json) => "{\"value\":" + Json.Serialize(json) + "}";

        [Test]
        public async Task ConfigureSendsVerificationAndTestStoreFields()
        {
            var channel = new RecordingChannel();
            var platform = new NativeBridgePlatform("ios", channel);
            var task = platform.ConfigureAsync(new PlatformConfiguration("mpk_x", null, null, new List<string>(),
                EntitlementVerificationMode.Enforced, new List<string> { SignatureVectors.PublicKey }, true));
            var args = (IDictionary<string, object>)Json.Parse(channel.Calls.Single().ArgsJson);
            Assert.AreEqual("enforced", args["entitlementVerification"]);
            CollectionAssert.AreEqual(new object[] { SignatureVectors.PublicKey }, (IList<object>)args["signingPublicKeys"]);
            Assert.AreEqual(true, args["useTestStore"]);
            platform.HandleResult(channel.Calls.Single().RequestId, true, "{\"value\":null}");
            await task;

            Assert.AreEqual("disabled", NativeBridgePlatform.VerificationModeValue(EntitlementVerificationMode.Disabled));
            Assert.AreEqual("informational", NativeBridgePlatform.VerificationModeValue(EntitlementVerificationMode.Informational));
        }

        [Test]
        public async Task OffersAndOfferPurchaseUseContractShapes()
        {
            var channel = new RecordingChannel();
            var platform = new NativeBridgePlatform("android", channel);
            var offersTask = platform.GetOffersAsync("premium_annual");
            Assert.AreEqual("getOffers", channel.Calls[0].Method);
            Assert.AreEqual("{\"productId\":\"premium_annual\"}", channel.Calls[0].ArgsJson);
            platform.HandleResult(channel.Calls[0].RequestId, true, Value(Fixtures.Offers));
            var offer = ModelParser.ParseOffers(await offersTask)[2];

            var purchaseTask = platform.PurchasePackageWithOfferAsync("default", "$annual", Json.Serialize(offer.ToContractObject()));
            var call = channel.Calls[1];
            Assert.AreEqual("purchasePackageWithOffer", call.Method);
            var args = (IDictionary<string, object>)Json.Parse(call.ArgsJson);
            Assert.AreEqual("default", args["offeringIdentifier"]);
            Assert.AreEqual("$annual", args["packageIdentifier"]);
            var sentOffer = (IDictionary<string, object>)args["offer"];
            Assert.AreEqual("developer_offer", sentOffer["kind"]);
            Assert.AreEqual("winter", sentOffer["offerIdentifier"]);
            Assert.AreEqual(false, sentOffer["eligible"]);
            platform.HandleResult(call.RequestId, false, "{\"code\":\"offer_not_eligible\",\"message\":\"uygun değil\",\"status\":403}");
            var error = Assert.ThrowsAsync<MonaryoException>(() => purchaseTask);
            Assert.AreEqual(MonaryoErrorCode.OfferNotEligible, error.Code);
        }

        [Test]
        public async Task PresentationCallsReturnResultJson()
        {
            var channel = new RecordingChannel();
            var platform = new NativeBridgePlatform("ios", channel);
            var paywall = platform.PresentPaywallAsync("spring");
            Assert.AreEqual("presentPaywall", channel.Calls[0].Method);
            Assert.AreEqual("{\"offeringIdentifier\":\"spring\",\"placement\":null}", channel.Calls[0].ArgsJson);
            platform.HandleResult(channel.Calls[0].RequestId, true, Value("{\"type\":\"cancelled\"}"));
            Assert.AreEqual(PaywallResultType.Cancelled, ModelParser.ParsePaywallResult(await paywall).Type);

            var center = platform.PresentCustomerCenterAsync(Json.Serialize(new CustomerCenterOptions { SupportEmail = "a@b.co" }.ToBridgeObject()));
            var centerArgs = (IDictionary<string, object>)Json.Parse(channel.Calls[1].ArgsJson);
            Assert.AreEqual("presentCustomerCenter", channel.Calls[1].Method);
            Assert.AreEqual("a@b.co", ((IDictionary<string, object>)centerArgs["options"])["supportEmail"]);
            platform.HandleResult(channel.Calls[1].RequestId, true, Value("{\"type\":\"dismissed\"}"));
            Assert.AreEqual(CustomerCenterResultType.Dismissed, ModelParser.ParseCustomerCenterResult(await center).Type);

            var redeem = platform.PresentOfferCodeRedemptionAsync(null);
            Assert.AreEqual("presentOfferCodeRedemption", channel.Calls[2].Method);
            Assert.AreEqual("{\"offer\":null}", channel.Calls[2].ArgsJson);
            platform.HandleResult(channel.Calls[2].RequestId, true, "{\"value\":null}");
            await redeem;
        }
    }

    public class OffersClientTests : ContextFreeFixture
    {
        private FakePlatform _platform;

        [SetUp]
        public void SetUp()
        {
            Monaryo.ResetForTests();
            _platform = new FakePlatform();
            Monaryo.PlatformOverride = _ => _platform;
        }

        [TearDown]
        public void TearDown()
        {
            Monaryo.ResetForTests();
        }

        [Test]
        public async Task ConfigurePassesVerificationOptions()
        {
            await Monaryo.Configure(new MonaryoConfiguration("mpk_x")
            {
                EntitlementVerification = EntitlementVerificationMode.Enforced,
                SigningPublicKeys = new List<string> { SignatureVectors.PublicKey },
                UseTestStore = true,
            });
            Assert.AreEqual(EntitlementVerificationMode.Enforced, _platform.Configuration.EntitlementVerification);
            CollectionAssert.AreEqual(new[] { SignatureVectors.PublicKey }, _platform.Configuration.SigningPublicKeys);
            Assert.IsTrue(_platform.Configuration.UseTestStore);

            await Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
            Assert.AreEqual(EntitlementVerificationMode.Informational, _platform.Configuration.EntitlementVerification);
            Assert.IsFalse(_platform.Configuration.UseTestStore);
        }

        [Test]
        public void InvalidSigningKeyFailsConfigureSynchronously()
        {
            var error = Assert.Throws<MonaryoException>(() =>
                Monaryo.Configure(new MonaryoConfiguration("mpk_x") { SigningPublicKeys = new List<string> { "kısa" } }));
            Assert.AreEqual(MonaryoErrorCode.ConfigurationError, error.Code);
        }

        [Test]
        public async Task GetOffersAndPurchaseWithOffer()
        {
            await Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
            var offers = await Monaryo.GetOffersAsync(" com.acme.premium.annual ");
            Assert.Contains("getOffers:com.acme.premium.annual", _platform.Calls);
            Assert.AreEqual(4, offers.Count);

            var package = (await Monaryo.GetOfferingsAsync()).Current.Annual;
            var updates = new List<CustomerInfo>();
            Monaryo.CustomerInfoUpdated += updates.Add;
            var result = await Monaryo.PurchasePackageAsync(package, offers[0]);
            Assert.AreEqual("com.acme.premium.annual", result.ProductIdentifier);
            Assert.Contains("purchaseWithOffer:default/$annual", _platform.Calls);
            StringAssert.Contains("\"offerIdentifier\":\"comeback50\"", _platform.LastOfferJson);
            Assert.AreEqual(1, updates.Count);

            // Teklif verilmezse normal satın alma yapılır.
            await Monaryo.PurchasePackageAsync(package, null);
            Assert.Contains("purchase:default/$annual", _platform.Calls);
        }

        [Test]
        public async Task OfferCodeRedemptionPassesOfferOrNull()
        {
            await Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
            await Monaryo.PresentOfferCodeRedemptionAsync();
            Assert.IsNull(_platform.LastOfferJson);
            var code = ModelParser.ParseOffers(Fixtures.Offers)[1];
            await Monaryo.PresentOfferCodeRedemptionAsync(code);
            StringAssert.Contains("BASIN2026", _platform.LastOfferJson);
        }

        [Test]
        public async Task PaywallResultUpdatesCacheAndRaisesEvent()
        {
            await Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
            _platform.PaywallResultJson = "{\"type\":\"purchased\",\"customerInfo\":" + Fixtures.CustomerInfo + "}";
            var events = new List<PaywallResult>();
            Monaryo.PaywallClosed += events.Add;
            Monaryo.PaywallClosed += _ => throw new InvalidOperationException("dinleyici hatası SDK'yı durdurmamalı");
            var result = await Monaryo.PresentPaywallAsync("default");
            Assert.AreEqual(PaywallResultType.Purchased, result.Type);
            Assert.Contains("paywall:default", _platform.Calls);
            Assert.AreSame(result, events.Single());
            Assert.IsTrue(Monaryo.CachedCustomerInfo.IsEntitlementActive("premium"));

            await Monaryo.PresentPaywallAsync();
            Assert.Contains("paywall:null", _platform.Calls);
        }

        [Test]
        public async Task CustomerCenterSendsOptionsAndRaisesEvent()
        {
            await Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
            _platform.CustomerCenterResultJson = "{\"type\":\"restored\",\"customerInfo\":" + Fixtures.CustomerInfo + "}";
            CustomerCenterResult received = null;
            Monaryo.CustomerCenterClosed += result => received = result;
            var outcome = await Monaryo.PresentCustomerCenterAsync(new CustomerCenterOptions { SupportUrl = "https://ornek.com/destek" });
            Assert.AreEqual(CustomerCenterResultType.Restored, outcome.Type);
            Assert.AreSame(outcome, received);
            StringAssert.Contains("https://ornek.com/destek", _platform.LastOptionsJson);

            await Monaryo.PresentCustomerCenterAsync();
            StringAssert.Contains("\"supportEmail\":null", _platform.LastOptionsJson);
        }

        [Test]
        public async Task MalformedPresentationResultBecomesErrorResult()
        {
            await Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
            _platform.PaywallResultJson = "bozuk";
            var result = await Monaryo.PresentPaywallAsync();
            Assert.AreEqual(PaywallResultType.Error, result.Type);
            Assert.AreEqual(MonaryoErrorCode.UnexpectedResponse, result.Error.Code);
        }

        [Test]
        public void PresentationBeforeConfigureThrows()
        {
            Assert.AreEqual(MonaryoErrorCode.NotConfigured, Assert.ThrowsAsync<MonaryoException>(() => Monaryo.PresentPaywallAsync()).Code);
        }
    }

    public class ManagedOffersTests : ContextFreeFixture
    {
        private RecordingTransport _transport;
        private List<string> _opened;

        [SetUp]
        public void SetUp()
        {
            _transport = new RecordingTransport();
            _opened = new List<string>();
        }

        private async Task<ManagedPlatform> Configured(bool useTestStore = true, bool withOpener = true)
        {
            var managed = new ManagedPlatform(_transport, new MemoryKeyValueStore(), "android", useTestStore,
                () => new DateTime(2026, 12, 12, 9, 30, 0, DateTimeKind.Utc), _ => Task.CompletedTask,
                urlOpener: withOpener ? (Action<string>)_opened.Add : null);
            await managed.ConfigureAsync(new PlatformConfiguration("mpk_test", "user_42", null, new List<string>(), EntitlementVerificationMode.Disabled));
            return managed;
        }

        private static string OfferJson(int index) => Json.Serialize(ModelParser.ParseOffers(Fixtures.Offers)[index].ToContractObject());

        [Test]
        public async Task GetOffersCallsContractEndpoint()
        {
            var managed = await Configured();
            _transport.Respond(200, Fixtures.Offers);
            var offers = ModelParser.ParseOffers(await managed.GetOffersAsync("premium_annual:annual-base"));
            Assert.AreEqual(4, offers.Count);
            var request = _transport.Requests.Single();
            Assert.AreEqual("GET", request.Method);
            Assert.AreEqual("https://api.monaryo.com/sdk/v1/offers?appUserId=user_42&productId=premium_annual", request.Url);

            _transport.Respond(200, "{}");
            Assert.AreEqual(0, ModelParser.ParseOffers(await managed.GetOffersAsync(null)).Count);
            Assert.AreEqual("https://api.monaryo.com/sdk/v1/offers?appUserId=user_42", _transport.Requests[1].Url);
        }

        [Test]
        public async Task OfferPurchaseIsNotSupportedWithoutStore()
        {
            var testStore = await Configured();
            Assert.AreEqual(MonaryoErrorCode.OfferNotSupported,
                Assert.Throws<MonaryoException>(() => testStore.PurchasePackageWithOfferAsync("default", "$annual", OfferJson(2))).Code);
            var noStore = await Configured(useTestStore: false);
            Assert.AreEqual(MonaryoErrorCode.StoreNotAvailable,
                Assert.Throws<MonaryoException>(() => noStore.PurchasePackageWithOfferAsync("default", "$annual", OfferJson(2))).Code);
        }

        [Test]
        public async Task OfferCodeOpensRedemptionUrl()
        {
            var managed = await Configured();
            await managed.PresentOfferCodeRedemptionAsync(OfferJson(1));
            Assert.AreEqual("https://play.google.com/redeem?code=BASIN2026", _opened.Single());

            // Google kodu adressiz gelirse Play kullanım adresi kurulur.
            var withoutUrl = OfferJson(1).Replace("\"redemptionUrl\":\"https://play.google.com/redeem?code=BASIN2026\"", "\"redemptionUrl\":null")
                .Replace("BASIN2026", "KOD 1");
            await managed.PresentOfferCodeRedemptionAsync(withoutUrl);
            Assert.AreEqual("https://play.google.com/redeem?code=KOD%201", _opened[1]);

            Assert.AreEqual(MonaryoErrorCode.OfferNotSupported,
                Assert.Throws<MonaryoException>(() => managed.PresentOfferCodeRedemptionAsync(OfferJson(0))).Code);
            Assert.AreEqual(MonaryoErrorCode.PresentationUnavailable,
                Assert.Throws<MonaryoException>(() => managed.PresentOfferCodeRedemptionAsync(null)).Code);
            var notEligible = OfferJson(1).Replace("\"code\":\"BASIN2026\"", "\"code\":null")
                .Replace("\"redemptionUrl\":\"https://play.google.com/redeem?code=BASIN2026\"", "\"redemptionUrl\":null");
            Assert.AreEqual(MonaryoErrorCode.OfferNotEligible,
                Assert.Throws<MonaryoException>(() => managed.PresentOfferCodeRedemptionAsync(notEligible)).Code);
        }

        [Test]
        public async Task OfferCodeWithoutOpenerIsPresentationUnavailable()
        {
            var managed = await Configured(withOpener: false);
            Assert.AreEqual(MonaryoErrorCode.PresentationUnavailable,
                Assert.Throws<MonaryoException>(() => managed.PresentOfferCodeRedemptionAsync(OfferJson(1))).Code);
        }

        [Test]
        public async Task NativeScreensReportPresentationUnavailable()
        {
            var managed = await Configured();
            var client = new MonaryoClient(managed, null);
            await client.Configure(new MonaryoConfiguration("mpk_test") { AppUserId = "user_42" });
            var paywall = await client.PresentPaywallAsync(null);
            Assert.AreEqual(PaywallResultType.Error, paywall.Type);
            Assert.AreEqual(MonaryoErrorCode.PresentationUnavailable, paywall.Error.Code);
            StringAssert.Contains("Samples~/Paywall", paywall.Error.Message);
            var center = await client.PresentCustomerCenterAsync(null);
            Assert.AreEqual(CustomerCenterResultType.Error, center.Type);
            Assert.AreEqual(MonaryoErrorCode.PresentationUnavailable, center.Error.Code);
            var flow = await client.PresentFlowAsync("onboarding", new FlowOptions { OnRequestNotifications = () => Task.FromResult(true) });
            Assert.AreEqual(FlowResultType.Error, flow.Type);
            Assert.AreEqual(MonaryoErrorCode.PresentationUnavailable, flow.Error.Code);
            Assert.AreEqual(0, _transport.Requests.Count);
        }
    }
}
