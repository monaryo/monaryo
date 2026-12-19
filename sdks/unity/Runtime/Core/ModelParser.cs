using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text;

namespace MonaryoSdk
{
    /// <summary>Çözülmüş JSON değerlerinden tip güvenli okuma yardımcıları.</summary>
    internal static class JsonValues
    {
        public static string OptionalString(IDictionary<string, object> map, string key)
        {
            return map.TryGetValue(key, out var value) && value is string text ? text : null;
        }

        public static int? OptionalInt(IDictionary<string, object> map, string key)
        {
            if (!map.TryGetValue(key, out var value) || value == null) return null;
            switch (value)
            {
                case long number when number >= int.MinValue && number <= int.MaxValue: return (int)number;
                case double number when Math.Abs(number % 1) < double.Epsilon: return (int)number;
                case string text when int.TryParse(text, NumberStyles.Integer, CultureInfo.InvariantCulture, out var parsed): return parsed;
                default: return null;
            }
        }
    }

    /// <summary>
    /// Yerel köprülerden (iOS/Android) ve Monaryo API'sinden gelen JSON'u modellere çevirir. Biçim
    /// React Native ve Capacitor köprüleriyle aynıdır; sunucunun <c>{ "subscriber": … }</c> sarmalı da kabul edilir.
    /// Biçim bozuksa <see cref="MonaryoErrorCode.UnexpectedResponse"/> fırlatılır; sözleşmeye sonradan eklenen
    /// enum değerleri hata değil <c>Unknown</c> olur.
    /// </summary>
    internal static class ModelParser
    {
        private static readonly Dictionary<string, PackageType> PackageTypes = new Dictionary<string, PackageType>
        {
            { "$annual", PackageType.Annual },
            { "$six_month", PackageType.SixMonth },
            { "$three_month", PackageType.ThreeMonth },
            { "$two_month", PackageType.TwoMonth },
            { "$monthly", PackageType.Monthly },
            { "$weekly", PackageType.Weekly },
            { "$lifetime", PackageType.Lifetime },
        };

        public static PackageType PackageTypeFor(string identifier)
        {
            return identifier != null && PackageTypes.TryGetValue(identifier, out var type) ? type : PackageType.Custom;
        }

        public static CustomerInfo ParseCustomerInfo(string json)
        {
            return Decode(json, "CustomerInfo", value => CustomerInfoFrom(value, "customerInfo"));
        }

        public static Offerings ParseOfferings(string json)
        {
            return Decode(json, "Offerings", value =>
            {
                var raw = Object(value, "offerings");
                var all = new Dictionary<string, Offering>();
                var list = Array(Get(raw, "offerings"), "offerings.offerings");
                for (var index = 0; index < list.Count; index++)
                {
                    var offering = OfferingFrom(list[index], $"offerings.offerings[{index}]");
                    all[offering.Identifier] = offering;
                }
                var currentId = OptionalString(Get(raw, "currentOfferingId"), "offerings.currentOfferingId");
                var current = currentId != null && all.TryGetValue(currentId, out var found) ? found : null;
                return new Offerings(current, all);
            });
        }

        public static PurchaseResult ParsePurchaseResult(string json)
        {
            return Decode(json, "PurchaseResult", value => PurchaseResultFrom(value, "purchase"));
        }

        private static PurchaseResult PurchaseResultFrom(object value, string path)
        {
            var raw = Object(value, path);
            return new PurchaseResult(
                CustomerInfoFrom(Get(raw, "customerInfo"), $"{path}.customerInfo"),
                String(Get(raw, "productIdentifier"), $"{path}.productIdentifier"),
                String(Get(raw, "transactionIdentifier"), $"{path}.transactionIdentifier"));
        }

