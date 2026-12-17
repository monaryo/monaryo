package com.monaryo

/**
 * Google Play'de abonelik planı değişiminde eski dönemin kalan değerinin nasıl ele alınacağı
 * ([Monaryo.changeSubscription]).
 */
public enum class SubscriptionReplacementMode(
    /** Köprü kütüphanelerinde (React Native, Capacitor, Unity, KMP) kullanılan metin karşılığı. */
    public val value: String,
) {
    /**
     * Play'in önerisine göre SDK seçer (varsayılan): birim zamandaki fiyat artıyorsa [CHARGE_PRORATED_PRICE], düşüyorsa
     * [DEFERRED], karşılaştırılamıyorsa Play'in varsayılanı [WITH_TIME_PRORATION]; ön ödemeli plana geçişte
     * [CHARGE_FULL_PRICE]. Aynı aboneliğin temel planları arasındaki geçişte Play Console'da seçilen mod uygulanır.
     */
    AUTOMATIC("automatic"),

    /** Hemen geçer; kalan değer yeni planın süresine eklenir, yeni fiyat sonraki yenilemede alınır. */
    WITH_TIME_PRORATION("with_time_proration"),

    /** Hemen geçer; aradaki fark alınır, yenileme tarihi değişmez. Yalnız birim zamandaki fiyat artıyorsa geçerlidir. */
    CHARGE_PRORATED_PRICE("charge_prorated_price"),

    /** Hemen geçer; yeni fiyat sonraki yenilemede alınır. Süren ücretsiz denemeyi korur. */
    WITHOUT_PRORATION("without_proration"),

    /** Hemen geçer ve yeni planın tam fiyatı alınır; kalan değer yeni dönemin süresine eklenir. */
    CHARGE_FULL_PRICE("charge_full_price"),

    /** Eski plan dönem sonuna dek sürer, yeni plan yenilemede başlar. O ana dek haklar eski plandan gelir. */
    DEFERRED("deferred");

    public companion object {
        /**
         * Metin karşılığını moda çevirir; `null` ise [AUTOMATIC].
         *
         * @throws MonaryoException tanınmayan değerde `validation_failed`.
         */
        @JvmStatic
        public fun fromValue(value: String?): SubscriptionReplacementMode =
            if (value == null) {
                AUTOMATIC
            } else {
                entries.firstOrNull { it.value == value } ?: throw MonaryoException(
                    MonaryoException.VALIDATION_FAILED,
                    "Tanınmayan replacementMode: $value",
                    fields = mapOf("replacementMode" to "invalid_value"),
                )
            }
    }
}
