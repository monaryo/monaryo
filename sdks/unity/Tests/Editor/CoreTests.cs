using System;
using System.Collections.Generic;
using NUnit.Framework;

namespace MonaryoSdk.Tests
{
    public class JsonTests
    {
        [Test]
        public void ParsesNestedValuesAndTypes()
        {
            var value = (IDictionary<string, object>)Json.Parse("{\"a\":[1,2.5,-3e2,true,false,null],\"b\":{\"c\":\"\\u00e7\\n\\\"\"}}");
            var list = (IList<object>)value["a"];
            Assert.AreEqual(1L, list[0]);
            Assert.AreEqual(2.5, list[1]);
            Assert.AreEqual(-300.0, list[2]);
            Assert.AreEqual(true, list[3]);
            Assert.AreEqual(false, list[4]);
            Assert.IsNull(list[5]);
            Assert.AreEqual("ç\n\"", ((IDictionary<string, object>)value["b"])["c"]);
        }

        [Test]
        public void SerializesRoundTripWithEscapes()
        {
            var source = new Dictionary<string, object>
            {
                { "text", "Ayşe \"Ğ\" \\ \t" },
                { "number", 59990000L },
                { "price", 599.99 },
                { "none", null },
                { "list", new List<object> { "x", true } },
            };
            var parsed = (IDictionary<string, object>)Json.Parse(Json.Serialize(source));
            Assert.AreEqual("Ayşe \"Ğ\" \\ \t", parsed["text"]);
            Assert.AreEqual(59990000L, parsed["number"]);
            Assert.AreEqual(599.99, parsed["price"]);
            Assert.IsNull(parsed["none"]);
            Assert.AreEqual(2, ((IList<object>)parsed["list"]).Count);
        }

        [TestCase("")]
        [TestCase("{")]
        [TestCase("{\"a\":}")]
        [TestCase("[1,]")]
        [TestCase("\"kapanmayan")]
        [TestCase("{} fazla")]
        [TestCase("tru")]
        public void RejectsMalformedJson(string text)
        {
            Assert.Throws<FormatException>(() => Json.Parse(text));
        }

        [Test]
        public void RejectsExcessiveNesting()
        {
            Assert.Throws<FormatException>(() => Json.Parse(new string('[', 100) + new string(']', 100)));
        }
    }

    public class ModelParserTests
    {
        [Test]
        public void ParsesCustomerInfo()
        {
            var info = ModelParser.ParseCustomerInfo(Fixtures.CustomerInfo);
            Assert.AreEqual("user_42", info.AppUserId);
            Assert.AreEqual(2, info.Entitlements.Count);
            Assert.AreEqual(1, info.ActiveEntitlements.Count);
            Assert.IsTrue(info.IsEntitlementActive("premium"));
            Assert.IsFalse(info.IsEntitlementActive("pro_tools"));
            var premium = info.Entitlements["premium"];
            Assert.AreEqual(Store.Apple, premium.Store);
            Assert.AreEqual(PeriodType.Normal, premium.PeriodType);
            Assert.AreEqual(new DateTime(2027, 12, 1, 10, 5, 0, DateTimeKind.Utc), premium.ExpiresAt);
            Assert.AreEqual(DateTimeKind.Utc, premium.ExpiresAt.Value.Kind);
            Assert.AreEqual(PeriodType.Trial, info.Entitlements["pro_tools"].PeriodType);
            Assert.AreEqual(SubscriptionStatus.Active, info.Subscriptions[0].Status);
            Assert.AreEqual(59990000L, info.Subscriptions[0].PriceMicros);
            Assert.AreEqual(Store.Google, info.NonSubscriptions[0].Store);
        }