        /// <summary>Köprünün App Store satın alma niyeti olayı (<c>{ productIdentifier, winBackOfferIdentifier }</c>).</summary>
        public static StorePurchaseIntent ParsePurchaseIntent(string json)
        {
            return Decode(json, "StorePurchaseIntent", value =>
            {
                var raw = Object(value, "purchaseIntent");
                var productIdentifier = String(Get(raw, "productIdentifier"), "purchaseIntent.productIdentifier");
                if (productIdentifier.Length == 0) throw Fail("purchaseIntent.productIdentifier", "boş olmayan metin");
                var offer = OptionalString(Get(raw, "winBackOfferIdentifier"), "purchaseIntent.winBackOfferIdentifier");
                return new StorePurchaseIntent(productIdentifier, string.IsNullOrEmpty(offer) ? null : offer);
            });
        }

        public static LogInResult ParseLogInResult(string json)
        {
            return Decode(json, "LogInResult", value =>
            {
                var raw = Object(value, "logIn");
                // Sunucu `/identify` yanıtı `{ subscriber, created }`, köprü yanıtı `{ customerInfo, created }` biçimindedir.
                var info = raw.ContainsKey("customerInfo") ? Get(raw, "customerInfo") : raw;
                return new LogInResult(CustomerInfoFrom(info, "logIn.customerInfo"), Boolean(Get(raw, "created"), "logIn.created", false));
            });
        }

        /// <summary>Apple Ads isteğinin durum metnini çözer; tanınmayan değer <c>Unknown</c> olur.</summary>
        public static AppleAdsAttributionStatus ParseAppleAdsStatus(string value)
        {
            switch (value)
            {
                case "pending": return AppleAdsAttributionStatus.Pending;
                case "attributed": return AppleAdsAttributionStatus.Attributed;
                case "not_attributed": return AppleAdsAttributionStatus.NotAttributed;
                default: return AppleAdsAttributionStatus.Unknown;
            }
        }

        public static SetAttributesResult ParseSetAttributesResult(string json)
        {
            return Decode(json, "SetAttributesResult", value =>
            {
                var raw = Object(value, "attributes");
                var ignored = Array(Get(raw, "ignored"), "attributes.ignored")
                    .Select((item, index) => String(item, $"attributes.ignored[{index}]"))
                    .ToList();
                return new SetAttributesResult(
                    (int)Long(Get(raw, "updated"), "attributes.updated"),
                    (int)Long(Get(raw, "deleted"), "attributes.deleted"),
                    ignored);
            });
        }

        // MARK: - Web ödemesi (sözleşme 3.11)

        /// <summary>Ödeme oturumunu çözer; bilinmeyen durum ve sağlayıcı hata değildir.</summary>
        public static Checkout ParseCheckout(object value)
        {
            return Decode(value, "Checkout", item => CheckoutFrom(item, "checkout"));
        }

        /// <summary>Platformun <c>{ status, checkout, purchase }</c> sonucunu çözer; oturum yoksa (<c>null</c>) <c>null</c> döner.</summary>
        public static ResumeCheckoutResult ParseResumeCheckoutResult(string json)
        {
            if (json == null) return null;
            return Decode(json, "ResumeCheckoutResult", value =>
            {
                var raw = Object(value, "resume");
                var purchase = Get(raw, "purchase");
                if (!Enum.TryParse(String(Get(raw, "status"), "resume.status"), out ResumeCheckoutStatus status))
                    throw Fail("resume.status", "Completed | Pending | Cancelled | Expired | Failed");
                return new ResumeCheckoutResult(
                    status,
                    CheckoutFrom(Get(raw, "checkout"), "resume.checkout"),
                    purchase == null ? null : PurchaseResultFrom(purchase, "resume.purchase"));
            });
        }

        private static Checkout CheckoutFrom(object value, string path)
        {
            var raw = Object(value, path);
            var id = String(Get(raw, "id"), $"{path}.id");
            if (id.Length == 0) throw Fail($"{path}.id", "boş olmayan metin");
            var status = String(Get(raw, "status"), $"{path}.status");
            return new Checkout(
                id,
                String(Get(raw, "provider"), $"{path}.provider"),
                CheckoutStatusFrom(status),
                status,
                OptionalString(Get(raw, "url"), $"{path}.url"),
                OptionalDate(Get(raw, "expiresAt"), $"{path}.expiresAt"),
                String(Get(raw, "productId"), $"{path}.productId"),
                OptionalString(Get(raw, "transactionId"), $"{path}.transactionId"));
        }

