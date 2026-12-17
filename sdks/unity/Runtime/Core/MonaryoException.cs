using System;
using System.Collections.Generic;

namespace MonaryoSdk
{
    /// <summary>SDK'nın fırlattığı tek hata tipi. <see cref="Code"/> <see cref="MonaryoErrorCode"/> değerlerinden biridir.</summary>
    public sealed class MonaryoException : Exception
    {
        private static readonly IReadOnlyDictionary<string, string> NoFields = new Dictionary<string, string>();

        public MonaryoException(
            string code,
            string message,
            int? status = null,
            string traceId = null,
            string detail = null,
            IReadOnlyDictionary<string, string> fields = null,
            string nativeCode = null,
            Exception innerException = null)
            : base(message, innerException)
        {
            Code = code ?? MonaryoErrorCode.UnknownError;
            Status = status;
            TraceId = traceId;
            Detail = detail;
            Fields = fields ?? NoFields;
            NativeCode = nativeCode;
        }

        /// <summary>Tek tip hata kodu (<see cref="MonaryoErrorCode"/>).</summary>
        public string Code { get; }

        /// <summary>HTTP durum kodu; yalnız sunucu hatalarında doludur.</summary>
        public int? Status { get; }

        /// <summary>Sunucunun <c>trace_id</c> değeri; destek taleplerinde paylaşılabilir.</summary>
        public string TraceId { get; }

        /// <summary>Sunucu hata gövdesindeki <c>detail</c>.</summary>
        public string Detail { get; }

        /// <summary><c>validation_failed</c> ve <c>buyer_required</c> hatalarında alan bazlı açıklamalar.</summary>
        public IReadOnlyDictionary<string, string> Fields { get; }

        /// <summary>Yerel katmanın eşlemeden önceki ham kodu; hata ayıklama içindir.</summary>
        public string NativeCode { get; }

        /// <summary>
        /// Mağaza kaynaklı satın alma hatasının tek tip nedeni (<see cref="PurchaseFailureReason"/>, sözleşme 7.5); bütün
        /// platformlarda aynıdır. Mağaza hatası değilse <c>null</c>. <see cref="Code"/> değerini değiştirmez.
        /// </summary>
        public string FailureReason { get; internal set; }

        /// <summary>
        /// Mağazanın ham hata kodu (ör. <c>SERVICE_UNAVAILABLE(2)</c>, <c>StoreKitError.networkError</c>); destek ve hata
        /// ayıklama içindir, kullanıcıya gösterilmez. Yoksa <c>null</c>.
        /// </summary>
        public string StoreCode { get; internal set; }

        /// <summary>
        /// Başarısız <see cref="Monaryo.SpendCurrencyAsync"/> çağrısının ya da açılamayan web ödeme oturumunun
        /// <c>Idempotency-Key</c> değeri; diğer hatalarda <c>null</c>. Web ödemesinde SDK anahtarı kendisi saklar ve sonraki
        /// denemede yeniden kullanır. Harcamada sonuç belirsizse (<see cref="IsRetryable"/> ya da <c>unexpected_response</c>) harcamayı aynı girdi ve bu
        /// anahtarla, kimlik değişmeden yineleyin; sunucu en çok bir kez uygular.
        /// </summary>
        public string IdempotencyKey { get; internal set; }

        /// <summary>Kullanıcı satın alma akışını iptal etti mi? Genellikle kullanıcıya hata gösterilmez.</summary>
        public bool UserCancelled => Code == MonaryoErrorCode.PurchaseCancelled;

        /// <summary>Aynı işlem daha sonra yeniden denenebilir mi (ağ, hız sınırı, geçici mağaza sorunu)?</summary>
        public bool IsRetryable =>
            Code == MonaryoErrorCode.NetworkError ||
            Code == MonaryoErrorCode.RateLimited ||
            Code == MonaryoErrorCode.StoreUnavailable ||
            (Status.HasValue && Status.Value >= 500);

        public override string ToString()
        {
            var trace = TraceId != null ? $" [trace_id: {TraceId}]" : string.Empty;
            return $"MonaryoException({Code}{(Status.HasValue ? ", " + Status.Value : string.Empty)}): {Message}{trace}";
        }

        /// <summary>
        /// Köprünün hata yükünü (<c>{ code, message, status, traceId, detail, fields, failureReason, storeCode }</c>) tek tip
        /// hataya çevirir.
        /// </summary>
        internal static MonaryoException FromPayload(IDictionary<string, object> payload)
        {
            var nativeCode = JsonValues.OptionalString(payload, "code");
            var status = JsonValues.OptionalInt(payload, "status");
            var code = MonaryoErrorCode.Normalize(nativeCode, status);
            var message = JsonValues.OptionalString(payload, "message") ?? $"Monaryo: {code}";
            var fields = new Dictionary<string, string>();
            if (payload.TryGetValue("fields", out var rawFields) && rawFields is IDictionary<string, object> map)
            {
                foreach (var pair in map)
                {
                    if (pair.Value is string text) fields[pair.Key] = text;
                }
            }
            return new MonaryoException(
                code,
                message,
                status,
                JsonValues.OptionalString(payload, "traceId"),
                JsonValues.OptionalString(payload, "detail"),
                fields,
                nativeCode)
            {
                FailureReason = NullIfEmpty(JsonValues.OptionalString(payload, "failureReason")),
                StoreCode = NullIfEmpty(JsonValues.OptionalString(payload, "storeCode")),
            };
        }

        private static string NullIfEmpty(string value)
        {
            return string.IsNullOrEmpty(value) ? null : value;
        }
    }
}
