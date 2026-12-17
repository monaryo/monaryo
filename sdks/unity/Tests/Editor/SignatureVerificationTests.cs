using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Numerics;
using System.Security.Cryptography;
using System.Text;
using System.Threading.Tasks;
using NUnit.Framework;

namespace MonaryoSdk.Tests
{
    /// <summary>
    /// contracts/examples/sdk-signature-v1.vectors.json içeriği (Unity paketi monorepo dışında da test edildiği için
    /// dosyadan okunmaz, birebir kopyalanır). Yalnız test anahtarıdır.
    /// </summary>
    public static class SignatureVectors
    {
        public const string KeyId = "65b60673d6ed884b";
        public const string PublicKey = "ebVWLo/mVPlAeLES6KmLp5AfhTrmlb7X4OORC60ElmQ=";
        public const string TestSeed = "AQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyA=";
        public const string Timestamp = "1765531800000";

        private const string SubscriberBody =
            "{\"subscriber\":{\"appUserId\":\"user_42\",\"originalAppUserId\":\"$anon:3f1c\",\"firstSeenAt\":\"2026-12-01T10:00:00Z\",\"requestedAt\":\"2026-12-12T09:30:00Z\",\"managementUrl\":null,\"entitlements\":{},\"subscriptions\":[],\"nonSubscriptions\":[]}}";

        private const string OriginalSignature = "KjQWWTEj+85yE7yrH+4MevFxNjFwLUKtOSkho74Qok23JRR2nPTiX6ux3haT4XRdB10vYNPJy6S8csE2aTUoDQ==";

        public sealed class Case
        {
            public string Name;
            public string Method;
            public string PathAndQuery;
            public string Nonce;
            public int Status;
            public string Body;
            public string BodySha256;
            public string Message;
            public string Signature;
            public bool Valid;

            public override string ToString() => Name;
        }

        public static readonly Case[] Cases =
        {
            new Case
            {
                Name = "subscriber_get", Method = "GET", PathAndQuery = "/sdk/v1/subscribers/%24anon%3A3f1c?x=1",
                Nonce = "bW9uYXJ5by1ub25jZS0wMDAx", Status = 200, Body = SubscriberBody,
                BodySha256 = "35fc58b96702181e73013f61d026e29d08765c11bc2e030e65d6513c47cb0305",
                Message = "monaryo-sdk-signature-v1\n65b60673d6ed884b\nbW9uYXJ5by1ub25jZS0wMDAx\nGET /sdk/v1/subscribers/%24anon%3A3f1c?x=1\n200\n1765531800000\n35fc58b96702181e73013f61d026e29d08765c11bc2e030e65d6513c47cb0305",
                Signature = OriginalSignature, Valid = true,
            },
            new Case
            {
                Name = "empty_body_no_nonce", Method = "POST", PathAndQuery = "/sdk/v1/events", Nonce = "", Status = 204, Body = "",
                BodySha256 = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
                Message = "monaryo-sdk-signature-v1\n65b60673d6ed884b\n\nPOST /sdk/v1/events\n204\n1765531800000\ne3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
                Signature = "8YeofbN/T3IsnVVqzcGOaYHFSTjcZ4sz5kYfoLoNBwNGf8von/Vem7dsa9DB9bY1N+UlIiFG0pQjvmWqdN3+BA==", Valid = true,
            },
            new Case
            {
                Name = "error_response", Method = "GET", PathAndQuery = "/sdk/v1/offers?appUserId=user_42", Nonce = "AAECAwQFBgcICQoLDA0ODw==",
                Status = 400, Body = "{\"status\":400,\"code\":\"invalid_nonce\",\"title\":\"Bad Request\",\"detail\":\"\",\"trace_id\":\"t\"}",
                BodySha256 = "264c09399ec7f0d80a86e8cbc1f59dbb2ee80192185cc64bf0a1b416b0595e4d",
                Message = "monaryo-sdk-signature-v1\n65b60673d6ed884b\nAAECAwQFBgcICQoLDA0ODw==\nGET /sdk/v1/offers?appUserId=user_42\n400\n1765531800000\n264c09399ec7f0d80a86e8cbc1f59dbb2ee80192185cc64bf0a1b416b0595e4d",
                Signature = "KwYuqiz+Hx/JGVQS3Gy1k3WW3EZyKqMSTpTxbYHwGgzCnXVOU1nC4rCu/32/xRsdEk5bYFBlcaYmq+yiybJaAA==", Valid = true,
            },
            new Case
            {
                Name = "tampered_body", Method = "GET", PathAndQuery = "/sdk/v1/subscribers/%24anon%3A3f1c?x=1",
                Nonce = "bW9uYXJ5by1ub25jZS0wMDAx", Status = 200,
                Body = "{\"subscriber\":{\"appUserId\":\"user_42\",\"originalAppUserId\":\"$anon:3f1c\",\"firstSeenAt\":\"2026-12-01T10:00:00Z\",\"requestedAt\":\"2026-12-12T09:30:00Z\",\"managementUrl\":null,\"entitlements\":{\"premium\":{}},\"subscriptions\":[],\"nonSubscriptions\":[]}}",
                BodySha256 = "cfa2d8b73dd9ae938ebfd97c6c6f63f6121eb5b6f4d73da4ab378bcff3863565",
                Message = "monaryo-sdk-signature-v1\n65b60673d6ed884b\nbW9uYXJ5by1ub25jZS0wMDAx\nGET /sdk/v1/subscribers/%24anon%3A3f1c?x=1\n200\n1765531800000\ncfa2d8b73dd9ae938ebfd97c6c6f63f6121eb5b6f4d73da4ab378bcff3863565",
                Signature = OriginalSignature, Valid = false,
            },
            new Case
            {
                Name = "wrong_nonce", Method = "GET", PathAndQuery = "/sdk/v1/subscribers/%24anon%3A3f1c?x=1",
                Nonce = "YmFza2EtYmlyLW5vbmNlLTAwMDI=", Status = 200, Body = SubscriberBody,
                BodySha256 = "35fc58b96702181e73013f61d026e29d08765c11bc2e030e65d6513c47cb0305",
                Message = "monaryo-sdk-signature-v1\n65b60673d6ed884b\nYmFza2EtYmlyLW5vbmNlLTAwMDI=\nGET /sdk/v1/subscribers/%24anon%3A3f1c?x=1\n200\n1765531800000\n35fc58b96702181e73013f61d026e29d08765c11bc2e030e65d6513c47cb0305",
                Signature = OriginalSignature, Valid = false,
            },
        };