        // MARK: - Cüzdan (sözleşme 3.10)

        public static Wallet ParseWallet(string json)
        {
            return Decode(json, "Wallet", value =>
            {
                var raw = Object(value, "wallet");
                return new Wallet(
                    String(Get(raw, "appUserId"), "wallet.appUserId"),
                    RequiredArray(Get(raw, "balances"), "wallet.balances")
                        .Select((item, index) => BalanceFrom(item, $"wallet.balances[{index}]"))
                        .ToList(),
                    VerificationFrom(Get(raw, "verification")));
            });
        }

        public static WalletTransactionPage ParseWalletPage(string json)
        {
            return Decode(json, "WalletTransactionPage", value =>
            {
                var raw = Object(value, "page");
                return new WalletTransactionPage(
                    RequiredArray(Get(raw, "transactions"), "page.transactions")
                        .Select((item, index) => WalletTransactionFrom(item, $"page.transactions[{index}]"))
                        .ToList(),
                    OptionalString(Get(raw, "nextCursor"), "page.nextCursor"),
                    VerificationFrom(Get(raw, "verification")));
            });
        }

        public static WalletOperation ParseWalletOperation(string json)
        {
            return Decode(json, "WalletOperation", value =>
            {
                var raw = Object(value, "operation");
                return new WalletOperation(
                    String(Get(raw, "appUserId"), "operation.appUserId"),
                    WalletTransactionFrom(Get(raw, "transaction"), "operation.transaction"),
                    StrictLong(Get(Object(Get(raw, "balance"), "operation.balance"), "balance"), "operation.balance.balance"),
                    VerificationFrom(Get(raw, "verification")));
            });
        }

        private static WalletBalance BalanceFrom(object value, string path)
        {
            var raw = Object(value, path);
            return new WalletBalance(
                String(Get(raw, "currency"), $"{path}.currency"),
                String(Get(raw, "name"), $"{path}.name"),
                StrictLong(Get(raw, "balance"), $"{path}.balance"),
                OptionalDate(Get(raw, "updatedAt"), $"{path}.updatedAt"));
        }

        private static WalletTransaction WalletTransactionFrom(object value, string path)
        {
            var raw = Object(value, path);
            var store = Get(raw, "store");
            return new WalletTransaction(
                String(Get(raw, "id"), $"{path}.id"),
                String(Get(raw, "currency"), $"{path}.currency"),
                StrictLong(Get(raw, "amount"), $"{path}.amount"),
                String(Get(raw, "reason"), $"{path}.reason"),
                StrictLong(Get(raw, "balanceAfter"), $"{path}.balanceAfter"),
                OptionalString(Get(raw, "reference"), $"{path}.reference"),
                store == null ? (Store?)null : StoreFrom(store),
                OptionalString(Get(raw, "storeTransactionId"), $"{path}.storeTransactionId"),
                OptionalDate(Get(raw, "createdAt"), $"{path}.createdAt") ?? throw Fail($"{path}.createdAt", "ISO 8601 zaman"));
        }

        /// <summary>Sunucunun <c>{ "offers": [...] }</c> yanıtını (köprüler aynı biçimi kullanır) çözer.</summary>
        public static IReadOnlyList<StoreOffer> ParseOffers(string json)
        {
            return Decode(json, "StoreOffer", value =>
            {
                var raw = Object(value, "offers");
                return (IReadOnlyList<StoreOffer>)Array(Get(raw, "offers"), "offers.offers")
                    .Select((item, index) => OfferFrom(item, $"offers.offers[{index}]"))
                    .ToList();
            });
        }

