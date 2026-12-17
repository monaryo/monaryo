using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text.RegularExpressions;

namespace MonaryoSdk
{
    /// <summary>
    /// İstemci tarafı doğrulamalar (sözleşme bölüm 1, 2, 3.5). Kurallar React Native / Capacitor
    /// <c>validation.ts</c> ile birebir aynıdır; hata yerel köprüye ya da ağa gitmeden tek tip kodla döner.
    /// </summary>
    internal static class Validation
    {
        /// <summary>İstemcinin gönderebileceği rezerve anahtarlar. <c>$ip</c> bilinçli olarak yoktur.</summary>
        public static readonly IReadOnlyCollection<string> ReservedAttributeKeys = new HashSet<string>
        {
            "$email", "$displayName", "$phoneNumber", "$apnsTokens", "$fcmTokens", "$idfa", "$idfv", "$gpsAdId", "$attConsentStatus",
            "$refundDataConsent",
        };

        public const string AnonymousPrefix = "$anon:";
        public const int MaxAttributeValueLength = 500;
        public const int MaxAttributesPerRequest = 50;

        private static readonly Regex CustomAttributeKey = new Regex("^[A-Za-z][A-Za-z0-9_.-]{0,39}$", RegexOptions.CultureInvariant);
        private static readonly Regex FlowIdPattern = new Regex("^[a-z][a-z0-9-]{1,62}\\z", RegexOptions.CultureInvariant);
        private static readonly Regex AppUserIdPattern = new Regex("^[A-Za-z0-9._:@-]{1,128}$", RegexOptions.CultureInvariant);
        private static readonly Regex AnonymousPattern = new Regex(
            "^\\$anon:[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$",
            RegexOptions.CultureInvariant | RegexOptions.IgnoreCase);

        public static string ApiKey(string apiKey)
        {
            if (string.IsNullOrWhiteSpace(apiKey))
                throw Configuration(MonaryoErrorCode.ConfigurationError, "apiKey zorunludur.");
            if (apiKey.Trim().StartsWith("msk_", StringComparison.Ordinal))
                throw Configuration(MonaryoErrorCode.SecretKeyNotAllowed,
                    "gizli anahtar (msk_) mobil uygulamada kullanılamaz; herkese açık anahtar (mpk_) kullanın.");
            if (apiKey != apiKey.Trim() || !apiKey.StartsWith("mpk_", StringComparison.Ordinal) || apiKey.Length <= 4)
                throw Configuration(MonaryoErrorCode.InvalidApiKey, "geçersiz API anahtarı; 'mpk_' ile başlayan herkese açık anahtar bekleniyor.");
            return apiKey;
        }

        /// <summary>Akış kimliğini doğrular (sözleşme 3.13: küçük harfle başlar; küçük harf, rakam ve tire; 2-63 karakter).</summary>
        public static string FlowId(string flowId)
        {
            if (flowId == null || !FlowIdPattern.IsMatch(flowId))
                throw new MonaryoException(MonaryoErrorCode.ValidationFailed,
                    "Monaryo: akış kimliği geçersiz (küçük harfle başlamalı; küçük harf, rakam ve tire içerebilir).",
                    fields: new Dictionary<string, string> { { "flowId", "invalid" } });
            return flowId;
        }

        /// <summary>Yerleşim anahtarını doğrular; <c>null</c> yerleşimsiz istek demektir.</summary>
        public static string Placement(string placement)
        {
            if (placement != null && string.IsNullOrWhiteSpace(placement))
                throw new MonaryoException(MonaryoErrorCode.ValidationFailed, "Monaryo: yerleşim anahtarı boş olamaz.",
                    fields: new Dictionary<string, string> { { "placement", "required" } });
            return placement;
        }

        /// <summary>Gözlemci kipi kaydı: iOS işlem kimliği, Android satın alma jetonu ister.</summary>
        public static void RecordPurchase(RecordPurchaseRequest request, string platform)
        {
            var fields = new Dictionary<string, string>();
            if (string.IsNullOrWhiteSpace(request?.ProductId)) fields["productId"] = "required";
            if (platform == "ios" && string.IsNullOrWhiteSpace(request?.TransactionId)) fields["transactionId"] = "required";
            if (platform == "android" && string.IsNullOrWhiteSpace(request?.PurchaseToken)) fields["purchaseToken"] = "required";
            if (fields.Count > 0)
                throw new MonaryoException(MonaryoErrorCode.ValidationFailed,
                    "Monaryo: RecordPurchaseAsync için eksik değer: " + string.Join(", ", fields.Keys), fields: fields);
        }

