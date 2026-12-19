using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using NUnit.Framework;

namespace MonaryoSdk.Tests
{
    /// <summary>Hata nedeni alanları, hesap kimliği yardımcıları ve olay yükü (sözleşme 3.6.1, 7.5, 7.6).</summary>
    public class PurchaseFailureAndIdentifierTests : ContextFreeFixture
    {
        private static MonaryoException Payload(string json) => MonaryoException.FromPayload((IDictionary<string, object>)Json.Parse(json));

        [Test]
        public void NativeErrorCarriesFailureReasonAndStoreCode()
        {
            var error = Payload("{\"code\":\"store_problem\",\"message\":\"Play Billing hatası\",\"failureReason\":\"store_unavailable\"," +
                                "\"storeCode\":\"SERVICE_UNAVAILABLE(2)\"}");
            Assert.AreEqual(MonaryoErrorCode.StoreError, error.Code, "code değişmez");
            Assert.AreEqual("store_problem", error.NativeCode);
            Assert.AreEqual(PurchaseFailureReason.StoreUnavailable, error.FailureReason);
            Assert.AreEqual("SERVICE_UNAVAILABLE(2)", error.StoreCode);
        }

        [Test]
        public void ErrorsWithoutStoreFailureHaveNoReason()
        {
            var plain = Payload("{\"code\":\"validation_failed\",\"message\":\"x\",\"status\":422}");
            Assert.IsNull(plain.FailureReason);
            Assert.IsNull(plain.StoreCode);
            var empty = Payload("{\"code\":\"store_problem\",\"message\":\"x\",\"failureReason\":\"\",\"storeCode\":null}");
            Assert.IsNull(empty.FailureReason);
            Assert.IsNull(empty.StoreCode);
        }

        [Test]
        public void BridgeResultKeepsCodeAndAddsReason()
        {
            var channel = new RecordingChannel();
            var platform = new NativeBridgePlatform("ios", channel);
            var task = platform.PurchasePackageAsync("default", "$annual");
            platform.HandleResult(channel.Calls.Single().RequestId, false,
                "{\"code\":\"purchase_cancelled\",\"message\":\"iptal\",\"failureReason\":\"cancelled\",\"storeCode\":\"StoreKitError.userCancelled\"}");
            var error = Assert.ThrowsAsync<MonaryoException>(() => task);
            Assert.IsTrue(error.UserCancelled);
            Assert.AreEqual(PurchaseFailureReason.Cancelled, error.FailureReason);
            Assert.AreEqual("StoreKitError.userCancelled", error.StoreCode);
        }

        [Test]
        public void FailureReasonConstantsMatchTheContract()
        {
            var expected = new[]
            {
                "cancelled", "pending", "network_error", "store_unavailable", "billing_unavailable", "insufficient_funds",
                "feature_not_supported", "product_not_available", "product_already_owned", "product_not_owned", "offer_not_eligible", "offer_invalid",
                "not_entitled", "developer_error", "store_problem",
            };
            var actual = typeof(PurchaseFailureReason).GetFields().Select(field => (string)field.GetRawConstantValue()).ToArray();
            CollectionAssert.AreEquivalent(expected, actual);
            Assert.AreEqual("store_problem", PurchaseFailureReason.StoreProblem);
            Assert.AreEqual("offer_not_eligible", PurchaseFailureReason.OfferNotEligible);
        }

        [Test]
        public void AccountIdentifiersMatchTheContractVectors()
        {
            Assert.AreEqual("573baabb-5ca4-5a23-b3a1-18d027eadd8d", Monaryo.AppAccountToken("user_42"));
            Assert.AreEqual("573baabb5ca42a23f3a118d027eadd8dc9bed70e40708a1b1ed9410b00feed0e", Monaryo.ObfuscatedAccountId("user_42"));
            // UTF-8 baytları özetlenir; sonuç kimliğe göre kararlıdır ve yapılandırma gerektirmez.
            Assert.AreEqual(Monaryo.AppAccountToken("kullanıcı_ş"), Monaryo.AppAccountToken("kullanıcı_ş"));
            Assert.AreNotEqual(Monaryo.AppAccountToken("user_42"), Monaryo.AppAccountToken("user_43"));
            StringAssert.IsMatch("^[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$", Monaryo.AppAccountToken("kullanıcı_ş"));
            StringAssert.IsMatch("^[0-9a-f]{64}$", Monaryo.ObfuscatedAccountId("$anon:1"));
            Assert.AreEqual(MonaryoErrorCode.InvalidAppUserId, Assert.Throws<MonaryoException>(() => Monaryo.AppAccountToken(null)).Code);
            Assert.AreEqual(MonaryoErrorCode.InvalidAppUserId, Assert.Throws<MonaryoException>(() => Monaryo.ObfuscatedAccountId(null)).Code);
        }