        /// <summary>Köprünün paywall sonucunu (<c>{ type, customerInfo?, error? }</c>) çözer.</summary>
        public static PaywallResult ParsePaywallResult(string json)
        {
            return Decode(json, "PaywallResult", value =>
            {
                var raw = Object(value, "paywall");
                var type = String(Get(raw, "type"), "paywall.type");
                switch (type)
                {
                    case "purchased":
                        return new PaywallResult(PaywallResultType.Purchased, CustomerInfoFrom(Get(raw, "customerInfo"), "paywall.customerInfo"), null);
                    case "restored":
                        return new PaywallResult(PaywallResultType.Restored, CustomerInfoFrom(Get(raw, "customerInfo"), "paywall.customerInfo"), null);
                    case "cancelled":
                        return new PaywallResult(PaywallResultType.Cancelled, null, null);
                    case "error":
                        return new PaywallResult(PaywallResultType.Error, null, ErrorFrom(Get(raw, "error"), "paywall.error"));
                    default:
                        throw Fail("paywall.type", "purchased | restored | cancelled | error");
                }
            });
        }

        /// <summary>Köprünün akış sonucunu (<c>{ type, answers, lastScreenId?, error? }</c>) çözer.</summary>
        /// <summary><c>{ id, version, document }</c>; belge nesne olarak doğrulanır ve JSON metni olarak taşınır.</summary>
        public static MonaryoFlow ParseFlow(string json)
        {
            return Decode(json, "MonaryoFlow", value =>
            {
                var raw = Object(value, "flow");
                var version = Long(Get(raw, "version"), "flow.version");
                if (version < 1 || version > int.MaxValue) throw Fail("flow.version", "pozitif tamsayı");
                var document = Object(Get(raw, "document"), "flow.document");
                return new MonaryoFlow(String(Get(raw, "id"), "flow.id"), (int)version, Json.Serialize(document));
            });
        }

        public static FlowResult ParseFlowResult(string json)
        {
            return Decode(json, "FlowResult", value =>
            {
                var raw = Object(value, "flow");
                var type = String(Get(raw, "type"), "flow.type");
                switch (type)
                {
                    case "completed":
                        return new FlowResult(FlowResultType.Completed, FlowAnswers(Get(raw, "answers")), Get(raw, "lastScreenId") as string, null);
                    case "dismissed":
                        return new FlowResult(FlowResultType.Dismissed, FlowAnswers(Get(raw, "answers")), Get(raw, "lastScreenId") as string, null);
                    case "error":
                        return new FlowResult(FlowResultType.Error, null, null, ErrorFrom(Get(raw, "error"), "flow.error"));
                    default:
                        throw Fail("flow.type", "completed | dismissed | error");
                }
            });
        }

        /// <summary>Yanıtlar soru kimliğinden seçenek kimliklerine eşlemedir; alan yoksa boş kabul edilir.</summary>
        private static IReadOnlyDictionary<string, IReadOnlyList<string>> FlowAnswers(object value)
        {
            var answers = new Dictionary<string, IReadOnlyList<string>>();
            if (value == null) return answers;
            foreach (var pair in Object(value, "flow.answers"))
            {
                answers[pair.Key] = Array(pair.Value, $"flow.answers.{pair.Key}")
                    .Select((option, index) => String(option, $"flow.answers.{pair.Key}[{index}]"))
                    .ToList();
            }
            return answers;
        }

        /// <summary>Köprünün Customer Center sonucunu (<c>{ type, customerInfo?, error? }</c>) çözer.</summary>
        public static CustomerCenterResult ParseCustomerCenterResult(string json)
        {
            return Decode(json, "CustomerCenterResult", value =>
            {
                var raw = Object(value, "customerCenter");
                var type = String(Get(raw, "type"), "customerCenter.type");
                switch (type)
                {
                    case "dismissed":
                        return new CustomerCenterResult(CustomerCenterResultType.Dismissed, null, null);
                    case "restored":
                        return new CustomerCenterResult(CustomerCenterResultType.Restored,
                            CustomerInfoFrom(Get(raw, "customerInfo"), "customerCenter.customerInfo"), null);
                    case "error":
                        return new CustomerCenterResult(CustomerCenterResultType.Error, null, ErrorFrom(Get(raw, "error"), "customerCenter.error"));
                    default:
                        throw Fail("customerCenter.type", "dismissed | restored | error");
                }
            });
        }

