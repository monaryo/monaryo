using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using NUnit.Framework;

namespace MonaryoSdk.Tests
{
    public class NativeBridgePlatformTests : ContextFreeFixture
    {
        private static string Value(string json) => "{\"value\":" + Json.Serialize(json) + "}";

        [Test]
        public async Task SendsMethodAndArgumentsAndResolvesStringValue()
        {
            var channel = new RecordingChannel();
            var platform = new NativeBridgePlatform("ios", channel);
            var task = platform.GetCustomerInfoAsync(true);
            var call = channel.Calls.Single();
            Assert.AreEqual("getCustomerInfo", call.Method);
            Assert.AreEqual("{\"forceRefresh\":true}", call.ArgsJson);
            platform.HandleResult(call.RequestId, true, Value(Fixtures.CustomerInfo));
            Assert.AreEqual("user_42", ModelParser.ParseCustomerInfo(await task).AppUserId);
            Assert.AreEqual(0, platform.PendingCount);
        }

        [Test]
        public async Task ConfigureSendsAllFields()
        {
            var channel = new RecordingChannel();
            var platform = new NativeBridgePlatform("android", channel);
            var task = platform.ConfigureAsync(new PlatformConfiguration("mpk_x", null, "http://localhost:8080", new List<string> { "coins" }));
            var call = channel.Calls.Single();
            Assert.AreEqual("configure", call.Method);
            var args = (IDictionary<string, object>)Json.Parse(call.ArgsJson);
            Assert.AreEqual("mpk_x", args["apiKey"]);
            Assert.IsNull(args["appUserId"]);
            Assert.AreEqual("http://localhost:8080", args["baseUrl"]);
            CollectionAssert.AreEqual(new object[] { "coins" }, (IList<object>)args["consumableProductIds"]);
            platform.HandleResult(call.RequestId, true, "{\"value\":null}");
            await task;
        }

        [Test]
        public async Task ResolvesBooleanAndConcurrentRequestsIndependently()
        {
            var channel = new RecordingChannel();
            var platform = new NativeBridgePlatform("ios", channel);
            var anonymous = platform.IsAnonymousAsync();
            var appUserId = platform.GetAppUserIdAsync();
            platform.HandleResult(channel.Calls[1].RequestId, true, "{\"value\":\"user_42\"}");
            platform.HandleResult(channel.Calls[0].RequestId, true, "{\"value\":true}");
            Assert.AreEqual("user_42", await appUserId);
            Assert.IsTrue(await anonymous);
        }

        [Test]
        public void MapsNativeErrorPayloadsToUniformCodes()
        {
            var channel = new RecordingChannel();
            var platform = new NativeBridgePlatform("android", channel);
            var task = platform.PurchasePackageAsync("default", "$annual");
            var call = channel.Calls.Single();
            StringAssert.Contains("\"offeringIdentifier\":\"default\"", call.ArgsJson);
            platform.HandleResult(call.RequestId, false, "{\"code\":\"purchase_pending\",\"message\":\"Ödeme bekliyor\"}");
            var error = Assert.ThrowsAsync<MonaryoException>(() => task);
            Assert.AreEqual(MonaryoErrorCode.PaymentPending, error.Code);
            Assert.AreEqual("purchase_pending", error.NativeCode);
            Assert.AreEqual("Ödeme bekliyor", error.Message);
        }

        [Test]
        public void MalformedResultIsUnexpectedResponse()
        {
            var channel = new RecordingChannel();
            var platform = new NativeBridgePlatform("ios", channel);
            var task = platform.GetOfferingsAsync();
            platform.HandleResult(channel.Calls.Single().RequestId, true, "bozuk");
            Assert.AreEqual(MonaryoErrorCode.UnexpectedResponse, Assert.ThrowsAsync<MonaryoException>(() => task).Code);
            var wrongType = platform.GetOfferingsAsync();
            platform.HandleResult(channel.Calls[1].RequestId, true, "{\"value\":5}");
            Assert.AreEqual(MonaryoErrorCode.UnexpectedResponse, Assert.ThrowsAsync<MonaryoException>(() => wrongType).Code);
        }

        [Test]
        public void UnknownRequestIdsAreIgnored()
        {
            var platform = new NativeBridgePlatform("ios", new RecordingChannel());
            Assert.DoesNotThrow(() => platform.HandleResult(999, true, "{\"value\":null}"));
        }

