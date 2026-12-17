using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;

namespace MonaryoSdk
{
    /// <summary>
    /// Satın alma denemesi olayları (sözleşme 3.6.1). Yalnız yönetilen C# istemcisi (Editor, masaüstü, WebGL) kullanır:
    /// Test Store ve web ödemesi satın almalarını bu istemci kendi koduyla yapar. iOS ve Android oyuncularında olayları
    /// yerel SDK gönderir; köprü ayrıca olay üretmez (aksi halde her deneme iki kez sayılırdı).
    /// </summary>
    internal static class PurchaseAttemptEvents
    {
        public const string PurchaseCompleted = "purchase_completed";
        public const string PurchaseCancelled = "purchase_cancelled";
        public const string PurchasePending = "purchase_pending";
        public const string PurchaseFailed = "purchase_failed";
        public const string RestoreCompleted = "restore_completed";
        public const string RestoreFailed = "restore_failed";

        /// <summary>Test Store satın almalarının <c>store</c> değeri.</summary>
        public const string TestStore = "test";

        private const int MaxProductIdLength = 255;
        private const int MaxLocaleLength = 35;

        private static readonly HashSet<string> Stores = new HashSet<string>
        {
            "apple", "google", "amazon", "stripe", "paddle", "iyzico", TestStore,
        };

        /// <summary>Deneme başlamadan dönen yerel ön koşul hataları; deneme sayılmaz ve olay üretmez.</summary>
        private static readonly HashSet<string> Preconditions = new HashSet<string>
        {
            MonaryoErrorCode.PurchaseInProgress, MonaryoErrorCode.ValidationFailed, MonaryoErrorCode.ConfigurationError,
            MonaryoErrorCode.StoreNotAvailable, MonaryoErrorCode.InvalidAppUserId, MonaryoErrorCode.NotConfigured,
        };

        /// <summary>Sunucunun kabul ettiği mağaza mı? Bilinmeyen sağlayıcının olayı reddedileceğinden gönderilmez.</summary>
        public static bool IsStore(string value)
        {
            return value != null && Stores.Contains(value);
        }