        /// <summary>Çözülmüş bir değerden (ör. köprünün `{ value }` sarmalı) CustomerInfo üretir.</summary>
        public static CustomerInfo CustomerInfoFromValue(object value)
        {
            return Decode(value, "CustomerInfo", item => CustomerInfoFrom(item, "customerInfo"));
        }

        // MARK: - Modeller

        private static CustomerInfo CustomerInfoFrom(object value, string path)
        {
            var raw = Object(value, path);
            var body = Get(raw, "subscriber") is IDictionary<string, object> wrapped ? wrapped : raw;
            var appUserId = String(Get(body, "appUserId"), $"{path}.appUserId");
            var entitlements = new Dictionary<string, EntitlementInfo>();
            var rawEntitlements = Get(body, "entitlements");
            if (rawEntitlements != null)
            {
                foreach (var pair in Object(rawEntitlements, $"{path}.entitlements"))
                {
                    entitlements[pair.Key] = EntitlementFrom(pair.Value, $"{path}.entitlements.{pair.Key}");
                }
            }
            var subscriptions = Array(Get(body, "subscriptions"), $"{path}.subscriptions")
                .Select((item, index) => SubscriptionFrom(item, $"{path}.subscriptions[{index}]"))
                .ToList();
            var nonSubscriptions = Array(Get(body, "nonSubscriptions"), $"{path}.nonSubscriptions")
                .Select((item, index) => NonSubscriptionFrom(item, $"{path}.nonSubscriptions[{index}]"))
                .ToList();
            var managementUrl = OptionalString(Get(body, "managementUrl"), $"{path}.managementUrl");
            return new CustomerInfo(
                appUserId,
                OptionalString(Get(body, "originalAppUserId"), $"{path}.originalAppUserId") ?? appUserId,
                OptionalDate(Get(body, "firstSeenAt"), $"{path}.firstSeenAt"),
                OptionalDate(Get(body, "requestedAt"), $"{path}.requestedAt"),
                string.IsNullOrEmpty(managementUrl) ? null : managementUrl,
                entitlements,
                subscriptions,
                nonSubscriptions,
                Fingerprint(body),
                VerificationFrom(Get(body, "verification")));
        }

        private static StoreOffer OfferFrom(object value, string path)
        {
            var raw = Object(value, path);
            var rawStore = String(Get(raw, "store"), $"{path}.store");
            var rawKind = String(Get(raw, "kind"), $"{path}.kind");
            var redemptionUrl = OptionalString(Get(raw, "redemptionUrl"), $"{path}.redemptionUrl");
            var code = OptionalString(Get(raw, "code"), $"{path}.code");
            return new StoreOffer(
                StoreFrom(rawStore),
                rawStore,
                OfferKindFrom(rawKind),
                rawKind,
                String(Get(raw, "productId"), $"{path}.productId"),
                String(Get(raw, "offerIdentifier"), $"{path}.offerIdentifier"),
                OptionalString(Get(raw, "displayName"), $"{path}.displayName") ?? string.Empty,
                Boolean(Get(raw, "eligible"), $"{path}.eligible", false),
                Boolean(Get(raw, "requiresSignature"), $"{path}.requiresSignature", false),
                string.IsNullOrEmpty(code) ? null : code,
                string.IsNullOrEmpty(redemptionUrl) ? null : redemptionUrl);
        }

        /// <summary>Sonuç yükündeki hata nesnesini (<c>{ code, message, status, traceId, detail, fields }</c>) çözer.</summary>
        private static MonaryoException ErrorFrom(object value, string path)
        {
            return MonaryoException.FromPayload(Object(value, path));
        }

