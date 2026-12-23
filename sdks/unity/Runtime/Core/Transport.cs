using System;
using System.Collections.Generic;
using System.Threading.Tasks;

namespace MonaryoSdk
{
    /// <summary>SDK sürümü; <c>X-Monaryo-SDK: unity/&lt;sürüm&gt;</c> başlığında gönderilir.</summary>
    public static class MonaryoVersion
    {
        public const string Value = "1.5.0";
    }

    /// <summary>Taşıyıcıya verilen HTTP isteği.</summary>
    internal sealed class HttpRequestData
    {
        public HttpRequestData(string method, string url, IReadOnlyDictionary<string, string> headers, string body)
        {
            Method = method;
            Url = url;
            Headers = headers;
            Body = body;
        }

        public string Method { get; }
        public string Url { get; }
        public IReadOnlyDictionary<string, string> Headers { get; }
        /// <summary>JSON gövde; <c>GET</c> isteklerinde <c>null</c>.</summary>
        public string Body { get; }
    }

    /// <summary>Taşıyıcının döndürdüğü HTTP yanıtı.</summary>
    internal sealed class HttpResponseData
    {
        private static readonly IReadOnlyDictionary<string, string> NoHeaders = new Dictionary<string, string>();

        /// <param name="status">HTTP durum kodu.</param>
        /// <param name="body">Gövde metni (UTF-8).</param>
        /// <param name="retryAfter"><c>Retry-After</c> başlığı.</param>
        /// <param name="headers">Yanıt başlıkları (adlar büyük/küçük harf duyarsız aranır).</param>
        /// <param name="bodyBytes">Gövdenin ham baytları; verilmezse <paramref name="body"/> UTF-8 olarak kodlanır.</param>
        public HttpResponseData(int status, string body, string retryAfter = null,
            IReadOnlyDictionary<string, string> headers = null, byte[] bodyBytes = null)
        {
            Status = status;
            Body = body;
            RetryAfter = retryAfter;
            Headers = headers ?? NoHeaders;
            BodyBytes = bodyBytes ?? System.Text.Encoding.UTF8.GetBytes(body ?? string.Empty);
        }

        public int Status { get; }
        public string Body { get; }
        /// <summary><c>Retry-After</c> başlığı (saniye); yoksa <c>null</c>.</summary>
        public string RetryAfter { get; }
        public IReadOnlyDictionary<string, string> Headers { get; }
        /// <summary>İmza özetinin hesaplandığı ham gövde baytları (sözleşme 3.7.2).</summary>
        public byte[] BodyBytes { get; }

        /// <summary>Başlık değeri (ad büyük/küçük harf duyarsız); yoksa <c>null</c>.</summary>
        public string Header(string name)
        {
            foreach (var pair in Headers)
            {
                if (string.Equals(pair.Key, name, StringComparison.OrdinalIgnoreCase)) return pair.Value;
            }
            return null;
        }
    }

    /// <summary>
    /// HTTP taşıyıcısı. Unity'de <c>UnityWebRequest</c> ile uygulanır. Ağa ulaşılamazsa ya da süre dolarsa
    /// <see cref="MonaryoErrorCode.NetworkError"/> koduyla <see cref="MonaryoException"/> fırlatmalıdır;
    /// HTTP hata durumlarını (4xx/5xx) fırlatmadan döndürmelidir.
    /// </summary>
    internal interface IHttpTransport
    {
        Task<HttpResponseData> SendAsync(HttpRequestData request, TimeSpan timeout);
    }

    /// <summary>Kalıcı anahtar-değer deposu (Unity'de <c>PlayerPrefs</c>).</summary>
    internal interface IKeyValueStore
    {
        string Get(string key);

        void Set(string key, string value);

        void Remove(string key);
    }

    /// <summary>Bellekte tutulan depo; testlerde ve kalıcı depo kullanılamadığında kullanılır.</summary>
    internal sealed class MemoryKeyValueStore : IKeyValueStore
    {
        private readonly Dictionary<string, string> _values = new Dictionary<string, string>();

        public string Get(string key)
        {
            lock (_values) return _values.TryGetValue(key, out var value) ? value : null;
        }

        public void Set(string key, string value)
        {
            lock (_values) _values[key] = value;
        }

        public void Remove(string key)
        {
            lock (_values) _values.Remove(key);
        }
    }
}