        [Test]
        public void OutcomeAndErrorCodeFollowTheFailure()
        {
            var cancelled = new MonaryoException(MonaryoErrorCode.PurchaseCancelled, "iptal");
            Assert.AreEqual(PurchaseAttemptEvents.PurchaseCancelled, PurchaseAttemptEvents.PurchaseOutcomeOf(cancelled));
            Assert.AreEqual(PurchaseAttemptEvents.PurchasePending,
                PurchaseAttemptEvents.PurchaseOutcomeOf(new MonaryoException(MonaryoErrorCode.PaymentPending, "bekliyor")));
            // Deneme başlamadan dönen ön koşul hatası olay üretmez; sunucunun aynı kodla reddi üretir.
            Assert.IsNull(PurchaseAttemptEvents.PurchaseOutcomeOf(new MonaryoException(MonaryoErrorCode.PurchaseInProgress, "x")));
            Assert.IsNull(PurchaseAttemptEvents.PurchaseOutcomeOf(new MonaryoException(MonaryoErrorCode.StoreNotAvailable, "x")));
            var rejected = new MonaryoException(MonaryoErrorCode.ValidationFailed, "x", status: 422, nativeCode: "validation_failed");
            Assert.AreEqual(PurchaseAttemptEvents.PurchaseFailed, PurchaseAttemptEvents.PurchaseOutcomeOf(rejected));
            Assert.AreEqual("validation_failed", PurchaseAttemptEvents.ErrorCodeOf(rejected));

            Assert.AreEqual("network_error", PurchaseAttemptEvents.ErrorCodeOf(new MonaryoException(MonaryoErrorCode.NetworkError, "kapalı")));
            Assert.AreEqual("store_problem", PurchaseAttemptEvents.ErrorCodeOf(new MonaryoException(MonaryoErrorCode.StoreError, "x")),
                "tek tip store_error olay kodu değildir");
            Assert.AreEqual("store_problem", PurchaseAttemptEvents.ErrorCodeOf(null));
            var reason = new MonaryoException(MonaryoErrorCode.StoreError, "x") { FailureReason = PurchaseFailureReason.ProductAlreadyOwned };
            Assert.AreEqual("product_already_owned", PurchaseAttemptEvents.ErrorCodeOf(reason));
            var server = new MonaryoException(MonaryoErrorCode.StoreError, "x", status: 422, nativeCode: "store_verification_failed");
            Assert.AreEqual("store_verification_failed", PurchaseAttemptEvents.ErrorCodeOf(server), "sunucunun ham kodu korunur");
        }

        [Test]
        public void PayloadOmitsEmptyFieldsAndRejectsWhatTheServerWould()
        {
            var at = new DateTime(2026, 12, 14, 8, 5, 9, 250, DateTimeKind.Utc);
            var completed = PurchaseAttemptEvents.Create(PurchaseAttemptEvents.PurchaseCompleted, "user_42", at, "stripe", "premium_monthly",
                "default", "$monthly", "tr-TR", null);
            CollectionAssert.AreEquivalent(new[] { "id", "type", "appUserId", "occurredAt", "store", "productId", "offeringId", "packageId", "locale" },
                completed.Keys);
            Assert.AreEqual("2026-12-14T08:05:09Z", completed["occurredAt"]);
            StringAssert.IsMatch("^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$", (string)completed["id"]);
            Assert.IsFalse(completed.ContainsKey("errorCode"), "errorCode yalnız *_failed olaylarında");

            var failure = new MonaryoException(MonaryoErrorCode.StoreError, "x")
            {
                FailureReason = PurchaseFailureReason.StoreUnavailable, StoreCode = "SERVICE_UNAVAILABLE(2)",
            };
            var failed = PurchaseAttemptEvents.Create(PurchaseAttemptEvents.PurchaseFailed, "user_42", at, "test", "p", null, null, "geçersiz etiket", failure);
            Assert.AreEqual("store_unavailable", failed["errorCode"]);
            Assert.AreEqual("SERVICE_UNAVAILABLE(2)", failed["storeCode"]);
            Assert.IsFalse(failed.ContainsKey("offeringId"));
            Assert.IsFalse(failed.ContainsKey("locale"), "geçersiz yerel ayar olayın tamamını reddettirirdi");
            failure.StoreCode = "satır\nsonu";
            Assert.IsFalse(PurchaseAttemptEvents.Create(PurchaseAttemptEvents.PurchaseFailed, "user_42", at, "test", "p", null, null, null, failure)
                .ContainsKey("storeCode"));

            var restore = PurchaseAttemptEvents.Create(PurchaseAttemptEvents.RestoreFailed, "user_42", at, "test", "yok sayılır", null, null, null,
                new MonaryoException(MonaryoErrorCode.NetworkError, "kapalı"));
            Assert.IsFalse(restore.ContainsKey("productId"), "geri yüklemede ürün yoktur");
            Assert.AreEqual("network_error", restore["errorCode"]);

            Assert.IsNull(PurchaseAttemptEvents.Create(PurchaseAttemptEvents.PurchaseCompleted, "user_42", at, "mollie", "p", null, null, null, null));
            Assert.IsNull(PurchaseAttemptEvents.Create(PurchaseAttemptEvents.PurchaseCompleted, "user_42", at, "stripe", null, null, null, null, null));
            Assert.IsNull(PurchaseAttemptEvents.Create(PurchaseAttemptEvents.PurchaseCompleted, null, at, "stripe", "p", null, null, null, null));
        }