        private static EntitlementInfo EntitlementFrom(object value, string path)
        {
            var raw = Object(value, path);
            return new EntitlementInfo(
                String(Get(raw, "identifier"), $"{path}.identifier"),
                Boolean(Get(raw, "isActive"), $"{path}.isActive"),
                String(Get(raw, "productId"), $"{path}.productId"),
                StoreFrom(Get(raw, "store")),
                PeriodTypeFrom(Get(raw, "periodType")),
                OptionalDate(Get(raw, "purchasedAt"), $"{path}.purchasedAt"),
                OptionalDate(Get(raw, "expiresAt"), $"{path}.expiresAt"),
                Boolean(Get(raw, "willRenew"), $"{path}.willRenew", false),
                Boolean(Get(raw, "isSandbox"), $"{path}.isSandbox", false),
                OptionalDate(Get(raw, "billingIssueDetectedAt"), $"{path}.billingIssueDetectedAt"),
                OptionalDate(Get(raw, "unsubscribeDetectedAt"), $"{path}.unsubscribeDetectedAt"),
                Boolean(Get(raw, "isProvisional"), $"{path}.isProvisional", false));
        }

        private static SubscriptionInfo SubscriptionFrom(object value, string path)
        {
            var raw = Object(value, path);
            return new SubscriptionInfo(
                String(Get(raw, "productId"), $"{path}.productId"),
                StoreFrom(Get(raw, "store")),
                StatusFrom(Get(raw, "status")),
                PeriodTypeFrom(Get(raw, "periodType")),
                OptionalDate(Get(raw, "purchasedAt"), $"{path}.purchasedAt"),
                OptionalDate(Get(raw, "originalPurchasedAt"), $"{path}.originalPurchasedAt"),
                OptionalDate(Get(raw, "expiresAt"), $"{path}.expiresAt"),
                Boolean(Get(raw, "willRenew"), $"{path}.willRenew", false),
                Boolean(Get(raw, "isSandbox"), $"{path}.isSandbox", false),
                OptionalLong(Get(raw, "priceMicros"), $"{path}.priceMicros"),
                OptionalString(Get(raw, "currency"), $"{path}.currency"));
        }

        private static NonSubscriptionTransaction NonSubscriptionFrom(object value, string path)
        {
            var raw = Object(value, path);
            return new NonSubscriptionTransaction(
                String(Get(raw, "productId"), $"{path}.productId"),
                StoreFrom(Get(raw, "store")),
                OptionalDate(Get(raw, "purchasedAt"), $"{path}.purchasedAt"),
                OptionalString(Get(raw, "transactionId"), $"{path}.transactionId"),
                Boolean(Get(raw, "isSandbox"), $"{path}.isSandbox", false));
        }

        private static Offering OfferingFrom(object value, string path)
        {
            var raw = Object(value, path);
            var identifier = String(Get(raw, "identifier"), $"{path}.identifier");
            var packages = Array(Get(raw, "availablePackages"), $"{path}.availablePackages")
                .Select((item, index) => PackageFrom(item, identifier, $"{path}.availablePackages[{index}]"))
                .ToList();
            var metadata = Get(raw, "metadata") is IDictionary<string, object> map
                ? new Dictionary<string, object>(map)
                : new Dictionary<string, object>();
            return new Offering(identifier, OptionalString(Get(raw, "description"), $"{path}.description"), metadata, packages);
        }

        private static Package PackageFrom(object value, string offeringIdentifier, string path)
        {
            var raw = Object(value, path);
            var product = Object(Get(raw, "product"), $"{path}.product");
            var productPath = $"{path}.product";
            return new Package(
                String(Get(raw, "identifier"), $"{path}.identifier"),
                offeringIdentifier,
                new StoreProduct(
                    String(Get(product, "identifier"), $"{productPath}.identifier"),
                    OptionalString(Get(product, "title"), $"{productPath}.title") ?? string.Empty,
                    OptionalString(Get(product, "description"), $"{productPath}.description") ?? string.Empty,
                    Double(Get(product, "price"), $"{productPath}.price"),
                    String(Get(product, "priceString"), $"{productPath}.priceString"),
                    Long(Get(product, "priceMicros"), $"{productPath}.priceMicros"),
                    OptionalString(Get(product, "currencyCode"), $"{productPath}.currencyCode"),
                    OptionalString(Get(product, "subscriptionPeriod"), $"{productPath}.subscriptionPeriod"),
                    OptionalString(Get(product, "basePlanId"), $"{productPath}.basePlanId"),
                    Boolean(Get(product, "isTestStoreProduct"), $"{productPath}.isTestStoreProduct", false)),
                WebProducts.From(Get(raw, "webProduct")));
        }