        [Test]
        public void AcceptsServerSubscriberWrapperAndUnknownEnums()
        {
            var json = "{\"subscriber\":{\"appUserId\":\"u\",\"entitlements\":{\"e\":{\"identifier\":\"e\",\"isActive\":true,\"productId\":\"p\"," +
                       "\"store\":\"test\",\"periodType\":\"future\"}},\"subscriptions\":[{\"productId\":\"p\",\"store\":\"martian\",\"status\":\"frozen\"}]}}";
            var info = ModelParser.ParseCustomerInfo(json);
            Assert.AreEqual("u", info.OriginalAppUserId);
            Assert.AreEqual(Store.Test, info.Entitlements["e"].Store);
            Assert.AreEqual(PeriodType.Unknown, info.Entitlements["e"].PeriodType);
            Assert.AreEqual(Store.Unknown, info.Subscriptions[0].Store);
            Assert.AreEqual(SubscriptionStatus.Unknown, info.Subscriptions[0].Status);
            Assert.IsEmpty(info.NonSubscriptions);
        }

        [Test]
        public void FingerprintIgnoresRequestedAtAndKeyOrder()
        {
            var a = ModelParser.ParseCustomerInfo("{\"appUserId\":\"u\",\"requestedAt\":\"2026-12-12T09:30:00Z\",\"entitlements\":{}}");
            var b = ModelParser.ParseCustomerInfo("{\"entitlements\":{},\"requestedAt\":\"2026-12-12T10:30:00Z\",\"appUserId\":\"u\"}");
            var c = ModelParser.ParseCustomerInfo("{\"appUserId\":\"v\",\"entitlements\":{}}");
            Assert.AreEqual(a.ContentFingerprint, b.ContentFingerprint);
            Assert.AreNotEqual(a.ContentFingerprint, c.ContentFingerprint);
        }

        [Test]
        public void ParsesOfferingsWithPackageTypes()
        {
            var offerings = ModelParser.ParseOfferings(Fixtures.Offerings);
            Assert.AreEqual("default", offerings.Current.Identifier);
            Assert.AreEqual(2, offerings.All.Count);
            Assert.AreEqual("dark", offerings.Current.Metadata["theme"]);
            var annual = offerings.Current.Annual;
            Assert.AreEqual(PackageType.Annual, annual.PackageType);
            Assert.AreEqual("default", annual.OfferingIdentifier);
            Assert.AreEqual(599990000L, annual.Product.PriceMicros);
            Assert.AreEqual("₺599,99", annual.Product.PriceString);
            Assert.IsFalse(annual.Product.IsTestStoreProduct);
            Assert.AreEqual(PackageType.Custom, offerings.Current.GetPackage("spring_sale").PackageType);
            Assert.IsNull(offerings.Current.Monthly);
            Assert.AreEqual(PackageType.Lifetime, offerings["lifetime_offer"].Lifetime.PackageType);
            Assert.IsNull(offerings["yok"]);
        }

        [Test]
        public void MissingCurrentOfferingIsNull()
        {
            var offerings = ModelParser.ParseOfferings("{\"currentOfferingId\":null,\"offerings\":[]}");
            Assert.IsNull(offerings.Current);
            Assert.AreEqual(0, offerings.All.Count);
        }

        [Test]
        public void ParsesPurchaseLogInAndAttributeResults()
        {
            var purchase = ModelParser.ParsePurchaseResult(new FakePlatform().PurchaseJson());
            Assert.AreEqual("2000000123", purchase.TransactionIdentifier);
            Assert.AreEqual("user_42", purchase.CustomerInfo.AppUserId);

            var bridgeLogIn = ModelParser.ParseLogInResult("{\"customerInfo\":" + Fixtures.CustomerInfo + ",\"created\":true}");
            Assert.IsTrue(bridgeLogIn.Created);
            var serverLogIn = ModelParser.ParseLogInResult("{\"subscriber\":" + Fixtures.CustomerInfo + ",\"created\":false}");
            Assert.IsFalse(serverLogIn.Created);
            Assert.AreEqual("user_42", serverLogIn.CustomerInfo.AppUserId);

            var attributes = ModelParser.ParseSetAttributesResult("{\"updated\":3,\"deleted\":1,\"ignored\":[\"$ip\"]}");
            Assert.AreEqual(3, attributes.Updated);
            Assert.AreEqual(1, attributes.Deleted);
            CollectionAssert.AreEqual(new[] { "$ip" }, attributes.Ignored);
        }