        [Test]
        public void QueueKeepsTheNewestHundredAndDropsExpiredOrCorruptRecords()
        {
            var store = new MemoryKeyValueStore();
            var queue = new PurchaseAttemptEventQueue(store);
            var now = new DateTime(2026, 12, 14, 9, 0, 0, DateTimeKind.Utc);
            for (var index = 0; index < 105; index++)
            {
                queue.Append(new Dictionary<string, object> { { "id", "e" + index }, { "occurredAt", "2026-12-14T08:00:00Z" } });
            }
            queue.Append(new Dictionary<string, object> { { "id", "e104" }, { "occurredAt", "2026-12-14T08:00:00Z" } });
            var kept = queue.Load();
            Assert.AreEqual(PurchaseAttemptEventQueue.MaxEvents, kept.Count);
            Assert.AreEqual("e5", kept.First()["id"], "dolunca en eskiler atılır");
            Assert.AreEqual("e104", kept.Last()["id"], "aynı kimlik ikinci kez eklenmez");

            queue.Remove(kept.Skip(2).Select(item => (string)item["id"]).ToList());
            queue.Append(new Dictionary<string, object> { { "id", "eski" }, { "occurredAt", "2026-11-14T09:30:00Z" } });
            queue.Append(new Dictionary<string, object> { { "id", "bozuk" }, { "occurredAt", "dün" } });
            Assert.AreEqual(2, queue.RemoveExpired(now));
            CollectionAssert.AreEqual(new[] { "e5", "e6" }, queue.Load().Select(item => (string)item["id"]));
            queue.Remove(new[] { "e5", "e6" });
            Assert.IsNull(store.Get(PurchaseAttemptEventQueue.StoreKey), "boş kuyruk saklanmaz");

            store.Set(PurchaseAttemptEventQueue.StoreKey, "{bozuk");
            Assert.IsEmpty(queue.Load());
            Assert.IsNull(store.Get(PurchaseAttemptEventQueue.StoreKey));
        }
    }

    /// <summary>Günlük düzeyi, geri yükleme seçeneği, uygulama içi iletiler ve satın alma niyeti: köprü çağrıları.</summary>
    public class NativeBridgeAdditionsTests : ContextFreeFixture
    {
        private static IDictionary<string, object> Args(RecordingChannel channel, int index = 0) =>
            (IDictionary<string, object>)Json.Parse(channel.Calls[index].ArgsJson);

        [Test]
        public void ConfigureSendsLogLevelAndPurchaseIntentFlag()
        {
            var channel = new RecordingChannel();
            var platform = new NativeBridgePlatform("ios", channel);
            _ = platform.ConfigureAsync(new PlatformConfiguration("mpk_x", null, null, new List<string>()));
            Assert.AreEqual("warn", Args(channel)["logLevel"]);
            Assert.AreEqual(false, Args(channel)["handlesPurchaseIntents"]);
            _ = platform.ConfigureAsync(new PlatformConfiguration("mpk_x", null, null, new List<string>(), logLevel: LogLevel.Debug,
                handlesPurchaseIntents: true));
            Assert.AreEqual("debug", Args(channel, 1)["logLevel"]);
            Assert.AreEqual(true, Args(channel, 1)["handlesPurchaseIntents"]);
        }

        [TestCase(LogLevel.None, "none")]
        [TestCase(LogLevel.Error, "error")]
        [TestCase(LogLevel.Warn, "warn")]
        [TestCase(LogLevel.Info, "info")]
        [TestCase(LogLevel.Debug, "debug")]
        public void SetLogLevelSendsTheBridgeValue(LogLevel level, string value)
        {
            var channel = new RecordingChannel();
            _ = new NativeBridgePlatform("android", channel).SetLogLevelAsync(level);
            Assert.AreEqual("setLogLevel", channel.Calls.Single().Method);
            Assert.AreEqual("{\"logLevel\":\"" + value + "\"}", channel.Calls.Single().ArgsJson);
        }