        // MARK: - Enum'lar (ileriye uyum: bilinmeyen değer `Unknown`)

        private static Store StoreFrom(object value)
        {
            switch (value as string)
            {
                case "apple": return Store.Apple;
                case "google": return Store.Google;
                case "amazon": return Store.Amazon;
                case "stripe": return Store.Stripe;
                case "promotional": return Store.Promotional;
                case "test": return Store.Test;
                case "paddle": return Store.Paddle;
                case "iyzico": return Store.Iyzico;
                default: return Store.Unknown;
            }
        }

        private static CheckoutStatus CheckoutStatusFrom(string value)
        {
            switch (value)
            {
                case "open": return CheckoutStatus.Open;
                case "processing": return CheckoutStatus.Processing;
                case "completed": return CheckoutStatus.Completed;
                case "expired": return CheckoutStatus.Expired;
                case "failed": return CheckoutStatus.Failed;
                default: return CheckoutStatus.Unknown;
            }
        }

        private static StoreOfferKind OfferKindFrom(string value)
        {
            switch (value)
            {
                case "promotional": return StoreOfferKind.Promotional;
                case "win_back": return StoreOfferKind.WinBack;
                case "offer_code": return StoreOfferKind.OfferCode;
                case "developer_offer": return StoreOfferKind.DeveloperOffer;
                default: return StoreOfferKind.Unknown;
            }
        }

        private static VerificationResult VerificationFrom(object value)
        {
            switch (value as string)
            {
                case "verified": return VerificationResult.Verified;
                case "failed": return VerificationResult.Failed;
                default: return VerificationResult.NotRequested;
            }
        }

        /// <summary>Doğrulama sonucunun JSON değeri (Swift/Kotlin köprüleriyle aynı).</summary>
        internal static string VerificationValue(VerificationResult result)
        {
            switch (result)
            {
                case VerificationResult.Verified: return "verified";
                case VerificationResult.Failed: return "failed";
                default: return "notRequested";
            }
        }

        private static PeriodType PeriodTypeFrom(object value)
        {
            if (value == null) return PeriodType.Normal;
            switch (value as string)
            {
                case "normal": return PeriodType.Normal;
                case "trial": return PeriodType.Trial;
                case "intro": return PeriodType.Intro;
                default: return PeriodType.Unknown;
            }
        }

        private static SubscriptionStatus StatusFrom(object value)
        {
            switch (value as string)
            {
                case "active": return SubscriptionStatus.Active;
                case "in_grace_period": return SubscriptionStatus.InGracePeriod;
                case "in_billing_retry": return SubscriptionStatus.InBillingRetry;
                case "paused": return SubscriptionStatus.Paused;
                case "expired": return SubscriptionStatus.Expired;
                case "revoked": return SubscriptionStatus.Revoked;
                default: return SubscriptionStatus.Unknown;
            }
        }

        // MARK: - Temel okuyucular

        private sealed class PayloadException : Exception
        {
            public PayloadException(string message) : base(message)
            {
            }
        }

        private static T Decode<T>(string json, string what, Func<object, T> build)
        {
            if (json == null) throw Unexpected(what, "JSON metni yok", null);
            object value;
            try
            {
                value = Json.Parse(json);
            }
            catch (FormatException error)
            {
                throw Unexpected(what, error.Message, error);
            }
            return Decode(value, what, build);
        }

        private static T Decode<T>(object value, string what, Func<object, T> build)
        {
            try
            {
                return build(value);
            }
            catch (PayloadException error)
            {
                throw Unexpected(what, error.Message, error);
            }
        }

