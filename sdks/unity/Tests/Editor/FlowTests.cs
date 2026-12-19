using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using NUnit.Framework;

namespace MonaryoSdk.Tests
{
    /// <summary>Köprünün akış sonucu yükünün (<c>{ type, answers, lastScreenId?, error? }</c>) çözümü.</summary>
    public class FlowModelTests
    {
        [Test]
        public void ParsesCompletedDismissedAndErrorResults()
        {
            var completed = ModelParser.ParseFlowResult(Fixtures.FlowCompleted);
            Assert.AreEqual(FlowResultType.Completed, completed.Type);
            CollectionAssert.AreEqual(new[] { "work" }, completed.Answers["goal"]);
            CollectionAssert.AreEqual(new[] { "notes", "habits" }, completed.Answers["topics"]);
            Assert.AreEqual("offer", completed.LastScreenId);
            Assert.IsNull(completed.Error);

            // Akış yüklenirken kapatıldıysa yanıt ve son ekran yoktur.
            var dismissed = ModelParser.ParseFlowResult("{\"type\":\"dismissed\"}");
            Assert.AreEqual(FlowResultType.Dismissed, dismissed.Type);
            Assert.AreEqual(0, dismissed.Answers.Count);
            Assert.IsNull(dismissed.LastScreenId);

            var error = ModelParser.ParseFlowResult("{\"type\":\"error\",\"error\":{\"code\":\"flow_not_found\",\"message\":\"yok\",\"status\":404}}");
            Assert.AreEqual(FlowResultType.Error, error.Type);
            Assert.AreEqual(MonaryoErrorCode.FlowNotFound, error.Error.Code);
            Assert.AreEqual(404, error.Error.Status);
            Assert.AreEqual(0, error.Answers.Count);
        }

        [Test]
        public void MalformedResultsAreUnexpected()
        {
            foreach (var json in new[]
                     {
                         "{\"type\":\"bilinmeyen\"}",
                         "{\"type\":\"completed\",\"answers\":{\"goal\":\"work\"}}",
                         "{\"type\":\"completed\",\"answers\":{\"goal\":[1]}}",
                         "[]",
                     })
            {
                var error = Assert.Throws<MonaryoException>(() => ModelParser.ParseFlowResult(json), json);
                Assert.AreEqual(MonaryoErrorCode.UnexpectedResponse, error.Code);
            }
        }

        [Test]
        public void FlowIdFollowsTheContractPattern()
        {
            foreach (var flowId in new[] { null, "", "Onboarding", "1akis", "a", "akış", "onboarding flow", "onboarding\n", new string('a', 64) })
            {
                var error = Assert.Throws<MonaryoException>(() => Validation.FlowId(flowId), flowId);
                Assert.AreEqual(MonaryoErrorCode.ValidationFailed, error.Code);
                Assert.AreEqual("invalid", error.Fields["flowId"]);
            }
            Assert.AreEqual("onboarding-v2", Validation.FlowId("onboarding-v2"));
            Assert.AreEqual(new string('a', 63), Validation.FlowId(new string('a', 63)));
        }
    }

    /// <summary>Yerel köprü protokolü: <c>presentFlow</c> çağrısı, bildirim izni isteği ve yanıtı.</summary>
    public class FlowBridgeTests : ContextFreeFixture
    {
        private static string Value(string json) => "{\"value\":" + Json.Serialize(json) + "}";

        [Test]
        public async Task GetFlowSendsIdAndReturnsTheDocument()
        {
            var channel = new RecordingChannel();
            var platform = new NativeBridgePlatform("ios", channel);
            var flow = platform.GetFlowAsync("onboarding");
            Assert.AreEqual("getFlow", channel.Calls[0].Method);
            Assert.AreEqual("{\"flowId\":\"onboarding\"}", channel.Calls[0].ArgsJson);
            platform.HandleResult(channel.Calls[0].RequestId, true, Value("{\"id\":\"onboarding\",\"version\":2,\"document\":{\"a\":1}}"));
            var parsed = ModelParser.ParseFlow(await flow);
            Assert.AreEqual("onboarding", parsed.Id);
            Assert.AreEqual(2, parsed.Version);
            Assert.AreEqual("{\"a\":1}", parsed.DocumentJson);
        }