        [Test]
        public void RestoreSendsTheAppStoreSyncOption()
        {
            var channel = new RecordingChannel();
            var platform = new NativeBridgePlatform("ios", channel);
            _ = platform.RestorePurchasesAsync();
            _ = platform.RestorePurchasesAsync(true);
            Assert.AreEqual("restorePurchases", channel.Calls[0].Method);
            Assert.AreEqual("{\"syncWithAppStore\":false}", channel.Calls[0].ArgsJson);
            Assert.AreEqual("{\"syncWithAppStore\":true}", channel.Calls[1].ArgsJson);
            _ = platform.SyncPurchasesAsync();
            Assert.AreEqual("syncPurchases", channel.Calls[2].Method, "sessiz eşitleme App Store parolası istemez");
        }

        [Test]
        public async Task StoreMessagesReachTheRightPlatforms()
        {
            var android = new RecordingChannel();
            var androidPlatform = new NativeBridgePlatform("android", android);
            _ = androidPlatform.ShowInAppMessagesAsync();
            Assert.AreEqual("showInAppMessages", android.Calls.Single().Method);
            await androidPlatform.DeferStoreMessagesAsync();
            Assert.AreEqual(1, android.Calls.Count, "App Store iletilerini bekletmek yalnız iOS'ta vardır");

            var ios = new RecordingChannel();
            var iosPlatform = new NativeBridgePlatform("ios", ios);
            _ = iosPlatform.ShowInAppMessagesAsync();
            _ = iosPlatform.DeferStoreMessagesAsync();
            CollectionAssert.AreEqual(new[] { "showInAppMessages", "deferStoreMessages" }, ios.Calls.Select(call => call.Method).ToArray());
        }

        [Test]
        public async Task PurchaseIntentIsCompletedOnlyOnIos()
        {
            var channel = new RecordingChannel();
            var platform = new NativeBridgePlatform("ios", channel);
            string received = null;
            platform.PurchaseIntentReceived += json => received = json;
            platform.HandlePurchaseIntent("{\"productIdentifier\":\"com.acme.annual\",\"winBackOfferIdentifier\":null}");
            StringAssert.Contains("com.acme.annual", received);

            var task = platform.PurchaseIntentAsync("com.acme.annual");
            Assert.AreEqual("purchaseIntent", channel.Calls.Single().Method);
            Assert.AreEqual("{\"productIdentifier\":\"com.acme.annual\"}", channel.Calls.Single().ArgsJson);
            platform.HandleResult(channel.Calls.Single().RequestId, true, "{\"value\":" + Json.Serialize(new FakePlatform().PurchaseJson()) + "}");
            Assert.AreEqual("2000000123", ModelParser.ParsePurchaseResult(await task).TransactionIdentifier);

            var android = new RecordingChannel();
            var error = Assert.ThrowsAsync<MonaryoException>(() => new NativeBridgePlatform("android", android).PurchaseIntentAsync("p"));
            Assert.AreEqual(MonaryoErrorCode.UnsupportedPlatform, error.Code);
            Assert.IsEmpty(android.Calls);
        }

        [Test]
        public async Task NativePurchasesSendNoEventsFromManagedCode()
        {
            // Yerel köprüde olayları yerel SDK gönderir; C# katmanı yalnız satın alma çağrısını iletir.
            var channel = new RecordingChannel();
            var platform = new NativeBridgePlatform("android", channel);
            var purchase = platform.PurchasePackageAsync("default", "$annual");
            platform.HandleResult(channel.Calls[0].RequestId, false, "{\"code\":\"purchase_cancelled\",\"message\":\"iptal\",\"failureReason\":\"cancelled\"}");
            Assert.ThrowsAsync<MonaryoException>(() => purchase);
            var restore = platform.RestorePurchasesAsync();
            platform.HandleResult(channel.Calls[1].RequestId, true, "{\"value\":" + Json.Serialize(Fixtures.CustomerInfo) + "}");
            Assert.IsNotNull(await restore);
            CollectionAssert.AreEqual(new[] { "purchasePackage", "restorePurchases" }, channel.Calls.Select(call => call.Method));
        }
    }

    /// <summary>Ortak yüzeydeki yeni üyeler (<see cref="Monaryo"/>).</summary>
    public class FacadeAdditionsTests : ContextFreeFixture
    {
        private FakePlatform _platform;
        private List<string> _log;
        private Action<string> _error;
        private Action<string> _warning;
        private Action<string> _info;

        [SetUp]
        public void SetUp()
        {
            Monaryo.ResetForTests();
            _platform = new FakePlatform();
            Monaryo.PlatformOverride = _ => _platform;
            _log = new List<string>();
            _error = MonaryoLog.ErrorSink;
            _warning = MonaryoLog.WarningSink;
            _info = MonaryoLog.InfoSink;
            MonaryoLog.ErrorSink = message => _log.Add("E:" + message);
            MonaryoLog.WarningSink = message => _log.Add("W:" + message);
            MonaryoLog.InfoSink = message => _log.Add("I:" + message);
        }