        /// <summary><c>errorCode</c> biçimi: <c>^[a-z][a-z0-9_]{1,47}$</c>.</summary>
        public static bool IsErrorCode(string value)
        {
            if (value == null || value.Length < 2 || value.Length > 48 || value[0] < 'a' || value[0] > 'z') return false;
            return value.All(c => (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_');
        }

        /// <summary>Ham mağaza kodu olaya yazılabilir biçimdeyse (en çok 80 yazdırılabilir ASCII) kendisi, değilse <c>null</c>. Kod kısaltılmaz.</summary>
        public static string StoreCodeOrNull(string value)
        {
            if (string.IsNullOrEmpty(value) || value.Length > 80 || value[0] == ' ') return null;
            return value.All(c => c >= 0x20 && c <= 0x7e) ? value : null;
        }

        /// <summary>Yerel ayar etiketi BCP 47 biçimindeyse kendisi, değilse <c>null</c> (geçersiz etiket olayın tamamını reddettirirdi).</summary>
        public static string LocaleOrNull(string value)
        {
            if (string.IsNullOrEmpty(value) || value.Length > MaxLocaleLength) return null;
            var parts = value.Split('-');
            if (parts[0].Length < 2 || parts[0].Length > 8 || !parts[0].All(IsAsciiLetter)) return null;
            return parts.Skip(1).All(part => part.Length >= 1 && part.Length <= 8 && part.All(c => IsAsciiLetter(c) || (c >= '0' && c <= '9')))
                ? value
                : null;
        }

        private static bool IsAsciiLetter(char c)
        {
            return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
        }

        /// <summary>Satın alma hatasının bildirilecek sonucu; deneme başlamadan dönen ön koşul hatasında <c>null</c>.</summary>
        public static string PurchaseOutcomeOf(MonaryoException error)
        {
            if (error.FailureReason == PurchaseFailureReason.Cancelled || error.Code == MonaryoErrorCode.PurchaseCancelled) return PurchaseCancelled;
            if (error.FailureReason == PurchaseFailureReason.Pending || error.Code == MonaryoErrorCode.PaymentPending) return PurchasePending;
            if (error.FailureReason == null && !error.Status.HasValue && Preconditions.Contains(error.Code)) return null;
            return PurchaseFailed;
        }

        /// <summary>
        /// <c>*_failed</c> olayının <c>errorCode</c> değeri: mağaza nedeni (7.5), Monaryo'nun reddinde sunucunun kendi kodu,
        /// Monaryo'ya ulaşılamadıysa <c>network_error</c>; hiçbiri yazılamıyorsa <c>store_problem</c>.
        /// </summary>
        public static string ErrorCodeOf(MonaryoException error)
        {
            if (error == null) return PurchaseFailureReason.StoreProblem;
            if (IsErrorCode(error.FailureReason)) return error.FailureReason;
            // Sunucu yanıtında ham kod korunur (ör. tek tip koda eşlenmeden önceki `store_verification_failed`).
            var code = error.Status.HasValue && IsErrorCode(error.NativeCode) ? error.NativeCode : error.Code;
            return code != MonaryoErrorCode.StoreError && IsErrorCode(code) ? code : PurchaseFailureReason.StoreProblem;
        }

        /// <summary>
        /// Olay yükünü kurar; olay gönderilemeyecekse (bilinmeyen mağaza, eksik kullanıcı ya da ürün) <c>null</c> döner.
        /// Boş alanlar yüke hiç yazılmaz: sunucu <c>null</c> ve bilinmeyen alanı reddeder.
        /// </summary>
        public static Dictionary<string, object> Create(string type, string appUserId, DateTime occurredAt, string store, string productId,
            string offeringId, string packageId, string locale, MonaryoException error)
        {
            var restore = type == RestoreCompleted || type == RestoreFailed;
            if (!IsStore(store) || string.IsNullOrEmpty(appUserId)) return null;
            if (!restore && (string.IsNullOrEmpty(productId) || productId.Length > MaxProductIdLength)) return null;
            var payload = new Dictionary<string, object>
            {
                { "id", Guid.NewGuid().ToString("D", CultureInfo.InvariantCulture) },
                { "type", type },
                { "appUserId", appUserId },
                { "occurredAt", occurredAt.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", CultureInfo.InvariantCulture) },
                { "store", store },
            };
            if (!restore) payload["productId"] = productId;
            if (type == PurchaseFailed || type == RestoreFailed)
            {
                payload["errorCode"] = ErrorCodeOf(error);
                var storeCode = StoreCodeOrNull(error?.StoreCode);
                if (storeCode != null) payload["storeCode"] = storeCode;
            }
            if (!string.IsNullOrEmpty(offeringId)) payload["offeringId"] = offeringId;
            if (!string.IsNullOrEmpty(packageId)) payload["packageId"] = packageId;
            var validLocale = LocaleOrNull(locale);
            if (validLocale != null) payload["locale"] = validLocale;
            return payload;
        }
    }

    /// <summary>
    /// Olayların kalıcı kuyruğu (sözleşme 3.6): en çok 100 olay tutar, dolunca en eskisini atar. Olaylar gönderilene dek
    /// aynı <c>id</c> ile saklanır; sunucu aynı kimliği ikinci kez yazmaz.
    /// </summary>
    internal sealed class PurchaseAttemptEventQueue
    {
        internal const string StoreKey = "monaryo.events";
        public const int MaxEvents = 100;
        public const int MaxEventsPerRequest = 50;

        /// <summary>Sunucu 30 günden eski olayı reddeder; sınıra yakın olanlar gönderilmeden düşürülür.</summary>
        private static readonly TimeSpan MaxAge = TimeSpan.FromDays(30) - TimeSpan.FromHours(1);

        private readonly IKeyValueStore _store;

        public PurchaseAttemptEventQueue(IKeyValueStore store)
        {
            _store = store;
        }

        /// <summary>Kuyruktaki olaylar, eskiden yeniye.</summary>
        public List<IDictionary<string, object>> Load()
        {
            var raw = _store.Get(StoreKey);
            if (raw == null) return new List<IDictionary<string, object>>();
            try
            {
                if (Json.Parse(raw) is IEnumerable<object> list)
                {
                    return list.OfType<IDictionary<string, object>>()
                        .Where(item => !string.IsNullOrEmpty(JsonValues.OptionalString(item, "id")))
                        .ToList();
                }
            }
            catch (FormatException)
            {
                // Bozuk kayıt aşağıda silinir; olaylar yeniden üretilemez ama kuyruk çalışmayı sürdürür.
            }
            _store.Remove(StoreKey);
            return new List<IDictionary<string, object>>();
        }

        public void Append(IDictionary<string, object> payload)
        {
            var id = JsonValues.OptionalString(payload, "id");
            var queue = Load();
            if (queue.Any(item => JsonValues.OptionalString(item, "id") == id)) return;
            queue.Add(payload);
            if (queue.Count > MaxEvents) queue.RemoveRange(0, queue.Count - MaxEvents);
            Save(queue);
        }

        public void Remove(ICollection<string> ids)
        {
            var queue = Load();
            if (queue.RemoveAll(item => ids.Contains(JsonValues.OptionalString(item, "id"))) > 0) Save(queue);
        }

        /// <summary>Sunucunun artık kabul etmeyeceği kadar eski (ya da zamanı okunamayan) olayları siler; silinen sayıyı döndürür.</summary>
        public int RemoveExpired(DateTime now)
        {
            var queue = Load();
            var removed = queue.RemoveAll(item =>
                !DateTime.TryParse(JsonValues.OptionalString(item, "occurredAt"), CultureInfo.InvariantCulture,
                    DateTimeStyles.AdjustToUniversal | DateTimeStyles.AssumeUniversal, out var occurredAt) ||
                now.ToUniversalTime() - occurredAt > MaxAge);
            if (removed > 0) Save(queue);
            return removed;
        }

        private void Save(List<IDictionary<string, object>> queue)
        {
            if (queue.Count == 0) _store.Remove(StoreKey);
            else _store.Set(StoreKey, Json.Serialize(queue));
        }
    }
}