        [Test]
        public async Task PresentFlowSendsIdAndReturnsResultJson()
        {
            var channel = new RecordingChannel();
            var platform = new NativeBridgePlatform("android", channel);
            var flow = platform.PresentFlowAsync("onboarding", null);
            Assert.AreEqual("presentFlow", channel.Calls[0].Method);
            Assert.AreEqual("{\"flowId\":\"onboarding\",\"handlesNotifications\":false}", channel.Calls[0].ArgsJson);
            platform.HandleResult(channel.Calls[0].RequestId, true, Value(Fixtures.FlowCompleted));
            Assert.AreEqual(FlowResultType.Completed, ModelParser.ParseFlowResult(await flow).Type);
        }

        [Test]
        public async Task NotificationRequestIsAnsweredThroughTheBridge()
        {
            var channel = new RecordingChannel();
            var platform = new NativeBridgePlatform("ios", channel);
            var asked = 0;
            var flow = platform.PresentFlowAsync("onboarding", () =>
            {
                asked++;
                return Task.FromResult(true);
            });
            StringAssert.Contains("\"handlesNotifications\":true", channel.Calls[0].ArgsJson);

            platform.HandleFlowNotifications("istek-1");
            Assert.AreEqual(1, asked);
            Assert.AreEqual("resolveFlowNotifications", channel.Calls[1].Method);
            Assert.AreEqual("{\"requestId\":\"istek-1\",\"granted\":true}", channel.Calls[1].ArgsJson);
            platform.HandleResult(channel.Calls[1].RequestId, true, "{\"value\":null}");

            platform.HandleResult(channel.Calls[0].RequestId, true, Value("{\"type\":\"dismissed\",\"answers\":{},\"lastScreenId\":\"notifications\"}"));
            Assert.AreEqual("notifications", ModelParser.ParseFlowResult(await flow).LastScreenId);
            Assert.AreEqual(0, platform.PendingCount);
        }

        [Test]
        public void FailingOrMissingCallbackCountsAsDenied()
        {
            var channel = new RecordingChannel();
            var platform = new NativeBridgePlatform("ios", channel);
            _ = platform.PresentFlowAsync("onboarding", () => throw new InvalidOperationException("izin sorulamadı"));
            platform.HandleFlowNotifications("istek-2");
            Assert.AreEqual("{\"requestId\":\"istek-2\",\"granted\":false}", channel.Calls[1].ArgsJson);
            // Yanıt reddedilse de (akış bu arada kapandı) hata dışarı sızmaz.
            platform.HandleResult(channel.Calls[1].RequestId, false, "{\"code\":\"unknown_error\",\"message\":\"akış kapandı\"}");

            // Akış kapandıktan sonra gelen istek geri çağrıyı çağırmaz; izin verilmemiş olarak yanıtlanır.
            platform.HandleResult(channel.Calls[0].RequestId, true, Value(Fixtures.FlowCompleted));
            platform.HandleFlowNotifications("istek-3");
            Assert.AreEqual("{\"requestId\":\"istek-3\",\"granted\":false}", channel.Calls[2].ArgsJson);

            // Boş istek kimliği yok sayılır.
            platform.HandleFlowNotifications(null);
            platform.HandleFlowNotifications("");
            Assert.AreEqual(3, channel.Calls.Count);
        }

        [Test]
        public void FlowErrorsFromTheBridgeKeepCodeAndStatus()
        {
            var channel = new RecordingChannel();
            var platform = new NativeBridgePlatform("ios", channel);
            var flow = platform.PresentFlowAsync("onboarding", null);
            platform.HandleResult(channel.Calls[0].RequestId, false, "{\"code\":\"flow_not_found\",\"message\":\"yok\",\"status\":404,\"traceId\":\"t1\"}");
            var error = Assert.ThrowsAsync<MonaryoException>(() => flow);
            Assert.AreEqual(MonaryoErrorCode.FlowNotFound, error.Code);
            Assert.AreEqual(404, error.Status);
            Assert.AreEqual("t1", error.TraceId);
        }
    }