        [TearDown]
        public void TearDown()
        {
            MonaryoLog.ErrorSink = _error;
            MonaryoLog.WarningSink = _warning;
            MonaryoLog.InfoSink = _info;
            Monaryo.ResetForTests();
        }

        [Test]
        public async Task LogLevelDefaultsToWarnAndReachesThePlatform()
        {
            Assert.AreEqual(LogLevel.Warn, Monaryo.LogLevel);
            Monaryo.LogLevel = LogLevel.Info;
            Assert.IsEmpty(_platform.Calls, "yapılandırmadan önce platform çağrılmaz");
            await Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
            Assert.AreEqual(LogLevel.Info, _platform.Configuration.LogLevel, "düzey yapılandırmayla iletilir");
            Monaryo.LogLevel = LogLevel.Debug;
            Assert.Contains("logLevel:debug", _platform.Calls);
            _platform.QuietCallError = new InvalidOperationException("çöktü");
            Assert.DoesNotThrow(() => Monaryo.LogLevel = LogLevel.None);
            Assert.AreEqual(LogLevel.None, Monaryo.LogLevel);
            Monaryo.ResetForTests();
            Assert.AreEqual(LogLevel.Warn, Monaryo.LogLevel);
        }

        [Test]
        public void LogLevelGatesManagedMessages()
        {
            void WriteAll()
            {
                _log.Clear();
                MonaryoLog.Error("hata");
                MonaryoLog.Warning("uyarı");
                MonaryoLog.Info("bilgi");
                MonaryoLog.Debug("ayrıntı");
            }

            WriteAll();
            CollectionAssert.AreEqual(new[] { "E:[Monaryo] hata", "W:[Monaryo] uyarı" }, _log, "varsayılan düzey warn");
            Monaryo.LogLevel = LogLevel.None;
            WriteAll();
            Assert.IsEmpty(_log);
            Monaryo.LogLevel = LogLevel.Error;
            WriteAll();
            Assert.AreEqual(1, _log.Count);
            Monaryo.LogLevel = LogLevel.Info;
            WriteAll();
            Assert.AreEqual(3, _log.Count);
            Monaryo.LogLevel = LogLevel.Debug;
            WriteAll();
            CollectionAssert.AreEqual(new[] { "E:[Monaryo] hata", "W:[Monaryo] uyarı", "I:[Monaryo] bilgi", "I:[Monaryo] ayrıntı" }, _log);
        }

        [Test]
        public async Task RestorePassesTheAppStoreSyncOption()
        {
            await Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
            Assert.IsNotNull(await Monaryo.RestorePurchasesAsync());
            Assert.AreEqual(false, _platform.LastRestoreSync);
            Assert.IsNotNull(await Monaryo.RestorePurchasesAsync(true));
            Assert.AreEqual(true, _platform.LastRestoreSync);
            // Parametresiz çağrı yöntem grubu olarak da kullanılabilir kalır.
            Func<Task<CustomerInfo>> restore = Monaryo.RestorePurchasesAsync;
            Assert.IsNotNull(await restore());
            Assert.AreEqual(false, _platform.LastRestoreSync);
        }

        [Test]
        public async Task ShowInAppMessagesNeverThrows()
        {
            Assert.DoesNotThrow(Monaryo.ShowInAppMessages, "yapılandırmadan önce hiçbir şey yapmaz");
            Assert.IsEmpty(_platform.Calls);
            await Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
            Monaryo.ShowInAppMessages();
            Assert.Contains("inAppMessages", _platform.Calls);
            _platform.QuietCallError = new MonaryoException(MonaryoErrorCode.StoreError, "Play yanıt vermedi");
            Assert.DoesNotThrow(Monaryo.ShowInAppMessages);
            Assert.IsTrue(_log.Any(line => line.StartsWith("W:", StringComparison.Ordinal) && line.Contains("store_error")), "sorun yalnız günlüğe yazılır");
        }

        [Test]
        public async Task DeferStoreMessagesNeverThrows()
        {
            Assert.DoesNotThrow(Monaryo.DeferStoreMessages, "yapılandırmadan önce hiçbir şey yapmaz");
            Assert.IsEmpty(_platform.Calls);
            await Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
            Monaryo.DeferStoreMessages();
            Assert.Contains("deferStoreMessages", _platform.Calls);
            _platform.QuietCallError = new MonaryoException(MonaryoErrorCode.StoreError, "StoreKit yanıt vermedi");
            Assert.DoesNotThrow(Monaryo.DeferStoreMessages);
        }