        /// <summary>Gözlemci kipindeki Amazon kaydı: fiyat ve para birimi birlikte verilir (sözleşme 3.12).</summary>
        public static void RecordAmazonPurchase(RecordAmazonPurchaseRequest request)
        {
            var fields = new Dictionary<string, string>();
            if (string.IsNullOrWhiteSpace(request?.ReceiptId)) fields["receiptId"] = "required";
            if (string.IsNullOrWhiteSpace(request?.AmazonUserId)) fields["amazonUserId"] = "required";
            if (request != null)
            {
                if (request.PriceMicros < 0) fields["priceMicros"] = "invalid_value";
                if (request.PriceMicros == null && request.Currency != null) fields["priceMicros"] = "required";
                if (request.Currency != null && !Regex.IsMatch(request.Currency, "^[A-Z]{3}$")) fields["currency"] = "invalid_value";
                if (request.Currency == null && request.PriceMicros != null) fields["currency"] = "required";
            }
            if (fields.Count > 0)
                throw new MonaryoException(MonaryoErrorCode.ValidationFailed,
                    "Monaryo: RecordAmazonPurchaseAsync için geçersiz değer: " + string.Join(", ", fields.Keys), fields: fields);
        }

        /// <summary>Temel adresi doğrular; yalnız http(s). Sondaki <c>/</c> kaldırılır. <c>null</c> varsayılan adres demektir.</summary>
        public static string BaseUrl(string baseUrl)
        {
            if (baseUrl == null) return null;
            var trimmed = baseUrl.Trim();
            if (!Uri.TryCreate(trimmed, UriKind.Absolute, out var uri) ||
                (uri.Scheme != Uri.UriSchemeHttp && uri.Scheme != Uri.UriSchemeHttps) ||
                string.IsNullOrEmpty(uri.Host))
                throw Configuration(MonaryoErrorCode.ConfigurationError, "baseUrl http:// ya da https:// ile başlayan geçerli bir adres olmalıdır.");
            return trimmed.TrimEnd('/');
        }

        /// <summary>Geliştiricinin verdiği kimliği doğrular. <c>$anon:</c> önekli kimlikler SDK'ya aittir.</summary>
        public static string AppUserId(string appUserId)
        {
            if (appUserId == null || !AppUserIdPattern.IsMatch(appUserId))
            {
                if (appUserId != null && appUserId.StartsWith(AnonymousPrefix, StringComparison.Ordinal))
                    throw Configuration(MonaryoErrorCode.InvalidAppUserId,
                        "'$anon:' önekli kimlikler SDK tarafından üretilir; LogIn/Configure ile verilemez.");
                throw Configuration(MonaryoErrorCode.InvalidAppUserId, "appUserId 1–128 karakter olmalı ve yalnız [A-Za-z0-9._:@-] içermelidir.");
            }
            return appUserId;
        }

        /// <summary>SDK'nın ürettiği biçimde bir anonim kimlik mi?</summary>
        public static bool IsAnonymousId(string appUserId)
        {
            return appUserId != null && AnonymousPattern.IsMatch(appUserId);
        }

        public static string NewAnonymousId()
        {
            return AnonymousPrefix + Guid.NewGuid().ToString("D", CultureInfo.InvariantCulture).ToLowerInvariant();
        }

        public static IList<string> ProductIds(IEnumerable<string> ids)
        {
            if (ids == null) return new List<string>();
            var list = ids.ToList();
            if (list.Any(string.IsNullOrWhiteSpace))
                throw Configuration(MonaryoErrorCode.ConfigurationError, "AndroidConsumableProductIds boş olmayan metinlerden oluşmalıdır.");
            return list.Distinct().ToList();
        }

        /// <summary>
        /// Gömülü Ed25519 açık anahtarlarını doğrular: her biri 32 baytlık anahtarın standart base64 biçimi olmalıdır.
        /// Boşluklar kırpılır, yinelenenler atılır.
        /// </summary>
        public static IList<string> SigningPublicKeys(IEnumerable<string> keys)
        {
            if (keys == null) return new List<string>();
            var result = new List<string>();
            foreach (var key in keys)
            {
                var trimmed = key?.Trim();
                if (ResponseSignature.DecodeBase64(trimmed)?.Length != ResponseSignature.PublicKeyLength)
                    throw Configuration(MonaryoErrorCode.ConfigurationError,
                        "SigningPublicKeys: her anahtar 32 baytlık Ed25519 açık anahtarının standart base64 biçimi olmalıdır.");
                if (!result.Contains(trimmed)) result.Add(trimmed);
            }
            return result;
        }