        [Test]
        public void MissingNativeLibraryIsNativeModuleUnavailable()
        {
            var channel = new RecordingChannel { ThrowOnInvoke = new EntryPointNotFoundException("monaryo_unity_invoke") };
            var platform = new NativeBridgePlatform("ios", channel);
            var error = Assert.ThrowsAsync<MonaryoException>(() => platform.GetOfferingsAsync());
            Assert.AreEqual(MonaryoErrorCode.NativeModuleUnavailable, error.Code);
            Assert.AreEqual(0, platform.PendingCount);
        }

        [Test]
        public void ForwardsCustomerInfoEvents()
        {
            var platform = new NativeBridgePlatform("ios", new RecordingChannel());
            string received = null;
            platform.CustomerInfoChanged += json => received = json;
            platform.HandleCustomerInfo(Fixtures.CustomerInfo);
            Assert.AreEqual(Fixtures.CustomerInfo, received);
        }

        [Test]
        public void SetAttributesSendsJsonString()
        {
            var channel = new RecordingChannel();
            var platform = new NativeBridgePlatform("ios", channel);
            _ = platform.SetAttributesAsync("{\"$email\":null}");
            Assert.AreEqual("{\"attributesJson\":\"{\\\"$email\\\":null}\"}", channel.Calls.Single().ArgsJson);
        }
    }

    public class MonaryoFacadeTests : ContextFreeFixture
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
        public void CallsBeforeConfigureFail()
        {
            Assert.IsFalse(Monaryo.IsConfigured);
            var error = Assert.ThrowsAsync<MonaryoException>(() => Monaryo.GetCustomerInfoAsync());
            Assert.AreEqual(MonaryoErrorCode.NotConfigured, error.Code);
        }

        [Test]
        public void SecretKeyIsRejectedBeforePlatformIsCreated()
        {
            var created = false;
            Monaryo.PlatformOverride = _ =>
            {
                created = true;
                return _platform;
            };
            var error = Assert.Throws<MonaryoException>(() => Monaryo.Configure(new MonaryoConfiguration("msk_live")));
            Assert.AreEqual(MonaryoErrorCode.SecretKeyNotAllowed, error.Code);
            Assert.IsFalse(created);
        }

        [Test]
        public async Task ConfigurePassesValidatedValues()
        {
            await Monaryo.Configure(new MonaryoConfiguration("mpk_x")
            {
                AppUserId = "user_42",
                BaseUrl = "http://localhost:8080/",
                AndroidConsumableProductIds = new List<string> { "coins", "coins" },
            });
            Assert.IsTrue(Monaryo.IsConfigured);
            Assert.AreEqual("ios", Monaryo.PlatformName);
            Assert.AreEqual("http://localhost:8080", _platform.Configuration.BaseUrl);
            CollectionAssert.AreEqual(new[] { "coins" }, _platform.Configuration.ConsumableProductIds);
            Assert.Throws<MonaryoException>(() => Monaryo.Configure(new MonaryoConfiguration("mpk_x") { AppUserId = "$anon:x" }));
        }

        [Test]
        public async Task ListenersAreDeduplicatedAndReplayed()
        {
            var received = new List<CustomerInfo>();
            Action<CustomerInfo> listener = info => received.Add(info);
            Monaryo.CustomerInfoUpdated += listener;
            Monaryo.CustomerInfoUpdated += listener;
            await Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
            await Monaryo.GetCustomerInfoAsync();
            Assert.AreEqual(1, received.Count);

            // Yalnız requestedAt farkı bildirim üretmez.
            _platform.Emit(Fixtures.CustomerInfo.Replace("2026-12-12T09:30:00Z", "2026-12-12T09:31:00Z"));
            Assert.AreEqual(1, received.Count);

            _platform.Emit(Fixtures.CustomerInfo.Replace("\"user_42\"", "\"user_43\""));
            Assert.AreEqual(2, received.Count);
            Assert.AreEqual("user_43", Monaryo.CachedCustomerInfo.AppUserId);

            var late = new List<CustomerInfo>();
            Monaryo.CustomerInfoUpdated += info => late.Add(info);
            Assert.AreEqual(1, late.Count, "Sonradan eklenen dinleyici son değeri hemen alır.");

            Monaryo.CustomerInfoUpdated -= listener;
            _platform.Emit(Fixtures.CustomerInfo);
            Assert.AreEqual(2, received.Count);
        }