        [TestCase("not json")]
        [TestCase("[]")]
        [TestCase("{\"entitlements\":{}}")]
        [TestCase("{\"appUserId\":\"u\",\"entitlements\":{\"e\":{\"identifier\":\"e\",\"isActive\":\"evet\",\"productId\":\"p\"}}}")]
        [TestCase("{\"appUserId\":\"u\",\"firstSeenAt\":\"dün\"}")]
        public void MalformedCustomerInfoIsUnexpectedResponse(string json)
        {
            var error = Assert.Throws<MonaryoException>(() => ModelParser.ParseCustomerInfo(json));
            Assert.AreEqual(MonaryoErrorCode.UnexpectedResponse, error.Code);
        }
    }

    public class ValidationTests
    {
        [Test]
        public void ApiKeyRules()
        {
            Assert.AreEqual("mpk_abc", Validation.ApiKey("mpk_abc"));
            Assert.AreEqual(MonaryoErrorCode.SecretKeyNotAllowed, Assert.Throws<MonaryoException>(() => Validation.ApiKey("msk_abc")).Code);
            Assert.AreEqual(MonaryoErrorCode.ConfigurationError, Assert.Throws<MonaryoException>(() => Validation.ApiKey(" ")).Code);
            Assert.AreEqual(MonaryoErrorCode.InvalidApiKey, Assert.Throws<MonaryoException>(() => Validation.ApiKey("abc")).Code);
            Assert.AreEqual(MonaryoErrorCode.InvalidApiKey, Assert.Throws<MonaryoException>(() => Validation.ApiKey("mpk_")).Code);
            Assert.AreEqual(MonaryoErrorCode.InvalidApiKey, Assert.Throws<MonaryoException>(() => Validation.ApiKey(" mpk_abc")).Code);
        }

        [Test]
        public void BaseUrlRules()
        {
            Assert.IsNull(Validation.BaseUrl(null));
            Assert.AreEqual("http://localhost:8080", Validation.BaseUrl("http://localhost:8080/"));
            Assert.AreEqual(MonaryoErrorCode.ConfigurationError, Assert.Throws<MonaryoException>(() => Validation.BaseUrl("ftp://x")).Code);
            Assert.Throws<MonaryoException>(() => Validation.BaseUrl("api.monaryo.com"));
        }

        [Test]
        public void AppUserIdRules()
        {
            Assert.AreEqual("user_42@acme:1.x-y", Validation.AppUserId("user_42@acme:1.x-y"));
            Assert.AreEqual(MonaryoErrorCode.InvalidAppUserId, Assert.Throws<MonaryoException>(() => Validation.AppUserId("")).Code);
            Assert.Throws<MonaryoException>(() => Validation.AppUserId(new string('a', 129)));
            Assert.Throws<MonaryoException>(() => Validation.AppUserId("ayşe"));
            StringAssert.Contains("$anon:", Assert.Throws<MonaryoException>(() => Validation.AppUserId("$anon:x")).Message);
        }

        [Test]
        public void AnonymousIdsAreUuidV4()
        {
            var id = Validation.NewAnonymousId();
            StringAssert.StartsWith("$anon:", id);
            Assert.IsTrue(Validation.IsAnonymousId(id));
            Assert.IsFalse(Validation.IsAnonymousId("$anon:123"));
            Assert.AreNotEqual(id, Validation.NewAnonymousId());
        }

        [Test]
        public void AttributeRules()
        {
            var valid = Validation.Attributes(new Dictionary<string, string>
            {
                { "$email", "ayse@example.com" }, { "favorite_team", "Fenerbahçe" }, { "plan_hint", null },
            });
            Assert.AreEqual(3, valid.Count);
            Assert.IsNull(valid["plan_hint"]);

            var error = Assert.Throws<MonaryoException>(() => Validation.Attributes(new Dictionary<string, string>
            {
                { "$ip", "1.2.3.4" }, { "1bad", "x" }, { "long", new string('x', 501) }, { "ok", "y" },
            }));
            Assert.AreEqual(MonaryoErrorCode.ValidationFailed, error.Code);
            Assert.AreEqual("unknown_reserved_key", error.Fields["$ip"]);
            Assert.AreEqual("invalid_key", error.Fields["1bad"]);
            Assert.AreEqual("too_long", error.Fields["long"]);
            Assert.IsFalse(error.Fields.ContainsKey("ok"));

            // 500 kod noktası: emoji iki UTF-16 birimi olsa da tek karakter sayılır.
            var emoji = string.Concat(System.Linq.Enumerable.Repeat("😀", 500));
            Assert.DoesNotThrow(() => Validation.Attributes(new Dictionary<string, string> { { "e", emoji } }));

            Assert.AreEqual("required", Assert.Throws<MonaryoException>(() => Validation.Attributes(new Dictionary<string, string>())).Fields["attributes"]);
            var many = new Dictionary<string, string>();
            for (var index = 0; index < 51; index++) many["k" + index] = "v";
            Assert.AreEqual("too_many", Assert.Throws<MonaryoException>(() => Validation.Attributes(many)).Fields["attributes"]);
        }

