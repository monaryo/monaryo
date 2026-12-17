package com.monaryo.kmp

/** SDK'nın fırlattığı tek hata tipi. [code] [MonaryoErrorCode] değerlerinden biridir. */
public class MonaryoException(
    /** Tek tip hata kodu ([MonaryoErrorCode]). */
    public val code: String,
    message: String,
    /** HTTP durum kodu; yalnız sunucu hatalarında doludur. */
    public val status: Int? = null,
    /** Sunucunun `trace_id` değeri; destek taleplerinde paylaşılabilir. */
    public val traceId: String? = null,
    /** Sunucu hata gövdesindeki `detail`. */
    public val detail: String? = null,
    /** `validation_failed` hatasında alan bazlı açıklamalar. */
    public val fields: Map<String, String> = emptyMap(),
    /** Yerel katmanın eşlemeden önceki ham kodu; hata ayıklama içindir. */
    public val nativeCode: String? = null,
    cause: Throwable? = null,
) : Exception(message, cause) {
    /**
     * Başarısız [Monaryo.spendCurrency] çağrısının `Idempotency-Key` değeri; diğer hatalarda `null`. Sonuç belirsizse
     * ([isRetryable] ya da `unexpected_response`) harcamayı aynı girdi ve bu anahtarla, kimlik değişmeden yineleyin;
     * sunucu en çok bir kez uygular.
     */
    public var idempotencyKey: String? = null
        internal set

    /**
     * Mağaza kaynaklı satın alma hatasının platformdan bağımsız nedeni ([PurchaseFailureReason], sözleşme 7.5); mağaza
     * dışı hatalarda `null`. [code] değişmez: aynı [code] birden fazla nedeni kapsayabilir (ör. `store_error`).
     */
    public var failureReason: String? = null
        internal set

    /**
     * Mağazanın ham hata kodu (ör. Play'de `SERVICE_UNAVAILABLE(2)`, StoreKit'te `StoreKitError.networkError`);
     * bilinmiyorsa `null`. Destek taleplerinde paylaşılabilir; kişisel veri ve hata iletisi içermez.
     */
    public var storeCode: String? = null
        internal set

    /** Kullanıcı satın alma akışını iptal etti mi? Genellikle kullanıcıya hata gösterilmez. */
    public val userCancelled: Boolean get() = code == MonaryoErrorCode.PURCHASE_CANCELLED

    /** Aynı işlem daha sonra yeniden denenebilir mi (ağ, hız sınırı, geçici mağaza sorunu)? */
    public val isRetryable: Boolean
        get() = code == MonaryoErrorCode.NETWORK_ERROR ||
            code == MonaryoErrorCode.RATE_LIMITED ||
            code == MonaryoErrorCode.STORE_UNAVAILABLE ||
            (status != null && status >= 500)

    override fun toString(): String {
        val statusPart = status?.let { ", $it" } ?: ""
        val tracePart = traceId?.let { " [trace_id: $it]" } ?: ""
        return "MonaryoException($code$statusPart): $message$tracePart"
    }
}
