using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using NUnit.Framework;

namespace MonaryoSdk.Tests
{
    /// <summary>Web satın almasını bağlama (sözleşme 3.16): yönetilen istemci, yerel köprü ve statik cephe.</summary>
    public class WebRedemptionTests : ContextFreeFixture
    {
        private const string Code = "ABCD-EFGH-JKMN-PQRS";
        private const string Subscriber = "{\"subscriber\":" + Fixtures.CustomerInfo + "}";
        private RecordingTransport _transport;

        [SetUp]
        public void SetUp()
        {
            Monaryo.ResetForTests();
            _transport = new RecordingTransport();
        }

        [TearDown]
        public void TearDown()
        {
            Monaryo.ResetForTests();
        }

        private async Task Configure()
        {
            var now = new DateTime(2026, 12, 12, 9, 30, 0, DateTimeKind.Utc);
            Monaryo.PlatformOverride = _ => new ManagedPlatform(_transport, new MemoryKeyValueStore(), "ios", true, () => now, __ => Task.CompletedTask);
            await Monaryo.Configure(new MonaryoConfiguration("mpk_test")
            {
                AppUserId = "user_42",
                EntitlementVerification = EntitlementVerificationMode.Disabled,
            });
        }

        [Test]
        public async Task SendsCodeForCurrentUserAndPublishesResult()
        {
            await Configure();
            _transport.Respond(200, Subscriber);
            var seen = new List<string>();
            Action<CustomerInfo> listener = info => seen.Add(info.AppUserId);
            Monaryo.CustomerInfoUpdated += listener;
            var result = await Monaryo.RedeemWebPurchaseAsync(" abcd-efgh-jkmn-pqrs ");
            Monaryo.CustomerInfoUpdated -= listener;
            Assert.AreEqual("user_42", result.AppUserId);
            CollectionAssert.Contains(seen, "user_42");
            var request = _transport.Requests.Single();
            Assert.AreEqual("POST", request.Method);
            Assert.AreEqual("https://api.monaryo.com/sdk/v1/web-redemptions", request.Url);
            Assert.AreEqual("{\"appUserId\":\"user_42\",\"code\":\"abcd-efgh-jkmn-pqrs\"}", request.Body);
            // Yanıt önbelleğe yazıldı: sonraki okuma ağa gitmez.
            await Monaryo.GetCustomerInfoAsync();
            Assert.AreEqual(1, _transport.Requests.Count);
        }

        [TestCase("acme://kullan?monaryo_code=" + Code)]
        [TestCase("https://acme.example/app?x=1&monaryo_code=" + Code + "&y=2#son")]
        public async Task ReadsCodeFromUrl(string url)
        {
            var platform = new FakePlatform();
            Monaryo.PlatformOverride = _ => platform;
            await Monaryo.Configure(new MonaryoConfiguration("mpk_test"));
            await Monaryo.RedeemWebPurchaseAsync(url);
            CollectionAssert.Contains(platform.Calls, "redeem:" + Code);
        }

        [TestCase(null)]
        [TestCase("  ")]
        [TestCase("acme://kullan")]
        [TestCase("acme://kullan?monaryo_code=&x=1")]
        public async Task MissingCodeIsRejectedWithoutRequest(string value)
        {
            await Configure();
            var error = Assert.ThrowsAsync<MonaryoException>(() => Monaryo.RedeemWebPurchaseAsync(value));
            Assert.AreEqual(MonaryoErrorCode.ValidationFailed, error.Code);
            Assert.AreEqual("required", error.Fields["code"]);
            Assert.IsEmpty(_transport.Requests);
        }

        [Test]
        public async Task RetriesSameCodeAfterNetworkErrorAndReportsUsedCode()
        {
            await Configure();
            _transport.Fail(new InvalidOperationException("bağlantı yok")).Respond(409, "{\"status\":409,\"code\":\"redemption_code_used\"}");
            var error = Assert.ThrowsAsync<MonaryoException>(() => Monaryo.RedeemWebPurchaseAsync(Code));
            Assert.AreEqual(MonaryoErrorCode.RedemptionCodeUsed, error.Code);
            Assert.AreEqual(2, _transport.Requests.Count);
            Assert.AreEqual(_transport.Requests[0].Body, _transport.Requests[1].Body);
        }

        [Test]
        public async Task NativeBridgeSendsCode()
        {
            var channel = new RecordingChannel();
            var platform = new NativeBridgePlatform("android", channel);
            var call = platform.RedeemWebPurchaseAsync(Code);
            Assert.AreEqual("redeemWebPurchase", channel.Calls[0].Method);
            Assert.AreEqual("{\"codeOrUrl\":\"" + Code + "\"}", channel.Calls[0].ArgsJson);
            platform.HandleResult(channel.Calls[0].RequestId, true, "{\"value\":" + Json.Serialize(Fixtures.CustomerInfo) + "}");
            Assert.AreEqual("user_42", ModelParser.ParseCustomerInfo(await call).AppUserId);
        }
    }
}