    /// <summary><c>Monaryo.PresentFlowAsync</c>: doğrulama, sonuç eşlemesi, olay ve bildirim izni geri çağrısı.</summary>
    public class FlowClientTests : ContextFreeFixture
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
        public async Task FlowResultIsReturnedAndRaisesEvent()
        {
            await Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
            var events = new List<FlowResult>();
            Monaryo.FlowClosed += events.Add;
            Monaryo.FlowClosed += _ => throw new InvalidOperationException("dinleyici hatası SDK'yı durdurmamalı");
            var result = await Monaryo.PresentFlowAsync("onboarding");
            Assert.AreEqual(FlowResultType.Completed, result.Type);
            CollectionAssert.AreEqual(new[] { "notes", "habits" }, result.Answers["topics"]);
            Assert.AreEqual("offer", result.LastScreenId);
            Assert.AreSame(result, events.Single());
            // Geri çağrı verilmediyse izin uygulamaya sorulmaz.
            Assert.Contains("flow:onboarding", _platform.Calls);
            Assert.IsNull(_platform.FlowNotifications);
            // Öznitelikler sunucuda flow_answer olaylarından yazılır; SDK ayrıca öznitelik göndermez.
            Assert.IsNull(_platform.LastAttributesJson);

            _platform.FlowResultJson = "{\"type\":\"dismissed\",\"answers\":{},\"lastScreenId\":\"welcome\"}";
            Assert.AreEqual(FlowResultType.Dismissed, (await Monaryo.PresentFlowAsync("onboarding")).Type);
            Assert.AreEqual(2, events.Count);
        }

        [Test]
        public async Task FlowErrorsAreResultsNotExceptions()
        {
            await Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
            _platform.FlowResultJson = "{\"type\":\"error\",\"error\":{\"code\":\"flow_not_found\",\"message\":\"yok\",\"status\":404}}";
            var notFound = await Monaryo.PresentFlowAsync("onboarding");
            Assert.AreEqual(FlowResultType.Error, notFound.Type);
            Assert.AreEqual(MonaryoErrorCode.FlowNotFound, notFound.Error.Code);

            // Köprü reddederse (iOS/Android) hata yine sonuç olur; yerel kod tek tipe çevrilir.
            _platform.PendingFlow = new TaskCompletionSource<string>();
            _platform.PendingFlow.SetException(MonaryoException.FromPayload(new Dictionary<string, object>
            {
                { "code", "decoding_failed" },
                { "message", "Akış belgesi çözülemedi" },
            }));
            var undecodable = await Monaryo.PresentFlowAsync("onboarding");
            Assert.AreEqual(FlowResultType.Error, undecodable.Type);
            Assert.AreEqual(MonaryoErrorCode.UnexpectedResponse, undecodable.Error.Code);

            _platform.PendingFlow = null;
            _platform.FlowResultJson = "{\"type\":\"baska\"}";
            Assert.AreEqual(MonaryoErrorCode.UnexpectedResponse, (await Monaryo.PresentFlowAsync("onboarding")).Error.Code);
        }

        [Test]
        public async Task GetFlowReturnsTheDocumentAndThrowsErrors()
        {
            var notConfigured = Assert.ThrowsAsync<MonaryoException>(() => Monaryo.GetFlowAsync("onboarding"));
            Assert.AreEqual(MonaryoErrorCode.NotConfigured, notConfigured.Code);

            await Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
            var flow = await Monaryo.GetFlowAsync("onboarding");
            Assert.AreEqual("onboarding", flow.Id);
            Assert.AreEqual(3, flow.Version);
            StringAssert.Contains("\"x-future\":true", flow.DocumentJson, "bilinmeyen alanlar korunur");
            Assert.Contains("getFlow:onboarding", _platform.Calls);

            var invalid = Assert.ThrowsAsync<MonaryoException>(() => Monaryo.GetFlowAsync("Bad Id"));
            Assert.AreEqual(MonaryoErrorCode.ValidationFailed, invalid.Code);

            _platform.FlowError = new MonaryoException(MonaryoErrorCode.FlowNotFound, "Akış yayında değil.");
            var missing = Assert.ThrowsAsync<MonaryoException>(() => Monaryo.GetFlowAsync("onboarding"));
            Assert.AreEqual(MonaryoErrorCode.FlowNotFound, missing.Code);

            _platform.FlowError = null;
            _platform.FlowJson = "{\"id\":\"onboarding\",\"version\":0,\"document\":{}}";
            var broken = Assert.ThrowsAsync<MonaryoException>(() => Monaryo.GetFlowAsync("onboarding"));
            Assert.AreEqual(MonaryoErrorCode.UnexpectedResponse, broken.Code);
        }