        /// <summary>
        /// Öznitelikleri doğrular. <c>null</c> değer silme demektir. Hatalı anahtarlar
        /// <see cref="MonaryoException.Fields"/> içinde <c>validation_failed</c> ile döner.
        /// </summary>
        public static Dictionary<string, string> Attributes(IDictionary<string, string> attributes)
        {
            if (attributes == null)
                throw Invalid(new Dictionary<string, string> { { "attributes", "object" } }, "öznitelikler anahtar-değer sözlüğü olmalı.");
            if (attributes.Count == 0)
                throw Invalid(new Dictionary<string, string> { { "attributes", "required" } }, "en az bir öznitelik gerekli.");
            if (attributes.Count > MaxAttributesPerRequest)
                throw Invalid(new Dictionary<string, string> { { "attributes", "too_many" } },
                    $"tek çağrıda en çok {MaxAttributesPerRequest} öznitelik gönderilebilir.");

            var fields = new Dictionary<string, string>();
            var result = new Dictionary<string, string>();
            foreach (var pair in attributes)
            {
                var key = pair.Key ?? string.Empty;
                if (key.StartsWith("$", StringComparison.Ordinal))
                {
                    if (!ReservedAttributeKeys.Contains(key)) fields[key] = "unknown_reserved_key";
                }
                else if (!CustomAttributeKey.IsMatch(key))
                {
                    fields[key] = "invalid_key";
                }

                if (pair.Value == null)
                {
                    result[key] = null;
                }
                else if (CodePointLength(pair.Value) > MaxAttributeValueLength)
                {
                    if (!fields.ContainsKey(key)) fields[key] = "too_long";
                }
                else
                {
                    result[key] = pair.Value;
                }
            }
            if (fields.Count > 0) throw Invalid(fields, "geçersiz öznitelik: " + string.Join(", ", fields.Keys));
            return result;
        }

        /// <summary>Karakter sayısı UTF-16 birimi değil kod noktası olarak sayılır (sunucu ve diğer SDK'larla aynı).</summary>
        private static int CodePointLength(string value)
        {
            var count = 0;
            for (var index = 0; index < value.Length; index++)
            {
                if (char.IsHighSurrogate(value[index]) && index + 1 < value.Length && char.IsLowSurrogate(value[index + 1])) index++;
                count++;
            }
            return count;
        }

        // MARK: - Cüzdan (sözleşme 3.10)

        public const long MaxWalletAmount = 1000000000;
        public const int MaxWalletPageSize = 200;

        // Başlık değeri olarak taşınabilen anahtar: 1–200 yazdırılabilir ASCII, uçlarda boşluk yok. `$` sondaki satır
        // sonunu kabul ettiğinden `\z` kullanılır.
        private static readonly Regex IdempotencyKeyPattern = new Regex(
            "^[\\x21-\\x7E](?:[\\x20-\\x7E]{0,198}[\\x21-\\x7E])?\\z", RegexOptions.CultureInvariant);

        private static readonly Regex WebRedemptionParameter = new Regex("[?&#]monaryo_code=([^&#]*)", RegexOptions.CultureInvariant);

        /// <summary>
        /// Elle yazılan kodu olduğu gibi, uygulamayı açan adresten <c>monaryo_code</c> değerini alır (sözleşme 3.16). Biçimini
        /// sunucu doğrular.
        /// </summary>
        public static string WebRedemptionCode(string codeOrUrl)
        {
            var text = (codeOrUrl ?? string.Empty).Trim();
            var match = WebRedemptionParameter.Match(text);
            if (match.Success) text = match.Groups[1].Value;
            else if (text.Contains("://")) text = string.Empty;
            if (text.Length == 0)
                throw Invalid(new Dictionary<string, string> { { "code", "required" } }, "kullanma kodu bulunamadı.");
            return text;
        }

        public static void Spend(string currency, long amount, string idempotencyKey)
        {
            var fields = new Dictionary<string, string>();
            if (string.IsNullOrWhiteSpace(currency)) fields["currency"] = "invalid";
            if (amount < 1 || amount > MaxWalletAmount) fields["amount"] = "invalid";
            if (!IdempotencyKeyPattern.IsMatch(idempotencyKey)) fields["Idempotency-Key"] = "invalid";
            ThrowIfInvalidWalletRequest(fields);
        }

        public static void WalletPage(string currency, int? limit, string cursor)
        {
            var fields = new Dictionary<string, string>();
            if (currency != null && string.IsNullOrWhiteSpace(currency)) fields["currency"] = "invalid";
            if (limit < 1 || limit > MaxWalletPageSize) fields["limit"] = "invalid";
            if (cursor != null && cursor.Length == 0) fields["cursor"] = "invalid";
            ThrowIfInvalidWalletRequest(fields);
        }

        private static void ThrowIfInvalidWalletRequest(Dictionary<string, string> fields)
        {
            if (fields.Count > 0) throw Invalid(fields, "geçersiz cüzdan isteği: " + string.Join(", ", fields.Keys));
        }

        private static MonaryoException Configuration(string code, string message)
        {
            return new MonaryoException(code, "Monaryo: " + message);
        }

        private static MonaryoException Invalid(IReadOnlyDictionary<string, string> fields, string message)
        {
            return new MonaryoException(MonaryoErrorCode.ValidationFailed, "Monaryo: " + message, fields: fields);
        }
    }
}
