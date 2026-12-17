namespace MonaryoSdk.Tests
{
    /// <summary>React Native / Capacitor testleriyle aynı köprü biçimindeki örnek yanıtlar.</summary>
    internal static class Fixtures
    {
        public const string Wallet = @"{""appUserId"":""user_42"",""balances"":[
  {""currency"":""coins"",""name"":""Coins"",""balance"":0,""updatedAt"":null},
  {""currency"":""gems"",""name"":""Gems"",""balance"":9007199254740993,""updatedAt"":""2026-12-12T09:30:00Z""}]}";

        public const string WalletOperation = @"{""appUserId"":""user_42"",""transaction"":{""id"":""t1"",""currency"":""gems"",
  ""amount"":-50,""reason"":""spend"",""balanceAfter"":300,""reference"":""sword"",""createdAt"":""2026-12-12T09:31:00Z""},
  ""balance"":{""currency"":""gems"",""balance"":300}}";

        public const string CustomerInfo = @"{
  ""appUserId"": ""user_42"",
  ""originalAppUserId"": ""$anon:3f1c2b7e-0000-4000-8000-000000000000"",
  ""firstSeenAt"": ""2026-12-01T10:00:00Z"",
  ""requestedAt"": ""2026-12-12T09:30:00Z"",
  ""managementUrl"": ""https://apps.apple.com/account/subscriptions"",
  ""entitlements"": {
    ""premium"": {
      ""identifier"": ""premium"",
      ""isActive"": true,
      ""productId"": ""com.acme.premium.annual"",
      ""store"": ""apple"",
      ""periodType"": ""normal"",
      ""purchasedAt"": ""2026-12-01T10:05:00Z"",
      ""expiresAt"": ""2027-12-01T10:05:00Z"",
      ""willRenew"": true,
      ""isSandbox"": false,
      ""billingIssueDetectedAt"": null,
      ""unsubscribeDetectedAt"": null
    },
    ""pro_tools"": {
      ""identifier"": ""pro_tools"",
      ""isActive"": false,
      ""productId"": ""com.acme.tools"",
      ""store"": ""google"",
      ""periodType"": ""trial"",
      ""purchasedAt"": ""2026-10-01T10:05:00Z"",
      ""expiresAt"": ""2026-11-01T10:05:00Z"",
      ""willRenew"": false,
      ""isSandbox"": true,
      ""billingIssueDetectedAt"": null,
      ""unsubscribeDetectedAt"": ""2026-10-15T08:00:00Z""
    }
  },
  ""subscriptions"": [
    {
      ""productId"": ""com.acme.premium.annual"",
      ""store"": ""apple"",
      ""status"": ""active"",
      ""periodType"": ""normal"",
      ""purchasedAt"": ""2026-12-01T10:05:00Z"",
      ""originalPurchasedAt"": ""2026-12-01T10:05:00Z"",
      ""expiresAt"": ""2027-12-01T10:05:00Z"",
      ""willRenew"": true,
      ""isSandbox"": false,
      ""priceMicros"": 59990000,
      ""currency"": ""USD""
    }
  ],
  ""nonSubscriptions"": [
    { ""productId"": ""com.acme.coins.100"", ""store"": ""google"", ""purchasedAt"": ""2026-12-03T08:00:00Z"", ""transactionId"": ""GPA.1234-5678"", ""isSandbox"": false }
  ]
}";

        public const string Offerings = @"{
  ""currentOfferingId"": ""default"",
  ""offerings"": [
    {
      ""identifier"": ""default"",
      ""description"": ""Standart teklif"",
      ""metadata"": { ""theme"": ""dark"" },
      ""availablePackages"": [
        {
          ""identifier"": ""$annual"",
          ""product"": {
            ""identifier"": ""com.acme.premium.annual"",
            ""title"": ""Premium Yıllık"",
            ""description"": ""Bütün özellikler"",
            ""price"": 599.99,
            ""priceString"": ""₺599,99"",
            ""priceMicros"": 599990000,
            ""currencyCode"": ""TRY"",
            ""subscriptionPeriod"": ""P1Y"",
            ""basePlanId"": null
          }
        },
        {
          ""identifier"": ""spring_sale"",
          ""product"": {
            ""identifier"": ""com.acme.premium.sale"",
            ""title"": ""Bahar İndirimi"",
            ""description"": """",
            ""price"": 299.99,
            ""priceString"": ""₺299,99"",
            ""priceMicros"": 299990000,
            ""currencyCode"": ""TRY"",
            ""subscriptionPeriod"": ""P1M"",
            ""basePlanId"": null
          }
        }
      ]
    },
    {
      ""identifier"": ""lifetime_offer"",
      ""description"": null,
      ""metadata"": {},
      ""availablePackages"": [
        {
          ""identifier"": ""$lifetime"",
          ""product"": {
            ""identifier"": ""com.acme.lifetime"",
            ""title"": ""Ömür Boyu"",
            ""description"": ""Tek seferlik"",
            ""price"": 1999.99,
            ""priceString"": ""₺1.999,99"",
            ""priceMicros"": 1999990000,
            ""currencyCode"": ""TRY"",
            ""subscriptionPeriod"": null,
            ""basePlanId"": null
          }
        }
      ]
    }
  ]
}";

        /// <summary>Sözleşme 3.8.1 teklif yanıtı (köprüler aynı biçimi döndürür); son kayıt bilinmeyen bir tür taşır.</summary>
        public const string Offers = @"{
  ""offers"": [
    { ""store"": ""apple"", ""kind"": ""promotional"", ""productId"": ""com.acme.premium.annual"", ""offerIdentifier"": ""comeback50"",
      ""displayName"": ""Geri dön %50"", ""eligible"": true, ""requiresSignature"": true },
    { ""store"": ""google"", ""kind"": ""offer_code"", ""productId"": ""premium_annual"", ""offerIdentifier"": ""basin"",
      ""displayName"": ""Basın"", ""eligible"": true, ""requiresSignature"": false,
      ""code"": ""BASIN2026"", ""redemptionUrl"": ""https://play.google.com/redeem?code=BASIN2026"" },
    { ""store"": ""google"", ""kind"": ""developer_offer"", ""productId"": ""premium_annual"", ""offerIdentifier"": ""winter"",
      ""displayName"": ""Kış"", ""eligible"": false, ""requiresSignature"": false, ""code"": null, ""redemptionUrl"": """" },
    { ""store"": ""apple"", ""kind"": ""future_kind"", ""productId"": ""com.acme.premium.annual"", ""offerIdentifier"": ""x"",
      ""displayName"": ""Gelecek"", ""eligible"": true, ""requiresSignature"": false }
  ]
}";

        /// <summary>Sözleşme 3.4'teki sunucu teklif yanıtı (fiyatsız, platform ürün kimlikleriyle).</summary>
        public const string ServerOfferings = @"{
  ""currentOfferingId"": ""default"",
  ""offerings"": [
    {
      ""identifier"": ""default"",
      ""description"": ""Standart teklif"",
      ""metadata"": { ""theme"": ""dark"" },
      ""packages"": [
        { ""identifier"": ""$annual"", ""platformProductIds"": { ""apple"": ""com.acme.premium.annual"", ""google"": ""premium_annual:annual-base"" } },
        { ""identifier"": ""$monthly"", ""platformProductIds"": { ""google"": ""premium_monthly:monthly-base"" } },
        { ""identifier"": ""$lifetime"", ""platformProductIds"": { ""apple"": ""com.acme.lifetime"" } },
        { ""identifier"": ""web_only"", ""platformProductIds"": {} }
      ]
    }
  ]
}";

        public const string FlowCompleted =
            "{\"type\":\"completed\",\"answers\":{\"goal\":[\"work\"],\"topics\":[\"notes\",\"habits\"]},\"lastScreenId\":\"offer\"}";
    }
}
