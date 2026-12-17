using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using NUnit.Framework;

namespace MonaryoSdk.Tests
{
    /// <summary>Oyun cüzdanı (sözleşme 3.10): yönetilen istemci ve statik cephe uçtan uca.</summary>
    public class WalletTests : ContextFreeFixture
    {
        private const string Path = "https://api.monaryo.com/sdk/v1/subscribers/user_42/wallet";
        private RecordingTransport _transport;
        private DateTime _now;

        [SetUp]
        public void SetUp()
        {
            Monaryo.ResetForTests();
            _transport = new RecordingTransport();
            _now = new DateTime(2026, 12, 12, 9, 30, 0, DateTimeKind.Utc);
        }

        [TearDown]
        public void TearDown()
        {
            Monaryo.ResetForTests();
        }

        private async Task Configure(EntitlementVerificationMode mode = EntitlementVerificationMode.Disabled)
        {
            Monaryo.PlatformOverride = _ => new ManagedPlatform(_transport, new MemoryKeyValueStore(), "ios", true, () => _now, __ => Task.CompletedTask);
            await Monaryo.Configure(new MonaryoConfiguration("mpk_test")
            {
                AppUserId = "user_42",
                EntitlementVerification = mode,
                SigningPublicKeys = new List<string> { SignatureVectors.PublicKey },
            });
        }

        private List<string> Keys() => _transport.Requests.Select(request => request.Headers["Idempotency-Key"]).ToList();

        [Test]
        public async Task ReadsBalancesAsInt64AndDoesNotFallBackToOldValue()
        {
            await Configure();
            _transport.Respond(200, Fixtures.Wallet).Fail(new InvalidOperationException("bağlantı yok"));
            var wallet = await Monaryo.GetWalletAsync();
            Assert.AreEqual("user_42", wallet.AppUserId);
            CollectionAssert.AreEqual(new[] { 0L, 9007199254740993L }, wallet.Balances.Select(item => item.Balance));
            Assert.IsNull(wallet.Balances[0].UpdatedAt);
            Assert.AreEqual(_now, wallet.Balances[1].UpdatedAt);
            Assert.AreEqual(VerificationResult.NotRequested, wallet.Verification);
            Assert.AreEqual("GET", _transport.Requests[0].Method);
            Assert.AreEqual(Path, _transport.Requests[0].Url);
            Assert.AreEqual(MonaryoErrorCode.NetworkError, Assert.ThrowsAsync<MonaryoException>(() => Monaryo.GetWalletAsync()).Code);
        }

        [TestCase("1.5")]
        [TestCase("99999999999999999999")]
        [TestCase("\"5\"")]
        public async Task RejectsBalancesThatAreNotInt64(string balance)
        {
            await Configure();
            _transport.Respond(200, Fixtures.Wallet.Replace("9007199254740993", balance));
            Assert.AreEqual(MonaryoErrorCode.UnexpectedResponse, Assert.ThrowsAsync<MonaryoException>(() => Monaryo.GetWalletAsync()).Code);
        }

        [Test]
        public async Task SpendSendsContractBodyAndNewKeyPerCall()
        {
            await Configure();
            _transport.Respond(200, Fixtures.WalletOperation).Respond(200, Fixtures.WalletOperation);
            var result = await Monaryo.SpendCurrencyAsync("gems", 50, "sword");
            Assert.AreEqual(300, result.Balance);
            Assert.AreEqual(-50, result.Transaction.Amount);
            Assert.AreEqual(WalletTransactionReasons.Spend, result.Transaction.Reason);
            Assert.IsNull(result.Transaction.Store);
            await Monaryo.SpendCurrencyAsync("gems", 50);
            Assert.AreEqual("POST", _transport.Requests[0].Method);
            Assert.AreEqual(Path + "/spend", _transport.Requests[0].Url);
            Assert.AreEqual("{\"currency\":\"gems\",\"amount\":50,\"reference\":\"sword\"}", _transport.Requests[0].Body);
            Assert.AreEqual("{\"currency\":\"gems\",\"amount\":50}", _transport.Requests[1].Body);
            Assert.IsTrue(Guid.TryParse(Keys()[0], out _));
            Assert.AreNotEqual(Keys()[0], Keys()[1]);
        }