        /// <summary>Vektör zaman damgasına karşılık gelen UTC saat.</summary>
        public static DateTime Clock => new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc).AddMilliseconds(long.Parse(Timestamp, CultureInfo.InvariantCulture));
    }

    /// <summary>Testlerde imzalı sunucu yanıtı üretmek için RFC 8032 imzalama (yalnız test kodunda; SDK imza atmaz).</summary>
    internal static class TestSigner
    {
        public static byte[] PublicKey(byte[] seed)
        {
            return Ed25519.Encode(Ed25519.Multiply(Ed25519.Base, SecretScalar(seed)));
        }

        public static byte[] Sign(byte[] seed, byte[] message)
        {
            byte[] expanded;
            using (var sha = SHA512.Create()) expanded = sha.ComputeHash(seed);
            var scalar = SecretScalar(seed);
            var publicKey = PublicKey(seed);
            var r = Hash(expanded.Skip(32).Take(32).Concat(message).ToArray()) % Ed25519.GroupOrder;
            var encodedR = Ed25519.Encode(Ed25519.Multiply(Ed25519.Base, r));
            var k = Hash(encodedR.Concat(publicKey).Concat(message).ToArray()) % Ed25519.GroupOrder;
            var s = (r + k * scalar) % Ed25519.GroupOrder;
            return encodedR.Concat(Ed25519.ToLittleEndian(s, 32)).ToArray();
        }

        /// <summary>İsteğin nonce'u ve yoluyla imzalanmış yanıt üretir.</summary>
        public static HttpResponseData Response(HttpRequestData request, int status, string body, byte[] seed, DateTime signedAt,
            string nonceOverride = null)
        {
            var publicKey = PublicKey(seed);
            var keyId = ResponseSignature.KeyId(publicKey);
            var timestamp = ((long)(signedAt - new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc)).TotalMilliseconds).ToString(CultureInfo.InvariantCulture);
            request.Headers.TryGetValue(ResponseSignature.HeaderNonce, out var nonce);
            var bytes = Encoding.UTF8.GetBytes(body);
            var message = ResponseSignature.Message(keyId, nonceOverride ?? nonce, request.Method, ResponseSignature.PathAndQuery(request.Url),
                status, timestamp, bytes);
            var headers = new Dictionary<string, string>
            {
                { "x-monaryo-signature", Convert.ToBase64String(Sign(seed, message)) },
                { "X-Monaryo-Signature-Key-Id", keyId },
                { "X-Monaryo-Signature-Timestamp", timestamp },
            };
            return new HttpResponseData(status, body, null, headers, bytes);
        }

        public static string KeysBody(params byte[][] seeds)
        {
            var keys = seeds.Select(seed =>
            {
                var publicKey = PublicKey(seed);
                return "{\"keyId\":\"" + ResponseSignature.KeyId(publicKey) + "\",\"algorithm\":\"Ed25519\",\"publicKey\":\"" +
                       Convert.ToBase64String(publicKey) + "\"}";
            });
            return "{\"signatureVersion\":\"monaryo-sdk-signature-v1\",\"keys\":[" + string.Join(",", keys) + "]}";
        }

        private static BigInteger SecretScalar(byte[] seed)
        {
            byte[] expanded;
            using (var sha = SHA512.Create()) expanded = sha.ComputeHash(seed);
            var scalar = expanded.Take(32).ToArray();
            scalar[0] &= 248;
            scalar[31] &= 127;
            scalar[31] |= 64;
            return Ed25519.FromLittleEndian(scalar, 0, 32);
        }

        private static BigInteger Hash(byte[] input)
        {
            byte[] digest;
            using (var sha = SHA512.Create()) digest = sha.ComputeHash(input);
            return Ed25519.FromLittleEndian(digest, 0, digest.Length);
        }
    }

    public class Ed25519Tests
    {
        private static byte[] Hex(string hex)
        {
            var bytes = new byte[hex.Length / 2];
            for (var index = 0; index < bytes.Length; index++) bytes[index] = Convert.ToByte(hex.Substring(index * 2, 2), 16);
            return bytes;
        }

        // RFC 8032 bölüm 7.1, TEST 1–3.
        [TestCase("d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a", "",
            "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b")]
        [TestCase("3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c", "72",
            "92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00")]
        [TestCase("fc51cd8e6218a1a38da47ed00230f0580816ed13ba3303ac5deb911548908025", "af82",
            "6291d657deec24024827e69c3abe01a30ce548a284743a445e3680d7db5ac3ac18ff9b538d16f290ae67f760984dc6594a7c15e9716ed28dc027beceea1ec40a")]
        public void Rfc8032VectorsVerify(string publicKey, string message, string signature)
        {
            Assert.IsTrue(Ed25519.Verify(Hex(publicKey), Hex(message), Hex(signature)));
            var tampered = Hex(message).Concat(new byte[] { 0x01 }).ToArray();
            Assert.IsFalse(Ed25519.Verify(Hex(publicKey), tampered, Hex(signature)));
        }

        [Test]
        public void Rfc8032SeedDerivesPublicKeyAndSignature()
        {
            var seed = Hex("9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60");
            Assert.AreEqual(Hex("d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a"), TestSigner.PublicKey(seed));
            Assert.AreEqual(
                Hex("e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b"),
                TestSigner.Sign(seed, new byte[0]));
        }

        [Test]
        public void RejectsMalformedInputsWithoutThrowing()
        {
            var publicKey = Hex("d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a");
            var signature = Hex("e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b");
            Assert.IsFalse(Ed25519.Verify(publicKey.Take(31).ToArray(), new byte[0], signature));
            Assert.IsFalse(Ed25519.Verify(publicKey, new byte[0], signature.Take(63).ToArray()));
            Assert.IsFalse(Ed25519.Verify(null, new byte[0], signature));

            // S ≥ L (kanonik olmayan S) reddedilir.
            var nonCanonical = (byte[])signature.Clone();
            var order = Ed25519.ToLittleEndian(Ed25519.GroupOrder, 32);
            Buffer.BlockCopy(order, 0, nonCanonical, 32, 32);
            Assert.IsFalse(Ed25519.Verify(publicKey, new byte[0], nonCanonical));

            // y ≥ p: geçerli bir eğri noktası değil.
            var notAPoint = Enumerable.Repeat((byte)0xFF, 32).ToArray();
            notAPoint[31] = 0x7F;
            Assert.IsFalse(Ed25519.Verify(notAPoint, new byte[0], signature));
        }

        [Test]
        public void ContractTestSeedMatchesPublishedKey()
        {
            var seed = Convert.FromBase64String(SignatureVectors.TestSeed);
            Assert.AreEqual(SignatureVectors.PublicKey, Convert.ToBase64String(TestSigner.PublicKey(seed)));
            Assert.AreEqual(SignatureVectors.KeyId, ResponseSignature.KeyId(Convert.FromBase64String(SignatureVectors.PublicKey)));
        }
    }

    public class ResponseSignatureTests : ContextFreeFixture
    {
        private static HttpResponseData VectorResponse(SignatureVectors.Case vector, string signature = null)
        {
            return new HttpResponseData(vector.Status, vector.Body, null, new Dictionary<string, string>
            {
                { ResponseSignature.HeaderSignature, signature ?? vector.Signature },
                { ResponseSignature.HeaderKeyId, SignatureVectors.KeyId },
                { ResponseSignature.HeaderTimestamp, SignatureVectors.Timestamp },
            });
        }

        private static ResponseVerifier EmbeddedVerifier(DateTime now, EntitlementVerificationMode mode = EntitlementVerificationMode.Informational)
        {
            return new ResponseVerifier(mode, new[] { SignatureVectors.PublicKey }, new MemoryKeyValueStore(),
                () => throw new AssertionException("Gömülü anahtar varken /sdk/v1/keys okunmamalı."), () => now);
        }

        [TestCaseSource(typeof(SignatureVectors), nameof(SignatureVectors.Cases))]
        public async Task ContractVectorsBuildSameMessageAndVerify(SignatureVectors.Case vector)
        {
            var body = Encoding.UTF8.GetBytes(vector.Body);
            Assert.AreEqual(vector.BodySha256, ResponseSignature.Sha256Hex(body));
            var nonce = vector.Nonce.Length == 0 ? null : vector.Nonce;
            var message = ResponseSignature.Message(SignatureVectors.KeyId, nonce, vector.Method, vector.PathAndQuery, vector.Status,
                SignatureVectors.Timestamp, body);
            Assert.AreEqual(vector.Message, Encoding.UTF8.GetString(message));
            Assert.AreEqual(vector.Valid,
                Ed25519.Verify(Convert.FromBase64String(SignatureVectors.PublicKey), message, Convert.FromBase64String(vector.Signature)));

            var result = await EmbeddedVerifier(SignatureVectors.Clock).VerifyAsync(vector.Method, vector.PathAndQuery, nonce, VectorResponse(vector));
            Assert.AreEqual(vector.Valid ? VerificationResult.Verified : VerificationResult.Failed, result);
        }

        [Test]
        public async Task ClockSkewBeyondFiveMinutesFails()
        {
            var vector = SignatureVectors.Cases[0];
            var withinTolerance = await EmbeddedVerifier(SignatureVectors.Clock.AddMinutes(5))
                .VerifyAsync(vector.Method, vector.PathAndQuery, vector.Nonce, VectorResponse(vector));
            Assert.AreEqual(VerificationResult.Verified, withinTolerance);
            var late = await EmbeddedVerifier(SignatureVectors.Clock.AddMinutes(5).AddMilliseconds(1))
                .VerifyAsync(vector.Method, vector.PathAndQuery, vector.Nonce, VectorResponse(vector));
            Assert.AreEqual(VerificationResult.Failed, late);
            var early = await EmbeddedVerifier(SignatureVectors.Clock.AddMinutes(-6))
                .VerifyAsync(vector.Method, vector.PathAndQuery, vector.Nonce, VectorResponse(vector));
            Assert.AreEqual(VerificationResult.Failed, early);
        }

        [Test]
        public async Task MissingOrMalformedHeadersFail()
        {
            var vector = SignatureVectors.Cases[0];
            var verifier = EmbeddedVerifier(SignatureVectors.Clock);
            Assert.AreEqual(VerificationResult.Failed,
                await verifier.VerifyAsync(vector.Method, vector.PathAndQuery, vector.Nonce, new HttpResponseData(200, vector.Body)));
            Assert.AreEqual(VerificationResult.Failed,
                await verifier.VerifyAsync(vector.Method, vector.PathAndQuery, vector.Nonce, VectorResponse(vector, "base64 değil!")));
            var badTimestamp = new HttpResponseData(200, vector.Body, null, new Dictionary<string, string>
            {
                { ResponseSignature.HeaderSignature, vector.Signature },
                { ResponseSignature.HeaderKeyId, SignatureVectors.KeyId },
                { ResponseSignature.HeaderTimestamp, "yarın" },
            });
            Assert.AreEqual(VerificationResult.Failed, await verifier.VerifyAsync(vector.Method, vector.PathAndQuery, vector.Nonce, badTimestamp));
        }

        [Test]
        public async Task DisabledModeIsNotRequested()
        {
            var vector = SignatureVectors.Cases[0];
            var result = await EmbeddedVerifier(SignatureVectors.Clock, EntitlementVerificationMode.Disabled)
                .VerifyAsync(vector.Method, vector.PathAndQuery, vector.Nonce, VectorResponse(vector));
            Assert.AreEqual(VerificationResult.NotRequested, result);
        }

        [Test]
        public void PathAndQueryKeepsEncodingAndBasePathAndDropsFragment()
        {
            Assert.AreEqual("/sdk/v1/subscribers/%24anon%3A3f1c?x=1",
                ResponseSignature.PathAndQuery("https://api.monaryo.com/sdk/v1/subscribers/%24anon%3A3f1c?x=1#parca"));
            Assert.AreEqual("/proxy/sdk/v1/offers?appUserId=a", ResponseSignature.PathAndQuery("http://localhost:8080/proxy/sdk/v1/offers?appUserId=a"));
            Assert.AreEqual("/", ResponseSignature.PathAndQuery("https://api.monaryo.com"));
        }

        [Test]
        public void SigningKeysAreFilteredByAlgorithmLengthAndKeyId()
        {
            var good = Convert.FromBase64String(SignatureVectors.PublicKey);
            var body = "{\"keys\":[" +
                       "{\"keyId\":\"" + SignatureVectors.KeyId + "\",\"algorithm\":\"Ed25519\",\"publicKey\":\"" + SignatureVectors.PublicKey + "\"}," +
                       "{\"keyId\":\"0000000000000000\",\"algorithm\":\"Ed25519\",\"publicKey\":\"" + SignatureVectors.PublicKey + "\"}," +
                       "{\"keyId\":\"" + SignatureVectors.KeyId + "\",\"algorithm\":\"RSA\",\"publicKey\":\"" + SignatureVectors.PublicKey + "\"}," +
                       "{\"keyId\":\"x\",\"algorithm\":\"Ed25519\",\"publicKey\":\"AAEC\"}]}";
            var keys = ResponseSignature.ParseKeys(body);
            Assert.AreEqual(1, keys.Count);
            Assert.AreEqual(SignatureVectors.KeyId, keys[0].KeyId);
            CollectionAssert.AreEqual(good, keys[0].PublicKey);
            Assert.AreEqual(0, ResponseSignature.ParseKeys("bozuk").Count);
        }

        [Test]
        public void EmbeddedKeysAreValidatedAtConfigure()
        {
            CollectionAssert.AreEqual(new[] { SignatureVectors.PublicKey },
                Validation.SigningPublicKeys(new[] { " " + SignatureVectors.PublicKey + " ", SignatureVectors.PublicKey }));
            var error = Assert.Throws<MonaryoException>(() => Validation.SigningPublicKeys(new[] { "AAEC" }));
            Assert.AreEqual(MonaryoErrorCode.ConfigurationError, error.Code);
            Assert.Throws<MonaryoException>(() => Validation.SigningPublicKeys(new[] { "base64 değil" }));
        }

        [Test]
        public void NoncesAreRandomBase64OfSixteenBytes()
        {
            var first = ResponseSignature.NewNonce();
            Assert.AreEqual(16, Convert.FromBase64String(first).Length);
            Assert.AreNotEqual(first, ResponseSignature.NewNonce());
        }
    }

    /// <summary>Yönetilen istemcide (Editor/masaüstü/WebGL) uçtan uca imza doğrulaması.</summary>
    public class ManagedSignatureTests : ContextFreeFixture
    {
        private const string Subscriber = "{\"subscriber\":" + Fixtures.CustomerInfo + "}";
        private static readonly byte[] Seed1 = Convert.FromBase64String(SignatureVectors.TestSeed);
        private static readonly byte[] Seed2 = Enumerable.Range(100, 32).Select(value => (byte)value).ToArray();

        private RecordingTransport _transport;
        private MemoryKeyValueStore _store;
        private DateTime _now;
        private int _nonceCounter;

        [SetUp]
        public void SetUp()
        {
            _transport = new RecordingTransport();
            _store = new MemoryKeyValueStore();
            _now = new DateTime(2026, 12, 12, 9, 30, 0, DateTimeKind.Utc);
            _nonceCounter = 0;
        }

        private async Task<ManagedPlatform> Configured(EntitlementVerificationMode mode, IList<string> embeddedKeys = null, bool useTestStore = true)
        {
            var managed = new ManagedPlatform(_transport, _store, "ios", useTestStore, () => _now, _ => Task.CompletedTask,
                () => "bm9uY2UtbnVtYXJhc2ktMDAw" + (++_nonceCounter).ToString(CultureInfo.InvariantCulture));
            await managed.ConfigureAsync(new PlatformConfiguration("mpk_test", "user_42", null, new List<string>(), mode, embeddedKeys));
            return managed;
        }

        private RecordingTransport Signed(int status, string body, byte[] seed, string nonceOverride = null)
        {
            return _transport.RespondWith(request => TestSigner.Response(request, status, body, seed, _now, nonceOverride));
        }

        [Test]
        public async Task InformationalFirstUseFetchesKeysAndMarksVerified()
        {
            var managed = await Configured(EntitlementVerificationMode.Informational);
            Signed(200, Subscriber, Seed1);
            _transport.Respond(200, TestSigner.KeysBody(Seed1));
            var info = ModelParser.ParseCustomerInfo(await managed.GetCustomerInfoAsync(true));
            Assert.AreEqual(VerificationResult.Verified, info.Verification);

            var request = _transport.Requests[0];
            Assert.AreEqual("bm9uY2UtbnVtYXJhc2ktMDAw1", request.Headers[ResponseSignature.HeaderNonce]);
            var keysRequest = _transport.Requests[1];
            Assert.AreEqual("https://api.monaryo.com/sdk/v1/keys", keysRequest.Url);
            Assert.IsFalse(keysRequest.Headers.ContainsKey(ResponseSignature.HeaderNonce));
            Assert.IsNotNull(_store.Get(SigningKeyStore.StorageKey));

            // Önbellekten dönen değer kaydedildiği andaki sonucu taşır.
            Assert.AreEqual(VerificationResult.Verified, ModelParser.ParseCustomerInfo(await managed.GetCustomerInfoAsync(false)).Verification);

            // İkinci istekte anahtar önbellektedir; /keys yeniden okunmaz.
            Signed(200, Subscriber, Seed1);
            Assert.AreEqual(VerificationResult.Verified, ModelParser.ParseCustomerInfo(await managed.GetCustomerInfoAsync(true)).Verification);
            Assert.AreEqual(3, _transport.Requests.Count);
        }

        [Test]
        public async Task InformationalUnsignedResponseStillReturnsEntitlementsAsFailed()
        {
            var managed = await Configured(EntitlementVerificationMode.Informational);
            _transport.Respond(200, Subscriber);
            var info = ModelParser.ParseCustomerInfo(await managed.GetCustomerInfoAsync(true));
            Assert.AreEqual(VerificationResult.Failed, info.Verification);
            Assert.IsTrue(info.IsEntitlementActive("premium"));
        }

        [Test]
        public async Task EnforcedRejectsUntrustedResponsesAndKeepsCache()
        {
            var managed = await Configured(EntitlementVerificationMode.Enforced, new[] { SignatureVectors.PublicKey });
            _transport.Respond(200, Subscriber);
            var error = Assert.ThrowsAsync<MonaryoException>(() => managed.GetCustomerInfoAsync(true));
            Assert.AreEqual(MonaryoErrorCode.SignatureVerificationFailed, error.Code);
            Assert.AreEqual(200, error.Status);
            Assert.IsNull(_store.Get(ManagedPlatform.CustomerInfoKey));

            // Başka bir nonce ile atılmış (yeniden oynatılan) yanıt da güvenilmezdir.
            Signed(200, Subscriber, Seed1, "YmFza2EtYmlyLW5vbmNlLTAwMDI=");
            Assert.AreEqual(MonaryoErrorCode.SignatureVerificationFailed,
                Assert.ThrowsAsync<MonaryoException>(() => managed.GetCustomerInfoAsync(true)).Code);

            // Teklifler ve hata yanıtları da kapsamdadır.
            _transport.Respond(200, Fixtures.ServerOfferings);
            Assert.AreEqual(MonaryoErrorCode.SignatureVerificationFailed,
                Assert.ThrowsAsync<MonaryoException>(() => managed.GetOfferingsAsync()).Code);
            Assert.IsNull(_store.Get(ManagedPlatform.OfferingsKey));
            _transport.Respond(422, "{\"status\":422,\"code\":\"validation_failed\"}");
            Assert.AreEqual(MonaryoErrorCode.SignatureVerificationFailed,
                Assert.ThrowsAsync<MonaryoException>(() => managed.GetOffersAsync(null)).Code);

            Signed(200, Subscriber, Seed1);
            Assert.AreEqual(VerificationResult.Verified, ModelParser.ParseCustomerInfo(await managed.GetCustomerInfoAsync(true)).Verification);
            Assert.IsNotNull(_store.Get(ManagedPlatform.CustomerInfoKey));
        }

        [Test]
        public async Task EnforcedUnsignedTransientResponseIsServerErrorWithoutReadingBody()
        {
            var managed = await Configured(EntitlementVerificationMode.Enforced, new[] { SignatureVectors.PublicKey });
            foreach (var status in new[] { 429, 500, 502, 503 })
            {
                // Gövde başka bir hata gibi davranmaya çalışır; güvenilmediği için kodu dikkate alınmaz.
                for (var attempt = 0; attempt < (status == 500 ? 1 : 3); attempt++)
                    _transport.Respond(status, "{\"status\":404,\"code\":\"offer_not_found\",\"trace_id\":\"sahte\"}");
                var error = Assert.ThrowsAsync<MonaryoException>(() => managed.GetOffersAsync(null));
                Assert.AreEqual(status, error.Status);
                Assert.AreNotEqual(MonaryoErrorCode.SignatureVerificationFailed, error.Code);
                Assert.AreNotEqual(MonaryoErrorCode.OfferNotFound, error.Code);
                Assert.IsNull(error.TraceId);
            }

            // Güvenilir önbelleğe dönülür.
            Signed(200, Subscriber, Seed1);
            await managed.GetCustomerInfoAsync(true);
            _transport.Respond(500, "<html>Bad Gateway</html>");
            Assert.AreEqual(VerificationResult.Verified, ModelParser.ParseCustomerInfo(await managed.GetCustomerInfoAsync(true)).Verification);
        }

        [Test]
        public async Task EnforcedStillRejectsUnsignedSuccessAndClientErrors()
        {
            var managed = await Configured(EntitlementVerificationMode.Enforced, new[] { SignatureVectors.PublicKey });
            foreach (var status in new[] { 200, 400, 401, 404, 409, 422 })
            {
                _transport.Respond(status, "{\"status\":" + status + ",\"code\":\"x\",\"offers\":[]}");
                Assert.AreEqual(MonaryoErrorCode.SignatureVerificationFailed,
                    Assert.ThrowsAsync<MonaryoException>(() => managed.GetOffersAsync(null)).Code);
            }
        }

        [Test]
        public async Task EnforcedSignedErrorResponseKeepsServerError()
        {
            var managed = await Configured(EntitlementVerificationMode.Enforced, new[] { SignatureVectors.PublicKey });
            Signed(409, "{\"status\":409,\"code\":\"test_store_disabled\",\"title\":\"Conflict\"}", Seed1);
            var error = Assert.ThrowsAsync<MonaryoException>(() => managed.GetOffersAsync(null));
            Assert.AreEqual(MonaryoErrorCode.TestStoreDisabled, error.Code);
        }

        [Test]
        public async Task DisabledSendsNoNonceAndReportsNotRequested()
        {
            var managed = await Configured(EntitlementVerificationMode.Disabled);
            _transport.Respond(200, Subscriber);
            var info = ModelParser.ParseCustomerInfo(await managed.GetCustomerInfoAsync(true));
            Assert.AreEqual(VerificationResult.NotRequested, info.Verification);
            Assert.IsFalse(_transport.Requests.Single().Headers.ContainsKey(ResponseSignature.HeaderNonce));
        }

        [Test]
        public async Task KeyRotationRefetchesKeysForUnknownKeyIdOncePerMinute()
        {
            new SigningKeyStore(_store).Save(new[] { new SigningKey(ResponseSignature.KeyId(TestSigner.PublicKey(Seed1)), TestSigner.PublicKey(Seed1)) });
            var managed = await Configured(EntitlementVerificationMode.Informational);

            // Yeni anahtar (Seed2) listeye eklenmiş ve imzada kullanılmaya başlanmış.
            Signed(200, Subscriber, Seed2);
            _transport.Respond(200, TestSigner.KeysBody(Seed1, Seed2));
            Assert.AreEqual(VerificationResult.Verified, ModelParser.ParseCustomerInfo(await managed.GetCustomerInfoAsync(true)).Verification);
            Assert.AreEqual(2, _transport.Requests.Count);

            // /keys bilinmeyen anahtarı içermiyorsa doğrulama başarısızdır ve aynı keyId için bir dakika yeniden okunmaz.
            var unknownSeed = Enumerable.Repeat((byte)7, 32).ToArray();
            Signed(200, Subscriber, unknownSeed);
            _transport.Respond(200, TestSigner.KeysBody(Seed1, Seed2));
            Assert.AreEqual(VerificationResult.Failed, ModelParser.ParseCustomerInfo(await managed.GetCustomerInfoAsync(true)).Verification);
            Assert.AreEqual(4, _transport.Requests.Count);
            Signed(200, Subscriber, unknownSeed);
            Assert.AreEqual(VerificationResult.Failed, ModelParser.ParseCustomerInfo(await managed.GetCustomerInfoAsync(true)).Verification);
            Assert.AreEqual(5, _transport.Requests.Count);

            _now = _now.AddMinutes(2);
            Signed(200, Subscriber, unknownSeed);
            _transport.Respond(200, TestSigner.KeysBody(Seed1, Seed2, unknownSeed));
            Assert.AreEqual(VerificationResult.Verified, ModelParser.ParseCustomerInfo(await managed.GetCustomerInfoAsync(true)).Verification);
        }

        [Test]
        public async Task KeysEndpointFailureMeansFailed()
        {
            var managed = await Configured(EntitlementVerificationMode.Informational);
            Signed(200, Subscriber, Seed1);
            _transport.Respond(503, "");
            Assert.AreEqual(VerificationResult.Failed, ModelParser.ParseCustomerInfo(await managed.GetCustomerInfoAsync(true)).Verification);
        }

        [Test]
        public async Task EmbeddedKeysAreTheOnlyTrustedKeys()
        {
            var managed = await Configured(EntitlementVerificationMode.Informational, new[] { Convert.ToBase64String(TestSigner.PublicKey(Seed2)) });
            Signed(200, Subscriber, Seed2);
            Assert.AreEqual(VerificationResult.Verified, ModelParser.ParseCustomerInfo(await managed.GetCustomerInfoAsync(true)).Verification);
            // Gömülü anahtar dışındaki (sunucunun yayımladığı olsa bile) anahtar kabul edilmez; /keys okunmaz.
            Signed(200, Subscriber, Seed1);
            Assert.AreEqual(VerificationResult.Failed, ModelParser.ParseCustomerInfo(await managed.GetCustomerInfoAsync(true)).Verification);
            Assert.AreEqual(2, _transport.Requests.Count);
            Assert.IsNull(_store.Get(SigningKeyStore.StorageKey));
        }

        [Test]
        public async Task RetriesUseFreshNonceAndVerifyLastResponse()
        {
            var managed = await Configured(EntitlementVerificationMode.Enforced, new[] { SignatureVectors.PublicKey });
            _transport.Respond(503, "");
            Signed(200, Subscriber, Seed1);
            var info = ModelParser.ParseCustomerInfo(await managed.GetCustomerInfoAsync(true));
            Assert.AreEqual(VerificationResult.Verified, info.Verification);
            Assert.AreNotEqual(_transport.Requests[0].Headers[ResponseSignature.HeaderNonce], _transport.Requests[1].Headers[ResponseSignature.HeaderNonce]);
        }

        [Test]
        public async Task TestStorePurchaseAndLogInCarryVerification()
        {
            var managed = await Configured(EntitlementVerificationMode.Informational, new[] { SignatureVectors.PublicKey });
            Signed(200, Fixtures.ServerOfferings, Seed1);
            await managed.GetOfferingsAsync();
            Signed(200, "{\"subscriber\":" + Fixtures.CustomerInfo + ",\"transaction\":{\"transactionId\":\"test_1\"}}", Seed1);
            var purchase = ModelParser.ParsePurchaseResult(await managed.PurchasePackageAsync("default", "$annual"));
            Assert.AreEqual(VerificationResult.Verified, purchase.CustomerInfo.Verification);

            _transport.Respond(200, "{\"subscriber\":" + Fixtures.CustomerInfo + ",\"created\":false}");
            var logIn = ModelParser.ParseLogInResult(await managed.LogInAsync("user_99"));
            Assert.AreEqual(VerificationResult.Failed, logIn.CustomerInfo.Verification);
        }

        [Test]
        public void LegacyCacheEntriesWithoutVerificationAreNotRequested()
        {
            Assert.AreEqual(VerificationResult.NotRequested, ModelParser.ParseCustomerInfo(Fixtures.CustomerInfo).Verification);
            var marked = Fixtures.CustomerInfo.Replace("\"appUserId\": \"user_42\"", "\"appUserId\": \"user_42\", \"verification\": \"verified\"");
            Assert.AreEqual(VerificationResult.Verified, ModelParser.ParseCustomerInfo(marked).Verification);
        }
    }
}
