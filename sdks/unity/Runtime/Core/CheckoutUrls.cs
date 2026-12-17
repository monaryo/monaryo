using System;
using System.Linq;
using System.Text.RegularExpressions;

namespace MonaryoSdk
{
    /// <summary>
    /// Web ödemesinin dönüş adresleri (sözleşme 3.11.2). Adresteki parametreler yalnız hangi oturumun sorulacağını söyler;
    /// ödeme kanıtı değildir. Adresin geri kalanı (sorgu, <c>#</c> bölümü) bayt bayt korunur.
    /// </summary>
    internal static class CheckoutUrls
    {
        /// <summary>Sunucunun dönüş adresine eklediği oturum kimliği.</summary>
        public const string CheckoutParam = "monaryo_checkout";
        /// <summary>SDK'nın <c>cancelUrl</c> adresine eklediği işaret (<c>cancelled</c>).</summary>
        public const string ResultParam = "monaryo_checkout_result";
        /// <summary>SDK'nın yeni pencere kipinde dönüş adreslerine eklediği işaret.</summary>
        public const string PopupParam = "monaryo_checkout_popup";

        private static readonly Regex CheckoutIdPattern = new Regex("^[A-Za-z0-9_-]{1,128}\\z", RegexOptions.CultureInvariant);

        internal sealed class Return
        {
            public string CheckoutId;
            public bool Cancelled;
            public bool Popup;
        }

        /// <summary>Adresteki dönüş parametreleri; yoksa ya da kimlik biçimi geçersizse <c>null</c>.</summary>
        public static Return Read(string href)
        {
            var checkoutId = Parameter(href, CheckoutParam);
            if (checkoutId == null || !CheckoutIdPattern.IsMatch(checkoutId)) return null;
            return new Return
            {
                CheckoutId = checkoutId,
                Cancelled = Parameter(href, ResultParam) == "cancelled",
                Popup = Parameter(href, PopupParam) == "1",
            };
        }

        public static string WithParameter(string url, string name, string value)
        {
            return Rewrite(url, segment => NameOf(segment) != name, name + "=" + value);
        }

        /// <summary>Ödeme parametreleri kaldırılmış adres; hiçbiri yoksa adresin kendisi.</summary>
        public static string WithoutCheckoutParameters(string url)
        {
            if (Parameter(url, CheckoutParam) == null && Parameter(url, ResultParam) == null && Parameter(url, PopupParam) == null) return url;
            return Rewrite(url, segment =>
            {
                var name = NameOf(segment);
                return name != CheckoutParam && name != ResultParam && name != PopupParam;
            }, null);
        }

        /// <summary>
        /// Tarayıcı dilinin sunucunun kabul ettiği biçimi (<c>tr</c>, <c>pt-BR</c>, <c>zh-Hans</c>). Uymayan dil (ör.
        /// <c>fil</c>) için <c>null</c> döner; kendiliğinden bulunan dil ödemeyi doğrulama hatasına düşürmemelidir.
        /// </summary>
        public static string CheckoutLocale(string tag)
        {
            var parts = (tag ?? string.Empty).Split('-');
            if (parts[0].Length != 2 || !parts[0].All(IsAsciiLetter)) return null;
            var language = parts[0].ToLowerInvariant();
            var hasRegion = parts.Length > 1 && parts[1].Length >= 2 && parts[1].Length <= 4 &&
                            parts[1].All(item => IsAsciiLetter(item) || (item >= '0' && item <= '9'));
            return hasRegion ? language + "-" + parts[1] : language;
        }

        private static bool IsAsciiLetter(char value) => (value >= 'a' && value <= 'z') || (value >= 'A' && value <= 'Z');

        public static bool IsWebUrl(string value)
        {
            return Uri.TryCreate(value, UriKind.Absolute, out var uri) && (uri.Scheme == Uri.UriSchemeHttps || uri.Scheme == Uri.UriSchemeHttp);
        }

        /// <summary>Sağlayıcı sayfası yalnız <c>https</c> olabilir; <c>http</c> yalnız yerel geliştirme sunucusunda kabul edilir.</summary>
        public static bool IsSafeCheckoutUrl(string value)
        {
            if (!Uri.TryCreate(value, UriKind.Absolute, out var uri)) return false;
            return uri.Scheme == Uri.UriSchemeHttps ||
                   (uri.Scheme == Uri.UriSchemeHttp && (uri.Host == "localhost" || uri.Host == "127.0.0.1" || uri.Host == "[::1]"));
        }

        private static string Parameter(string url, string name)
        {
            Split(url, out _, out var query, out _);
            var segment = query?.Split('&').FirstOrDefault(item => NameOf(item) == name);
            if (segment == null) return null;
            var separator = segment.IndexOf('=');
            return separator < 0 ? string.Empty : Uri.UnescapeDataString(segment.Substring(separator + 1));
        }

        private static string Rewrite(string url, Func<string, bool> keep, string added)
        {
            Split(url, out var path, out var query, out var fragment);
            var segments = (query ?? string.Empty).Split('&').Where(item => item.Length > 0 && keep(item)).ToList();
            if (added != null) segments.Add(added);
            return path + (segments.Count > 0 ? "?" + string.Join("&", segments) : string.Empty) + fragment;
        }

        private static void Split(string url, out string path, out string query, out string fragment)
        {
            var text = url ?? string.Empty;
            var hash = text.IndexOf('#');
            fragment = hash < 0 ? string.Empty : text.Substring(hash);
            if (hash >= 0) text = text.Substring(0, hash);
            var mark = text.IndexOf('?');
            path = mark < 0 ? text : text.Substring(0, mark);
            query = mark < 0 ? null : text.Substring(mark + 1);
        }

        private static string NameOf(string segment)
        {
            var separator = segment.IndexOf('=');
            return Uri.UnescapeDataString(separator < 0 ? segment : segment.Substring(0, separator));
        }
    }
}