        [Test]
        public async Task RetriesServerAndNetworkErrorsWithSameKey()
        {
            await Configure();
            _transport.Respond(503, "").Fail(new MonaryoException(MonaryoErrorCode.NetworkError, "zaman aşımı")).Respond(200, Fixtures.WalletOperation);
            await Monaryo.SpendCurrencyAsync("gems", 50);
            Assert.AreEqual(3, Keys().Count);
            Assert.AreEqual(1, Keys().Distinct().Count());
        }

        [Test]
        public async Task AmbiguousFailureExposesKeyForRetry()
        {
            await Configure();
            for (var attempt = 0; attempt < 3; attempt++) _transport.Fail(new InvalidOperationException("bağlantı yok"));
            var error = Assert.ThrowsAsync<MonaryoException>(() => Monaryo.SpendCurrencyAsync("gems", 50));
            Assert.AreEqual(MonaryoErrorCode.NetworkError, error.Code);
            Assert.AreEqual(3, _transport.Requests.Count);
            Assert.AreEqual(Keys()[0], error.IdempotencyKey);
            _transport.Respond(200, "{}");
            var malformed = Assert.ThrowsAsync<MonaryoException>(() => Monaryo.SpendCurrencyAsync("gems", 50, idempotencyKey: error.IdempotencyKey));
            Assert.AreEqual(MonaryoErrorCode.UnexpectedResponse, malformed.Code);
            Assert.AreEqual(error.IdempotencyKey, malformed.IdempotencyKey);
            Assert.AreEqual(1, Keys().Distinct().Count());
        }

        [TestCase(409, MonaryoErrorCode.InsufficientBalance)]
        [TestCase(403, MonaryoErrorCode.ClientSpendDisabled)]
        [TestCase(404, MonaryoErrorCode.CurrencyNotFound)]
        [TestCase(409, MonaryoErrorCode.IdempotencyKeyReused)]
        public async Task ServerRejectionsAreNotRetried(int status, string code)
        {
            await Configure();
            _transport.Respond(status, "{\"status\":" + status + ",\"code\":\"" + code + "\",\"trace_id\":\"t1\"}");
            var error = Assert.ThrowsAsync<MonaryoException>(() => Monaryo.SpendCurrencyAsync("gems", 50, idempotencyKey: "order-1"));
            Assert.AreEqual(code, error.Code);
            Assert.AreEqual(status, error.Status);
            Assert.AreEqual("order-1", error.IdempotencyKey);
            Assert.AreEqual(1, _transport.Requests.Count);
        }

        [Test]
        public async Task InvalidInputIsRejectedWithoutRequest()
        {
            await Configure();
            foreach (var amount in new[] { 0L, -1L, 1000000001L })
            {
                var error = Assert.ThrowsAsync<MonaryoException>(() => Monaryo.SpendCurrencyAsync("gems", amount));
                Assert.AreEqual(MonaryoErrorCode.ValidationFailed, error.Code);
                CollectionAssert.AreEqual(new[] { "amount" }, error.Fields.Keys);
            }
            foreach (var key in new[] { "", " a", "ş", "a\nb", "a\n", new string('x', 201) })
            {
                var error = Assert.ThrowsAsync<MonaryoException>(() => Monaryo.SpendCurrencyAsync("gems", 1, idempotencyKey: key));
                CollectionAssert.AreEqual(new[] { "Idempotency-Key" }, error.Fields.Keys);
            }
            var page = Assert.ThrowsAsync<MonaryoException>(() => Monaryo.GetWalletTransactionsAsync(limit: 201));
            CollectionAssert.AreEqual(new[] { "limit" }, page.Fields.Keys);
            Assert.IsEmpty(_transport.Requests);
        }