        [Test]
        public void PaywallVariablesAreSentOverTheBridge()
        {
            var channel = new RecordingChannel();
            _ = new NativeBridgePlatform("android", channel).SetPaywallVariablesAsync("{\"plan\":\"pro\"}");
            Assert.AreEqual("setPaywallVariables", channel.Calls.Single().Method);
            Assert.AreEqual("{\"variablesJson\":\"{\\\"plan\\\":\\\"pro\\\"}\"}", channel.Calls.Single().ArgsJson);
        }

        [Test]
        public async Task PaywallVariablesReachThePlatformWithoutNullValues()
        {
            await Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
            await Monaryo.SetPaywallVariablesAsync(new Dictionary<string, string> { { "firstName", "Ada" }, { "plan", null } });
            Assert.Contains("paywallVariables:{\"firstName\":\"Ada\"}", _platform.Calls);
            MonaryoException error = null;
            try
            {
                await Monaryo.SetPaywallVariablesAsync(null);
            }
            catch (MonaryoException caught)
            {
                error = caught;
            }
            Assert.AreEqual(MonaryoErrorCode.ValidationFailed, error?.Code);
        }

        [Test]
        public async Task PurchaseIntentIsDeferredToTheListenerAndCompletedOnRequest()
        {
            await Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
            Assert.IsFalse(_platform.Configuration.HandlesPurchaseIntents, "dinleyici yoksa yerel varsayılan (hemen satın alma) korunur");
            Assert.DoesNotThrow(() => _platform.EmitPurchaseIntent("{\"productIdentifier\":\"p\"}"));

            var received = new List<StorePurchaseIntent>();
            await Monaryo.Configure(new MonaryoConfiguration("mpk_x") { OnPurchaseIntent = received.Add });
            Assert.IsTrue(_platform.Configuration.HandlesPurchaseIntents);
            _platform.EmitPurchaseIntent("{\"productIdentifier\":\"com.acme.annual\",\"winBackOfferIdentifier\":\"winback_1\"}");
            _platform.EmitPurchaseIntent("{\"productIdentifier\":\"com.acme.monthly\",\"winBackOfferIdentifier\":null}");
            _platform.EmitPurchaseIntent("bozuk");
            Assert.AreEqual(2, received.Count);
            Assert.AreEqual("com.acme.annual", received[0].ProductIdentifier);
            Assert.AreEqual("winback_1", received[0].WinBackOfferIdentifier);
            Assert.IsNull(received[1].WinBackOfferIdentifier);

            var result = await Monaryo.PurchaseIntentAsync(received[0]);
            Assert.AreEqual("2000000123", result.TransactionIdentifier);
            Assert.Contains("purchaseIntent:com.acme.annual", _platform.Calls);
            Assert.AreEqual(MonaryoErrorCode.ProductNotAvailable,
                Assert.ThrowsAsync<MonaryoException>(() => Monaryo.PurchaseIntentAsync(null)).Code);
        }

        [Test]
        public async Task PurchaseIntentSharesThePurchaseLockAndListenerErrorsAreContained()
        {
            StorePurchaseIntent intent = null;
            await Monaryo.Configure(new MonaryoConfiguration("mpk_x")
            {
                OnPurchaseIntent = value =>
                {
                    intent = value;
                    throw new InvalidOperationException("dinleyici çöktü");
                },
            });
            Assert.DoesNotThrow(() => _platform.EmitPurchaseIntent("{\"productIdentifier\":\"com.acme.annual\"}"));
            Assert.IsNotNull(intent);
            _platform.PendingPurchase = new TaskCompletionSource<string>();
            var first = Monaryo.PurchaseIntentAsync(intent);
            var package = new Package("$annual", "default", null);
            Assert.AreEqual(MonaryoErrorCode.PurchaseInProgress,
                Assert.ThrowsAsync<MonaryoException>(() => Monaryo.PurchasePackageAsync(package)).Code);
            _platform.PendingPurchase.SetResult(_platform.PurchaseJson());
            Assert.IsNotNull(await first);
        }

        [TestCase("android")]
        [TestCase("managed")]
        public async Task PurchaseIntentIsUnsupportedOffIos(string name)
        {
            _platform = new FakePlatform(name);
            StorePurchaseIntent intent = ModelParser.ParsePurchaseIntent("{\"productIdentifier\":\"p\"}");
            await Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
            Assert.AreEqual(MonaryoErrorCode.UnsupportedPlatform,
                Assert.ThrowsAsync<MonaryoException>(() => Monaryo.PurchaseIntentAsync(intent)).Code);
            Assert.IsFalse(_platform.Calls.Any(call => call.StartsWith("purchaseIntent", StringComparison.Ordinal)));
        }
    }

    /// <summary>Yönetilen istemcinin Test Store denemeleri için gönderdiği olaylar ve kalıcı kuyruk (sözleşme 3.6, 3.6.1).</summary>
    public class ManagedAttemptEventTests : ContextFreeFixture
    {
        private const string Purchase = "{\"subscriber\":" + Fixtures.CustomerInfo + ",\"transaction\":{\"transactionId\":\"test_abc\",\"store\":\"test\"}}";
        private const string Subscriber = "{\"subscriber\":" + Fixtures.CustomerInfo + "}";
        private RecordingTransport _transport;
        private MemoryKeyValueStore _store;
        private DateTime _now;

