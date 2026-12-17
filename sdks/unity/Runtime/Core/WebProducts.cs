using System;
using System.Collections.Generic;
using System.Globalization;

namespace MonaryoSdk
{
    /// <summary>
    /// Web ürünleri (sözleşme 3.11.1): <c>products.web</c> alanını okuma ve fiyat biçimlendirme. Fiyat her zaman sunucunun
    /// sağlayıcıdan okuduğu değerdir; istemci fiyat üretmez ve göndermez.
    /// </summary>
    internal static class WebProducts
    {
        private static readonly Dictionary<string, string> Symbols = new Dictionary<string, string>
        {
            { "USD", "$" }, { "EUR", "€" }, { "GBP", "£" }, { "TRY", "₺" }, { "JPY", "¥" }, { "CNY", "CN¥" }, { "KRW", "₩" },
            { "INR", "₹" }, { "BRL", "R$" }, { "CAD", "CA$" }, { "AUD", "A$" }, { "NZD", "NZ$" }, { "MXN", "MX$" },
            { "HKD", "HK$" }, { "TWD", "NT$" }, { "ILS", "₪" }, { "VND", "₫" }, { "UAH", "₴" }, { "RUB", "₽" }, { "KZT", "₸" },
            { "AZN", "₼" }, { "PHP", "₱" }, { "NGN", "₦" },
        };

        private static readonly HashSet<string> ZeroDecimal = new HashSet<string>
        {
            "BIF", "CLP", "DJF", "GNF", "ISK", "JPY", "KMF", "KRW", "PYG", "RWF", "UGX", "VND", "VUV", "XAF", "XOF", "XPF",
        };

        private static readonly HashSet<string> ThreeDecimal = new HashSet<string> { "BHD", "IQD", "JOD", "KWD", "LYD", "OMR", "TND" };

        /// <summary>
        /// Sunucu paketinin web ürünü. Alan ek bilgidir: yoksa, <c>null</c> ise ya da beklenmeyen biçimdeyse teklif bozulmaz,
        /// paket web'de satın alınamaz sayılır.
        /// </summary>
        public static WebProduct FromServerPackage(IDictionary<string, object> package)
        {
            return package.TryGetValue("products", out var raw) && raw is IDictionary<string, object> products &&
                   products.TryGetValue("web", out var web)
                ? From(web)
                : null;
        }

        public static WebProduct From(object value)
        {
            if (!(value is IDictionary<string, object> map)) return null;
            var productId = JsonValues.OptionalString(map, "productId");
            var provider = JsonValues.OptionalString(map, "provider");
            var currency = JsonValues.OptionalString(map, "currency");
            if (string.IsNullOrEmpty(productId) || string.IsNullOrEmpty(provider) || string.IsNullOrEmpty(currency)) return null;
            if (!map.TryGetValue("priceMicros", out var rawPrice) || !(rawPrice is long priceMicros) || priceMicros < 0) return null;
            return new WebProduct(productId, provider, priceMicros, currency,
                NullIfEmpty(JsonValues.OptionalString(map, "period")), NullIfEmpty(JsonValues.OptionalString(map, "trialPeriod")));
        }

        /// <summary>Köprü biçimindeki karşılığı; <see cref="From"/> ile geri çözülür.</summary>
        public static Dictionary<string, object> ToBridgeObject(WebProduct product)
        {
            return new Dictionary<string, object>
            {
                { "productId", product.ProductId },
                { "provider", product.Provider },
                { "priceMicros", product.PriceMicros },
                { "currency", product.Currency },
                { "period", product.Period },
                { "trialPeriod", product.TrialPeriod },
            };
        }

        /// <summary>
        /// Tutarı kültürün sayı biçimiyle yazar (ör. Türkçede <c>₺399,99</c>). Simge para biriminden gelir; kültürün kendi
        /// para birimi kullanılmaz. Simgesi bilinmeyen para birimi koduyla yazılır.
        /// </summary>
        public static string FormatPrice(long priceMicros, string currency, CultureInfo culture)
        {
            var code = currency.ToUpperInvariant();
            var format = (NumberFormatInfo)culture.NumberFormat.Clone();
            format.CurrencyDecimalDigits = ZeroDecimal.Contains(code) ? 0 : ThreeDecimal.Contains(code) ? 3 : 2;
            if (Symbols.TryGetValue(code, out var symbol))
            {
                format.CurrencySymbol = symbol;
            }
            else
            {
                format.CurrencySymbol = code;
                // Kod sayıya yapışmaz: "$n" → "$ n", "n$" → "n $".
                if (format.CurrencyPositivePattern < 2) format.CurrencyPositivePattern += 2;
            }
            return (priceMicros / 1000000m).ToString("C", format);
        }

        /// <summary>Dil etiketinin kültürü; tanınmıyorsa çalışma ortamının kültürü.</summary>
        public static CultureInfo CultureFor(string language)
        {
            if (!string.IsNullOrWhiteSpace(language))
            {
                try
                {
                    return CultureInfo.GetCultureInfo(language.Trim());
                }
                catch (CultureNotFoundException)
                {
                    // Geçersiz etiket ya da kültür verisi olmayan çalışma ortamı.
                }
            }
            return CultureInfo.CurrentCulture;
        }

        private static string NullIfEmpty(string value)
        {
            return string.IsNullOrEmpty(value) ? null : value;
        }
    }
}