        [Test]
        public async Task ReconfiguringWithSharedPlatformDoesNotDuplicateNotifications()
        {
            var received = 0;
            Monaryo.CustomerInfoUpdated += _ => received++;
            await Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
            await Monaryo.Configure(new MonaryoConfiguration("mpk_y"));
            Assert.AreEqual(2, _platform.ConfigureCount);
            _platform.Emit(Fixtures.CustomerInfo);
            Assert.AreEqual(1, received);
        }

        [Test]
        public async Task ListenerExceptionsDoNotBreakOtherListeners()
        {
            var original = MonaryoLog.ErrorSink;
            var logged = new List<string>();
            MonaryoLog.ErrorSink = logged.Add;
            try
            {
                var calls = 0;
                Monaryo.CustomerInfoUpdated += _ => throw new InvalidOperationException("dinleyici");
                Monaryo.CustomerInfoUpdated += _ => calls++;
                await Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
                await Monaryo.GetCustomerInfoAsync();
                Assert.AreEqual(1, calls);
                Assert.AreEqual(1, logged.Count);
            }
            finally
            {
                MonaryoLog.ErrorSink = original;
            }
        }

        [Test]
        public async Task ListenersRunOnCapturedContext()
        {
            var context = new QueueSynchronizationContext();
            var previous = SynchronizationContext.Current;
            SynchronizationContext.SetSynchronizationContext(context);
            try
            {
                var calls = 0;
                Monaryo.CustomerInfoUpdated += _ => calls++;
                _ = Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
            }
            finally
            {
                SynchronizationContext.SetSynchronizationContext(previous);
            }
            _platform.Emit(Fixtures.CustomerInfo);
            Assert.AreEqual(1, context.Pending, "Bildirim olay iş parçacığında değil, yakalanan bağlamda çalışır.");
            await Task.CompletedTask;
        }

        [Test]
        public async Task SecondPurchaseWhileFirstIsRunningFails()
        {
            await Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
            var package = (await Monaryo.GetOfferingsAsync()).Current.Annual;
            _platform.PendingPurchase = new TaskCompletionSource<string>();
            var first = Monaryo.PurchasePackageAsync(package);
            var error = Assert.ThrowsAsync<MonaryoException>(() => Monaryo.PurchasePackageAsync(package));
            Assert.AreEqual(MonaryoErrorCode.PurchaseInProgress, error.Code);
            _platform.PendingPurchase.SetResult(_platform.PurchaseJson());
            var result = await first;
            Assert.AreEqual("2000000123", result.TransactionIdentifier);
            Assert.Contains("purchase:default/$annual", _platform.Calls);
            _platform.PendingPurchase = null;
            Assert.IsNotNull(await Monaryo.PurchasePackageAsync(package), "Kilit ilk satın alma bitince açılır.");
        }

        [Test]
        public async Task CancelledPurchaseReleasesLock()
        {
            await Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
            var package = (await Monaryo.GetOfferingsAsync()).Current.Annual;
            _platform.PendingPurchase = new TaskCompletionSource<string>();
            var first = Monaryo.PurchasePackageAsync(package);
            _platform.PendingPurchase.SetException(new MonaryoException(MonaryoErrorCode.PurchaseCancelled, "iptal"));
            var error = Assert.ThrowsAsync<MonaryoException>(() => first);
            Assert.IsTrue(error.UserCancelled);
            _platform.PendingPurchase = null;
            Assert.IsNotNull(await Monaryo.PurchasePackageAsync(package));
        }

        [Test]
        public async Task UnexpectedPlatformExceptionsAreWrapped()
        {
            await Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
            var package = (await Monaryo.GetOfferingsAsync()).Current.Annual;
            _platform.PendingPurchase = new TaskCompletionSource<string>();
            _platform.PendingPurchase.SetException(new InvalidOperationException("çöktü"));
            var error = Assert.ThrowsAsync<MonaryoException>(() => Monaryo.PurchasePackageAsync(package));
            Assert.AreEqual(MonaryoErrorCode.UnknownError, error.Code);
        }