        [Test]
        public async Task PagesHistoryAndKeepsUnknownReason()
        {
            await Configure();
            _transport
                .Respond(200, "{\"transactions\":[{\"id\":\"t2\",\"currency\":\"gems\",\"amount\":100,\"reason\":\"season_bonus\",\"balanceAfter\":400," +
                              "\"store\":\"apple\",\"storeTransactionId\":\"2000\",\"createdAt\":\"2026-12-12T09:31:00Z\"}],\"nextCursor\":\"17\"}")
                .Respond(200, "{\"transactions\":[]}");
            var first = await Monaryo.GetWalletTransactionsAsync("gems", 1);
            Assert.AreEqual("season_bonus", first.Transactions.Single().Reason);
            Assert.AreEqual(Store.Apple, first.Transactions.Single().Store);
            Assert.AreEqual("17", first.NextCursor);
            var second = await Monaryo.GetWalletTransactionsAsync("gems", 1, first.NextCursor);
            Assert.IsEmpty(second.Transactions);
            Assert.IsNull(second.NextCursor);
            Assert.AreEqual(Path + "/transactions?currency=gems&limit=1", _transport.Requests[0].Url);
            Assert.AreEqual(Path + "/transactions?currency=gems&limit=1&cursor=17", _transport.Requests[1].Url);
        }

        [Test]
        public async Task SignedResponsesAreVerifiedAndTamperedOnesRejected()
        {
            await Configure(EntitlementVerificationMode.Enforced);
            var seed = Convert.FromBase64String(SignatureVectors.TestSeed);
            _transport.RespondWith(request => TestSigner.Response(request, 200, Fixtures.Wallet, seed, _now));
            Assert.AreEqual(VerificationResult.Verified, (await Monaryo.GetWalletAsync()).Verification);
            _transport.RespondWith(request => TestSigner.Response(request, 200, Fixtures.WalletOperation, seed, _now));
            Assert.AreEqual(VerificationResult.Verified, (await Monaryo.SpendCurrencyAsync("gems", 50)).Verification);
            _transport.RespondWith(request => TestSigner.Response(request, 200, "{\"transactions\":[]}", seed, _now));
            Assert.AreEqual(VerificationResult.Verified, (await Monaryo.GetWalletTransactionsAsync(limit: 5)).Verification);

            _transport.RespondWith(request =>
            {
                var signed = TestSigner.Response(request, 200, Fixtures.WalletOperation, seed, _now);
                return new HttpResponseData(200, signed.Body.Replace("300", "999"), null, signed.Headers);
            });
            var error = Assert.ThrowsAsync<MonaryoException>(() => Monaryo.SpendCurrencyAsync("gems", 50));
            Assert.AreEqual(MonaryoErrorCode.SignatureVerificationFailed, error.Code);
            Assert.IsNotNull(error.IdempotencyKey);
        }

        [Test]
        public async Task NativeBridgeSendsWalletCalls()
        {
            var channel = new RecordingChannel();
            var platform = new NativeBridgePlatform("ios", channel);
            var spend = platform.SpendCurrencyAsync("gems", 50, null, "order-1");
            Assert.AreEqual("spendCurrency", channel.Calls[0].Method);
            Assert.AreEqual("{\"currency\":\"gems\",\"amount\":50,\"reference\":null,\"idempotencyKey\":\"order-1\"}", channel.Calls[0].ArgsJson);
            platform.HandleResult(channel.Calls[0].RequestId, true, "{\"value\":" + Json.Serialize(Fixtures.WalletOperation) + "}");
            Assert.AreEqual(300, ModelParser.ParseWalletOperation(await spend).Balance);

            var page = platform.GetWalletTransactionsAsync("gems", 10, null);
            Assert.AreEqual("{\"currency\":\"gems\",\"limit\":10,\"cursor\":null}", channel.Calls[1].ArgsJson);
            platform.HandleResult(channel.Calls[1].RequestId, false,
                "{\"code\":\"rate_limited\",\"message\":\"sınır\",\"status\":429}");
            Assert.AreEqual(MonaryoErrorCode.RateLimited, Assert.ThrowsAsync<MonaryoException>(() => page).Code);

            _ = platform.GetWalletAsync();
            Assert.AreEqual("getWallet", channel.Calls[2].Method);
        }

        [Test]
        public async Task PlatformErrorsCarryTheKeySentToTheBridge()
        {
            var platform = new FakePlatform { WalletError = new MonaryoException(MonaryoErrorCode.NetworkError, "ağ") };
            Monaryo.PlatformOverride = _ => platform;
            await Monaryo.Configure(new MonaryoConfiguration("mpk_test"));
            var error = Assert.ThrowsAsync<MonaryoException>(() => Monaryo.SpendCurrencyAsync("gems", 50));
            Assert.Contains("spend:" + error.IdempotencyKey, platform.Calls);
        }
    }
}
