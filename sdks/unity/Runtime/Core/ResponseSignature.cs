using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Threading.Tasks;

namespace MonaryoSdk
{
    /// <summary>Yanıt imzası doğrulama anahtarı (sözleşme 3.7.1).</summary>
    internal sealed class SigningKey
    {
        public SigningKey(string keyId, byte[] publicKey)
        {
            KeyId = keyId;
            PublicKey = publicKey;
        }

        public string KeyId { get; }
        public byte[] PublicKey { get; }
    }

    /// <summary>İmzalı yanıtların (sözleşme 3.7.2) ileti biçimi ve yardımcıları; Swift/Kotlin SDK'larıyla aynıdır.</summary>
    internal static class ResponseSignature
    {
        public const string Version = "monaryo-sdk-signature-v1";
        public const string HeaderNonce = "X-Monaryo-Nonce";
        public const string HeaderSignature = "X-Monaryo-Signature";
        public const string HeaderKeyId = "X-Monaryo-Signature-Key-Id";
        public const string HeaderTimestamp = "X-Monaryo-Signature-Timestamp";
        public const string KeysPath = "/sdk/v1/keys";
        public const int PublicKeyLength = Ed25519.PublicKeyLength;
        public const int SignatureLength = Ed25519.SignatureLength;

        /// <summary>Sözleşme 3.7.3: cihaz saati kayması toleransı.</summary>
        public static readonly TimeSpan MaxClockSkew = TimeSpan.FromMinutes(5);

        private const int NonceBytes = 16;

        /// <summary>Yedi satırlık imza iletisi; satırlar <c>\n</c> ile birleşir, sonda satır sonu yoktur.</summary>
        public static byte[] Message(string keyId, string nonce, string method, string pathAndQuery, int status, string timestamp, byte[] body)
        {
            var lines = new[]
            {
                Version,
                keyId,
                nonce ?? string.Empty,
                method.ToUpperInvariant() + " " + pathAndQuery,
                status.ToString(CultureInfo.InvariantCulture),
                timestamp,
                Sha256Hex(body ?? new byte[0]),
            };
            return Encoding.UTF8.GetBytes(string.Join("\n", lines));
        }

        public static string Sha256Hex(byte[] bytes)
        {
            using (var sha = SHA256.Create()) return Hex(sha.ComputeHash(bytes));
        }

        /// <summary>Anahtar kimliği: açık anahtarın SHA-256 özetinin ilk 8 baytı, küçük harf onaltılık.</summary>
        public static string KeyId(byte[] publicKey)
        {
            using (var sha = SHA256.Create()) return Hex(sha.ComputeHash(publicKey).Take(8).ToArray());
        }

        /// <summary>En az 16 kriptografik rastgele bayt, standart base64 (sözleşme 3.7.2).</summary>
        public static string NewNonce()
        {
            var bytes = new byte[NonceBytes];
            using (var random = RandomNumberGenerator.Create()) random.GetBytes(bytes);
            return Convert.ToBase64String(bytes);
        }

        /// <summary>Standart base64 çözümü; geçersiz girdide <c>null</c>.</summary>
        public static byte[] DecodeBase64(string value)
        {
            if (string.IsNullOrWhiteSpace(value)) return null;
            try
            {
                return Convert.FromBase64String(value.Trim());
            }
            catch (FormatException)
            {
                return null;
            }
        }

        /// <summary>
        /// İletiye giren yol ve sorgu: tam istek adresinden şema ve sunucu çıkarılır (temel adresin yol öneki dahil,
        /// sunucunun gördüğü biçim); <c>#</c> parçası girmez. Yol yüzde kodlu biçimiyle aynen kalır.
        /// </summary>
        public static string PathAndQuery(string url)
        {
            var schemeEnd = url.IndexOf("://", StringComparison.Ordinal);
            var hostStart = schemeEnd < 0 ? 0 : schemeEnd + 3;
            var pathStart = url.IndexOf('/', hostStart);
            var result = pathStart < 0 ? "/" : url.Substring(pathStart);
            var fragment = result.IndexOf('#');
            return fragment < 0 ? result : result.Substring(0, fragment);
        }