        [Test]
        public void ProductIdsAreDeduplicated()
        {
            CollectionAssert.AreEqual(new[] { "coins", "gems" }, Validation.ProductIds(new[] { "coins", "gems", "coins" }));
            Assert.Throws<MonaryoException>(() => Validation.ProductIds(new[] { "coins", " " }));
            Assert.IsEmpty(Validation.ProductIds(null));
        }
    }

    public class ErrorCodeTests
    {
        [TestCase("invalid_configuration", MonaryoErrorCode.ConfigurationError)]
        [TestCase("decoding_failed", MonaryoErrorCode.UnexpectedResponse)]
        [TestCase("purchase_pending", MonaryoErrorCode.PaymentPending)]
        [TestCase("invalid_response", MonaryoErrorCode.UnexpectedResponse)]
        [TestCase("store_problem", MonaryoErrorCode.StoreError)]
        [TestCase("billing_unavailable", MonaryoErrorCode.StoreNotAvailable)]
        [TestCase("timeout", MonaryoErrorCode.NetworkError)]
        [TestCase("purchase_cancelled", MonaryoErrorCode.PurchaseCancelled)]
        [TestCase("store_verification_failed", MonaryoErrorCode.StoreVerificationFailed)]
        [TestCase("test_store_disabled", MonaryoErrorCode.TestStoreDisabled)]
        public void NormalizesNativeAliases(string raw, string expected)
        {
            Assert.AreEqual(expected, MonaryoErrorCode.Normalize(raw));
        }

        [Test]
        public void UnknownCodesFallBackByStatus()
        {
            Assert.AreEqual(MonaryoErrorCode.UnexpectedResponse, MonaryoErrorCode.Normalize("brand_new_code", 409));
            Assert.AreEqual(MonaryoErrorCode.RateLimited, MonaryoErrorCode.Normalize(null, 429));
            Assert.AreEqual(MonaryoErrorCode.UnknownError, MonaryoErrorCode.Normalize("mystery"));
        }

        [Test]
        public void FromPayloadKeepsServerDetails()
        {
            var payload = (IDictionary<string, object>)Json.Parse(
                "{\"code\":\"validation_failed\",\"message\":\"Geçersiz\",\"status\":422,\"traceId\":\"6a94\",\"detail\":\"d\",\"fields\":{\"appUserId\":\"required\"}}");
            var error = MonaryoException.FromPayload(payload);
            Assert.AreEqual(MonaryoErrorCode.ValidationFailed, error.Code);
            Assert.AreEqual(422, error.Status);
            Assert.AreEqual("6a94", error.TraceId);
            Assert.AreEqual("d", error.Detail);
            Assert.AreEqual("required", error.Fields["appUserId"]);
            Assert.AreEqual("validation_failed", error.NativeCode);
            StringAssert.Contains("trace_id: 6a94", error.ToString());
        }

        [Test]
        public void RetryableAndCancelledFlags()
        {
            Assert.IsTrue(new MonaryoException(MonaryoErrorCode.PurchaseCancelled, "x").UserCancelled);
            Assert.IsTrue(new MonaryoException(MonaryoErrorCode.NetworkError, "x").IsRetryable);
            Assert.IsTrue(new MonaryoException(MonaryoErrorCode.UnexpectedResponse, "x", 503).IsRetryable);
            Assert.IsFalse(new MonaryoException(MonaryoErrorCode.ValidationFailed, "x", 422).IsRetryable);
        }
    }
}