        [SetUp]
        public void SetUp()
        {
            _transport = new RecordingTransport();
            _store = new MemoryKeyValueStore();
            _now = new DateTime(2026, 12, 14, 9, 30, 0, DateTimeKind.Utc);
        }

        private async Task<ManagedPlatform> Configured(bool useTestStore = true, bool observerMode = false, IWebBrowser browser = null)
        {
            var managed = new ManagedPlatform(_transport, _store, "ios", useTestStore, () => _now, _ => Task.CompletedTask, browser: browser);
            await managed.ConfigureAsync(new PlatformConfiguration("mpk_test", "user_42", null, new List<string>(), observerMode: observerMode));
            return managed;
        }

        private IDictionary<string, object> SingleEvent() => _transport.Events.Sent.Single();

        private string Queue => _store.Get(PurchaseAttemptEventQueue.StoreKey);

        [Test]
        public async Task TestStorePurchaseReportsCompletion()
        {
            var managed = await Configured(browser: new FakeBrowser());
            _transport.Respond(200, Fixtures.ServerOfferings).Respond(200, Purchase);
            await managed.PurchasePackageAsync("default", "$annual");

            var request = _transport.Events.Requests.Single();
            StringAssert.EndsWith("/sdk/v1/events", request.Url);
            Assert.AreEqual("Bearer mpk_test", request.Headers["Authorization"]);
            var sent = SingleEvent();
            CollectionAssert.AreEquivalent(new[] { "id", "type", "appUserId", "occurredAt", "store", "productId", "offeringId", "packageId", "locale" },
                sent.Keys);
            Assert.AreEqual("purchase_completed", sent["type"]);
            Assert.AreEqual("user_42", sent["appUserId"]);
            Assert.AreEqual("test", sent["store"]);
            Assert.AreEqual("com.acme.premium.annual", sent["productId"]);
            Assert.AreEqual("default", sent["offeringId"]);
            Assert.AreEqual("$annual", sent["packageId"]);
            Assert.AreEqual("tr-TR", sent["locale"]);
            Assert.AreEqual("2026-12-14T09:30:00Z", sent["occurredAt"]);
            Assert.IsNull(Queue, "gönderilen olay kuyruktan silinir");
            Assert.AreEqual(2, _transport.Requests.Count, "olay isteği satın alma isteklerinden ayrıdır");
        }

        [Test]
        public async Task TestStoreFailuresReportTheServerOrNetworkCode()
        {
            var managed = await Configured();
            _transport.Respond(200, Fixtures.ServerOfferings)
                .Respond(409, "{\"status\":409,\"code\":\"test_store_disabled\",\"title\":\"Conflict\",\"detail\":\"kapalı\"}");
            var error = Assert.ThrowsAsync<MonaryoException>(() => managed.PurchasePackageAsync("default", "$annual"));
            Assert.AreEqual(MonaryoErrorCode.TestStoreDisabled, error.Code, "olay uygulamanın yakaladığı hatayı değiştirmez");
            var failed = SingleEvent();
            Assert.AreEqual("purchase_failed", failed["type"]);
            Assert.AreEqual("test_store_disabled", failed["errorCode"]);
            Assert.AreEqual("com.acme.premium.annual", failed["productId"]);
            Assert.IsFalse(failed.ContainsKey("storeCode"));

            _transport.Fail(new MonaryoException(MonaryoErrorCode.NetworkError, "kapalı"));
            Assert.AreEqual(MonaryoErrorCode.NetworkError,
                Assert.ThrowsAsync<MonaryoException>(() => managed.PurchasePackageAsync("default", "$annual")).Code);
            var offline = _transport.Events.Sent.Last();
            Assert.AreEqual("purchase_failed", offline["type"]);
            Assert.AreEqual("network_error", offline["errorCode"]);
            Assert.AreEqual(2, _transport.Events.Sent.Count, "her deneme için tek sonuç olayı");
        }

        [Test]
        public async Task AttemptsThatNeverStartReportNothing()
        {
            var managed = await Configured();
            _transport.Respond(200, Fixtures.ServerOfferings).Respond(200, Fixtures.ServerOfferings);
            Assert.ThrowsAsync<MonaryoException>(() => managed.PurchasePackageAsync("default", "$weekly"));
            var web = await Configured(useTestStore: false);
            Assert.AreEqual(MonaryoErrorCode.StoreNotAvailable,
                Assert.ThrowsAsync<MonaryoException>(() => web.RestorePurchasesAsync()).Code);
            Assert.IsEmpty(_transport.Events.Requests);
            Assert.IsNull(Queue);
        }