        [Test]
        public async Task AttributeShortcutsUsePlatformKeys()
        {
            await Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
            await Monaryo.SetPushTokenAsync("apns-token");
            Assert.AreEqual("{\"$apnsTokens\":\"apns-token\"}", _platform.LastAttributesJson);
            await Monaryo.SetAdvertisingIdAsync(null);
            Assert.AreEqual("{\"$idfa\":null}", _platform.LastAttributesJson);
            await Monaryo.SetAttConsentStatusAsync(AttConsentStatus.Authorized);
            Assert.AreEqual("{\"$attConsentStatus\":\"authorized\"}", _platform.LastAttributesJson);
            await Monaryo.SetEmailAsync("ayse@example.com");
            Assert.AreEqual("{\"$email\":\"ayse@example.com\"}", _platform.LastAttributesJson);
            var invalid = Assert.ThrowsAsync<MonaryoException>(() => Monaryo.SetAttributesAsync(new Dictionary<string, string> { { "$ip", "1" } }));
            Assert.AreEqual(MonaryoErrorCode.ValidationFailed, invalid.Code);
        }

        [Test]
        public async Task AndroidAndManagedPlatformShortcuts()
        {
            _platform = new FakePlatform("android");
            await Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
            await Monaryo.SetPushTokenAsync("fcm");
            Assert.AreEqual("{\"$fcmTokens\":\"fcm\"}", _platform.LastAttributesJson);
            Assert.AreEqual(MonaryoErrorCode.UnsupportedPlatform,
                Assert.ThrowsAsync<MonaryoException>(() => Monaryo.SetAttConsentStatusAsync(AttConsentStatus.Denied)).Code);

            _platform = new FakePlatform("managed");
            await Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
            Assert.AreEqual(MonaryoErrorCode.UnsupportedPlatform,
                Assert.ThrowsAsync<MonaryoException>(() => Monaryo.SetPushTokenAsync("x")).Code);
        }

        [Test]
        public async Task IdentityAndRestoreFlows()
        {
            await Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
            Assert.AreEqual("user_42", await Monaryo.GetAppUserIdAsync());
            Assert.IsFalse(await Monaryo.IsAnonymousAsync());
            Assert.IsTrue((await Monaryo.LogInAsync("user_42")).Created);
            Assert.AreEqual(MonaryoErrorCode.InvalidAppUserId,
                Assert.ThrowsAsync<MonaryoException>(() => Monaryo.LogInAsync("geçersiz kimlik")).Code);
            Assert.IsNotNull(await Monaryo.LogOutAsync());
            Assert.IsNotNull(await Monaryo.RestorePurchasesAsync());
            await Monaryo.SyncPurchasesAsync();
            Assert.Contains("sync", _platform.Calls);
            await Monaryo.GetCustomerInfoAsync(forceRefresh: true);
            Assert.Contains("getCustomerInfo:True", _platform.Calls);
        }

        [Test]
        public async Task ManagedPlatformEndToEndThroughFacade()
        {
            var transport = new RecordingTransport()
                .Respond(200, Fixtures.ServerOfferings)
                .Respond(200, "{\"subscriber\":" + Fixtures.CustomerInfo + ",\"transaction\":{\"transactionId\":\"test_1\"}}");
            Monaryo.PlatformOverride = _ => new ManagedPlatform(transport, new MemoryKeyValueStore(), "android", true);
            await Monaryo.Configure(new MonaryoConfiguration("mpk_x") { AppUserId = "user_42" });
            var offerings = await Monaryo.GetOfferingsAsync();
            var result = await Monaryo.PurchasePackageAsync(offerings.Current.Monthly);
            Assert.AreEqual("test_1", result.TransactionIdentifier);
            Assert.IsTrue(Monaryo.CachedCustomerInfo.IsEntitlementActive("premium"));
            Assert.AreEqual("android", transport.Requests[1].Headers["X-Monaryo-Platform"]);
        }
    }

    /// <summary>Gönderilen işleri kuyrukta tutan bağlam (Unity ana iş parçacığının yerine).</summary>
    internal sealed class QueueSynchronizationContext : SynchronizationContext
    {
        private readonly Queue<(SendOrPostCallback Callback, object State)> _queue = new Queue<(SendOrPostCallback, object)>();

        public int Pending => _queue.Count;

        public override void Post(SendOrPostCallback d, object state)
        {
            _queue.Enqueue((d, state));
        }
    }
}