        /// <summary>
        /// <c>GET /sdk/v1/keys</c> gövdesini çözer. Algoritması Ed25519 olmayan, 32 bayt olmayan ya da <c>keyId</c>
        /// değeri yeniden hesaplanan değerle eşleşmeyen anahtarlar atılır.
        /// </summary>
        public static List<SigningKey> ParseKeys(string body)
        {
            var result = new List<SigningKey>();
            IDictionary<string, object> root;
            try
            {
                root = Json.Parse(body ?? string.Empty) as IDictionary<string, object>;
            }
            catch (FormatException)
            {
                MonaryoLog.Warning("İmza anahtarları yanıtı çözülemedi.");
                return result;
            }
            if (root == null || !root.TryGetValue("keys", out var rawKeys) || !(rawKeys is IList<object> keys)) return result;
            foreach (var item in keys.OfType<IDictionary<string, object>>())
            {
                var keyId = JsonValues.OptionalString(item, "keyId");
                var raw = DecodeBase64(JsonValues.OptionalString(item, "publicKey"));
                if (JsonValues.OptionalString(item, "algorithm") != "Ed25519" || keyId == null || raw == null || raw.Length != PublicKeyLength)
                    continue;
                if (KeyId(raw) != keyId)
                {
                    MonaryoLog.Warning($"İmza anahtarı atıldı: keyId ({keyId}) açık anahtarla eşleşmiyor.");
                    continue;
                }
                result.Add(new SigningKey(keyId, raw));
            }
            return result;
        }

        private static string Hex(byte[] bytes)
        {
            var builder = new StringBuilder(bytes.Length * 2);
            foreach (var value in bytes) builder.Append(value.ToString("x2", CultureInfo.InvariantCulture));
            return builder.ToString();
        }
    }

    /// <summary><c>keyId → açık anahtar</c> kalıcı önbelleği (TOFU, sözleşme 3.7.1). Anahtarlar uygulama düzeyindedir; çıkışta silinmez.</summary>
    internal sealed class SigningKeyStore
    {
        internal const string StorageKey = "monaryo.signingKeys";
        private readonly IKeyValueStore _store;

        public SigningKeyStore(IKeyValueStore store)
        {
            _store = store;
        }

        public Dictionary<string, byte[]> Load()
        {
            var result = new Dictionary<string, byte[]>();
            var json = _store.Get(StorageKey);
            if (json == null) return result;
            try
            {
                if (!(Json.Parse(json) is IDictionary<string, object> root)) throw new FormatException("nesne değil");
                foreach (var pair in root)
                {
                    var raw = ResponseSignature.DecodeBase64(pair.Value as string);
                    // Kayıt bozulmuş ya da değiştirilmişse anahtar kullanılmaz.
                    if (raw != null && raw.Length == ResponseSignature.PublicKeyLength && ResponseSignature.KeyId(raw) == pair.Key)
                        result[pair.Key] = raw;
                }
            }
            catch (FormatException)
            {
                MonaryoLog.Warning("Bozuk imza anahtarı önbelleği silindi.");
                _store.Remove(StorageKey);
            }
            return result;
        }

        public void Save(IEnumerable<SigningKey> keys)
        {
            var root = new Dictionary<string, object>();
            foreach (var key in keys) root[key.KeyId] = Convert.ToBase64String(key.PublicKey);
            _store.Set(StorageKey, Json.Serialize(root));
        }
    }

    /// <summary>
    /// Yanıt imzası doğrulaması (sözleşme 3.7.3). Gömülü anahtar verilmişse yalnız onlar kullanılır. Verilmemişse
    /// kalıcı önbellekteki anahtarlar kullanılır; yanıttaki <c>keyId</c> bilinmiyorsa <c>/sdk/v1/keys</c> yeniden
    /// okunur (aynı <c>keyId</c> için en çok dakikada bir; döngü yok).
    /// </summary>
    internal sealed class ResponseVerifier
    {
        private static readonly TimeSpan KeyRefreshInterval = TimeSpan.FromMinutes(1);

        private readonly Dictionary<string, byte[]> _embeddedKeys;
        private readonly SigningKeyStore _keyStore;
        private readonly Func<Task<IList<SigningKey>>> _fetchKeys;
        private readonly Func<DateTime> _clock;
        private readonly Dictionary<string, DateTime> _lastFetchByKeyId = new Dictionary<string, DateTime>();