        [Test]
        public async Task TestStoreRestoreReportsWithoutProduct()
        {
            var managed = await Configured();
            _transport.Respond(200, Subscriber);
            Assert.IsNotNull(await managed.RestorePurchasesAsync(syncWithAppStore: true));
            var completed = SingleEvent();
            Assert.AreEqual("restore_completed", completed["type"]);
            Assert.AreEqual("test", completed["store"]);
            Assert.IsFalse(completed.ContainsKey("productId"));
            Assert.IsFalse(completed.ContainsKey("errorCode"));

            _transport.Respond(404, "{\"status\":404,\"code\":\"subscriber_not_found\",\"title\":\"Not Found\"}");
            Assert.ThrowsAsync<MonaryoException>(() => managed.RestorePurchasesAsync());
            var failed = _transport.Events.Sent.Last();
            Assert.AreEqual("restore_failed", failed["type"]);
            Assert.AreEqual("subscriber_not_found", failed["errorCode"]);
            Assert.IsFalse(failed.ContainsKey("productId"));
        }

        [Test]
        public async Task ObserverModeSendsNoEvents()
        {
            var managed = await Configured(observerMode: true);
            _transport.Respond(200, Fixtures.ServerOfferings).Respond(200, Purchase).Respond(200, Subscriber);
            await managed.PurchasePackageAsync("default", "$annual");
            await managed.RestorePurchasesAsync();
            Assert.IsEmpty(_transport.Events.Requests);
            Assert.IsNull(Queue);
        }

        [Test]
        public async Task UnsentEventsSurviveRestartAndKeepTheirId()
        {
            var managed = await Configured();
            _transport.Events.Fail(new MonaryoException(MonaryoErrorCode.NetworkError, "kapalı"));
            _transport.Respond(200, Fixtures.ServerOfferings).Respond(200, Purchase);
            Assert.IsNotNull(await managed.PurchasePackageAsync("default", "$annual"), "olay gönderilemese de satın alma başarılıdır");
            var first = SingleEvent();
            Assert.IsNotNull(Queue, "gönderilemeyen olay cihazda bekler");

            // Uygulama yeniden açılır: kuyruk yapılandırmada aynı kimlikle yeniden gönderilir.
            await Configured();
            Assert.AreEqual(2, _transport.Events.Requests.Count);
            var resent = EventRecorder.BatchOf(_transport.Events.Requests[1]).Single();
            Assert.AreEqual(first["id"], resent["id"]);
            Assert.AreEqual(first["occurredAt"], resent["occurredAt"]);
            Assert.IsNull(Queue);
            await Configured();
            Assert.AreEqual(2, _transport.Events.Requests.Count, "boş kuyruk için istek atılmaz");
        }

        [Test]
        public async Task PermanentRejectionDropsEventsButRateLimitKeepsThem()
        {
            var managed = await Configured();
            _transport.Events.Respond(422, "{\"status\":422,\"code\":\"validation_failed\",\"title\":\"x\"}");
            _transport.Respond(200, Subscriber);
            await managed.RestorePurchasesAsync();
            Assert.AreEqual(1, _transport.Events.Requests.Count);
            Assert.IsNull(Queue, "aynı gövde yeniden gönderilse de kabul edilmez");

            for (var attempt = 0; attempt < 3; attempt++) _transport.Events.Respond(429, "{\"status\":429,\"code\":\"rate_limited\",\"title\":\"x\"}");
            _transport.Respond(200, Subscriber);
            await managed.RestorePurchasesAsync();
            Assert.IsNotNull(Queue, "hız sınırında olay kuyrukta kalır");
            await managed.FlushEventsAsync();
            Assert.IsNull(Queue);
        }

        [Test]
        public async Task QueueIsSentInBatchesOfFiftyAndExpiredEventsAreDropped()
        {
            var queue = new PurchaseAttemptEventQueue(_store);
            queue.Append(new Dictionary<string, object> { { "id", "eski" }, { "type", "restore_completed" }, { "occurredAt", "2026-11-01T00:00:00Z" } });
            for (var index = 0; index < 60; index++)
            {
                queue.Append(new Dictionary<string, object> { { "id", "e" + index }, { "type", "restore_completed" }, { "occurredAt", "2026-12-14T09:00:00Z" } });
            }
            await Configured();
            CollectionAssert.AreEqual(new[] { 50, 10 }, _transport.Events.Requests.Select(request => EventRecorder.BatchOf(request).Count));
            Assert.IsFalse(_transport.Events.Sent.Any(item => (string)item["id"] == "eski"), "30 günü geçen olay gönderilmez");
            Assert.AreEqual("e0", _transport.Events.Sent.First()["id"], "eskiden yeniye");
            Assert.IsNull(Queue);
        }
    }
}