        [Test]
        public async Task InvalidFlowIdAndMissingConfigurationThrow()
        {
            var notConfigured = Assert.ThrowsAsync<MonaryoException>(() => Monaryo.PresentFlowAsync("onboarding"));
            Assert.AreEqual(MonaryoErrorCode.NotConfigured, notConfigured.Code);

            await Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
            var invalid = Assert.ThrowsAsync<MonaryoException>(() => Monaryo.PresentFlowAsync("Onboarding Flow"));
            Assert.AreEqual(MonaryoErrorCode.ValidationFailed, invalid.Code);
            Assert.AreEqual("invalid", invalid.Fields["flowId"]);
            Assert.IsFalse(_platform.Calls.Any(call => call.StartsWith("flow:", StringComparison.Ordinal)));
        }

        [Test]
        public async Task NotificationCallbackAnswersTheOpenFlow()
        {
            await Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
            _platform.PendingFlow = new TaskCompletionSource<string>();
            var asked = 0;
            var flow = Monaryo.PresentFlowAsync("onboarding", new FlowOptions
            {
                OnRequestNotifications = () =>
                {
                    asked++;
                    return Task.FromResult(true);
                },
            });
            Assert.Contains("flow:onboarding+notifications", _platform.Calls);
            Assert.IsTrue(await _platform.FlowNotifications());
            Assert.AreEqual(1, asked);

            _platform.PendingFlow.SetResult(Fixtures.FlowCompleted);
            Assert.AreEqual(FlowResultType.Completed, (await flow).Type);
        }

        [Test]
        public async Task FailingNotificationCallbackCountsAsDenied()
        {
            await Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
            _platform.PendingFlow = new TaskCompletionSource<string>();
            var logged = new List<string>();
            var previousSink = MonaryoLog.ErrorSink;
            MonaryoLog.ErrorSink = logged.Add;
            try
            {
                var flow = Monaryo.PresentFlowAsync("onboarding", new FlowOptions
                {
                    OnRequestNotifications = () => throw new InvalidOperationException("izin sorulamadı"),
                });
                Assert.IsFalse(await _platform.FlowNotifications());
                StringAssert.Contains("OnRequestNotifications", logged.Single());
                _platform.PendingFlow.SetResult(Fixtures.FlowCompleted);
                await flow;
            }
            finally
            {
                MonaryoLog.ErrorSink = previousSink;
            }
        }

        [Test]
        public async Task NotificationCallbackRunsOnCapturedContext()
        {
            var context = new QueueSynchronizationContext();
            var previous = SynchronizationContext.Current;
            SynchronizationContext.SetSynchronizationContext(context);
            try
            {
                _ = Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
            }
            finally
            {
                SynchronizationContext.SetSynchronizationContext(previous);
            }
            _platform.PendingFlow = new TaskCompletionSource<string>();
            var asked = 0;
            _ = Monaryo.PresentFlowAsync("onboarding", new FlowOptions
            {
                OnRequestNotifications = () =>
                {
                    asked++;
                    return Task.FromResult(true);
                },
            });
            var pendingBefore = context.Pending;
            var answer = _platform.FlowNotifications();
            Assert.AreEqual(0, asked, "Geri çağrı köprü iş parçacığında değil, yakalanan bağlamda çalışır.");
            Assert.AreEqual(pendingBefore + 1, context.Pending);
            Assert.IsFalse(answer.IsCompleted);
            _platform.PendingFlow.SetResult(Fixtures.FlowCompleted);
            await Task.CompletedTask;
        }

        [Test]
        public async Task SecondFlowWhileOneIsOpenIsAnErrorResult()
        {
            await Monaryo.Configure(new MonaryoConfiguration("mpk_x"));
            _platform.PendingFlow = new TaskCompletionSource<string>();
            var first = Monaryo.PresentFlowAsync("onboarding");
            var second = await Monaryo.PresentFlowAsync("survey");
            Assert.AreEqual(FlowResultType.Error, second.Type);
            Assert.AreEqual(MonaryoErrorCode.PresentationUnavailable, second.Error.Code);
            Assert.IsFalse(_platform.Calls.Contains("flow:survey"));

            _platform.PendingFlow.SetResult(Fixtures.FlowCompleted);
            await first;
            _platform.PendingFlow = null;
            Assert.AreEqual(FlowResultType.Completed, (await Monaryo.PresentFlowAsync("survey")).Type, "Kilit ilk akış kapanınca açılır.");
        }
    }
}