        private static MonaryoException Unexpected(string what, string reason, Exception inner)
        {
            return new MonaryoException(
                MonaryoErrorCode.UnexpectedResponse,
                $"Monaryo: {what} çözülemedi ({reason}).",
                innerException: inner);
        }

        private static Exception Fail(string path, string expected)
        {
            return new PayloadException($"{path}: {expected} bekleniyordu");
        }

        private static object Get(IDictionary<string, object> map, string key)
        {
            return map.TryGetValue(key, out var value) ? value : null;
        }

        private static IDictionary<string, object> Object(object value, string path)
        {
            return value as IDictionary<string, object> ?? throw Fail(path, "nesne");
        }

        private static IList<object> Array(object value, string path)
        {
            if (value == null) return new List<object>();
            return value as IList<object> ?? throw Fail(path, "dizi");
        }

        private static string String(object value, string path)
        {
            return value as string ?? throw Fail(path, "metin");
        }

        private static string OptionalString(object value, string path)
        {
            return value == null ? null : String(value, path);
        }

        private static bool Boolean(object value, string path, bool? fallback = null)
        {
            if (value is bool flag) return flag;
            if (value == null && fallback.HasValue) return fallback.Value;
            throw Fail(path, "mantıksal değer");
        }

        private static long Long(object value, string path)
        {
            switch (value)
            {
                case long number: return number;
                case double number when !double.IsNaN(number) && !double.IsInfinity(number): return (long)Math.Round(number);
                default: throw Fail(path, "sayı");
            }
        }

        /// <summary>Bakiyede yalnız gerçek 64 bit tamsayı kabul edilir; kesirli ya da aralık dışı değer yuvarlanmaz.</summary>
        private static long StrictLong(object value, string path)
        {
            return value is long number ? number : throw Fail(path, "64 bit tamsayı");
        }

        private static IList<object> RequiredArray(object value, string path)
        {
            return value as IList<object> ?? throw Fail(path, "dizi");
        }

        private static long? OptionalLong(object value, string path)
        {
            return value == null ? (long?)null : Long(value, path);
        }

        private static double Double(object value, string path)
        {
            switch (value)
            {
                case long number: return number;
                case double number when !double.IsNaN(number) && !double.IsInfinity(number): return number;
                default: throw Fail(path, "sayı");
            }
        }

        private static DateTime? OptionalDate(object value, string path)
        {
            if (value == null) return null;
            var text = String(value, path);
            if (DateTime.TryParse(text, CultureInfo.InvariantCulture, DateTimeStyles.AdjustToUniversal | DateTimeStyles.AssumeUniversal, out var date))
                return DateTime.SpecifyKind(date, DateTimeKind.Utc);
            throw Fail(path, "ISO 8601 zaman");
        }

        // MARK: - Parmak izi

        private static string Fingerprint(IDictionary<string, object> body)
        {
            var builder = new StringBuilder();
            Canonical(builder, body, true);
            return builder.ToString();
        }

        /// <summary>Anahtar sırasından bağımsız JSON (Swift `JSONEncoder` sözlük sırasını korumaz).</summary>
        private static void Canonical(StringBuilder builder, object value, bool skipRequestedAt)
        {
            switch (value)
            {
                case IDictionary<string, object> map:
                    builder.Append('{');
                    var first = true;
                    foreach (var key in map.Keys.OrderBy(item => item, StringComparer.Ordinal))
                    {
                        if (skipRequestedAt && key == "requestedAt") continue;
                        if (!first) builder.Append(',');
                        first = false;
                        builder.Append(Json.Serialize(key)).Append(':');
                        Canonical(builder, map[key], false);
                    }
                    builder.Append('}');
                    break;
                case IList<object> list:
                    builder.Append('[');
                    for (var index = 0; index < list.Count; index++)
                    {
                        if (index > 0) builder.Append(',');
                        Canonical(builder, list[index], false);
                    }
                    builder.Append(']');
                    break;
                default:
                    builder.Append(Json.Serialize(value));
                    break;
            }
        }
    }
}