        /// <param name="mode">Doğrulama kipi.</param>
        /// <param name="embeddedKeys">Doğrulanmış (32 bayt, standart base64) gömülü açık anahtarlar.</param>
        /// <param name="store">Anahtar önbelleğinin kalıcı deposu.</param>
        /// <param name="fetchKeys"><c>GET /sdk/v1/keys</c>; ağ ya da sunucu hatasında <c>null</c> döndürür.</param>
        /// <param name="clock">UTC saat.</param>
        public ResponseVerifier(
            EntitlementVerificationMode mode,
            IEnumerable<string> embeddedKeys,
            IKeyValueStore store,
            Func<Task<IList<SigningKey>>> fetchKeys,
            Func<DateTime> clock)
        {
            Mode = mode;
            _embeddedKeys = new Dictionary<string, byte[]>();
            foreach (var encoded in embeddedKeys ?? Enumerable.Empty<string>())
            {
                var raw = ResponseSignature.DecodeBase64(encoded);
                if (raw != null && raw.Length == ResponseSignature.PublicKeyLength) _embeddedKeys[ResponseSignature.KeyId(raw)] = raw;
            }
            _keyStore = new SigningKeyStore(store);
            _fetchKeys = fetchKeys;
            _clock = clock;
        }

        public EntitlementVerificationMode Mode { get; }

        /// <summary>İsteğe nonce eklenmeli mi: <c>Disabled</c> dışında <c>/sdk/v1/keys</c> hariç tüm <c>/sdk/v1</c> istekleri.</summary>
        public bool ShouldSign(string endpointPath)
        {
            return Mode != EntitlementVerificationMode.Disabled &&
                   endpointPath.StartsWith("/sdk/v1/", StringComparison.Ordinal) &&
                   !endpointPath.StartsWith(ResponseSignature.KeysPath, StringComparison.Ordinal);
        }

        /// <summary>Yanıtı doğrular.</summary>
        /// <param name="method">HTTP yöntemi.</param>
        /// <param name="pathAndQuery">İstek yolu ve ham sorgu, SDK'nın gönderdiği biçimde (temel adres ve <c>#</c> hariç).</param>
        /// <param name="nonce">Bu istek için üretilen nonce; gönderilmediyse <c>null</c>.</param>
        /// <param name="response">Son (yeniden denemelerden sonraki) yanıt.</param>
        public async Task<VerificationResult> VerifyAsync(string method, string pathAndQuery, string nonce, HttpResponseData response)
        {
            if (Mode == EntitlementVerificationMode.Disabled) return VerificationResult.NotRequested;
            var signature = ResponseSignature.DecodeBase64(response.Header(ResponseSignature.HeaderSignature));
            var keyId = response.Header(ResponseSignature.HeaderKeyId)?.Trim();
            var timestamp = response.Header(ResponseSignature.HeaderTimestamp)?.Trim();
            if (signature == null || string.IsNullOrEmpty(keyId) || string.IsNullOrEmpty(timestamp))
                return Failed($"imza başlıkları eksik ({method} {pathAndQuery})");
            if (!long.TryParse(timestamp, NumberStyles.None, CultureInfo.InvariantCulture, out var signedAtMillis))
                return Failed("geçersiz imza zamanı");
            var nowMillis = (long)(_clock().ToUniversalTime() - UnixEpoch).TotalMilliseconds;
            if (Math.Abs(nowMillis - signedAtMillis) > (long)ResponseSignature.MaxClockSkew.TotalMilliseconds)
                return Failed("imza zamanı cihaz saatinden 5 dakikadan fazla sapıyor");
            var publicKey = await ResolveKeyAsync(keyId);
            if (publicKey == null) return Failed($"imza anahtarı bulunamadı ({keyId})");
            var message = ResponseSignature.Message(keyId, nonce, method, pathAndQuery, response.Status, timestamp, response.BodyBytes);
            return Ed25519.Verify(publicKey, message, signature) ? VerificationResult.Verified : Failed($"imza geçersiz ({method} {pathAndQuery})");
        }

        private static readonly DateTime UnixEpoch = new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc);

        private async Task<byte[]> ResolveKeyAsync(string keyId)
        {
            if (_embeddedKeys.Count > 0) return _embeddedKeys.TryGetValue(keyId, out var embedded) ? embedded : null;
            var cached = _keyStore.Load();
            if (cached.TryGetValue(keyId, out var known)) return known;

            var now = _clock();
            lock (_lastFetchByKeyId)
            {
                if (_lastFetchByKeyId.TryGetValue(keyId, out var last) && now - last < KeyRefreshInterval) return null;
                _lastFetchByKeyId[keyId] = now;
            }
            var fetched = await _fetchKeys();
            if (fetched == null || fetched.Count == 0) return null;
            _keyStore.Save(fetched);
            return fetched.FirstOrDefault(key => key.KeyId == keyId)?.PublicKey;
        }

        private VerificationResult Failed(string reason)
        {
            MonaryoLog.Warning("Yanıt imzası doğrulanamadı: " + reason + ".");
            return VerificationResult.Failed;
        }
    }
}
