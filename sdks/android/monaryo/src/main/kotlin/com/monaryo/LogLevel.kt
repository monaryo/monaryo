package com.monaryo

/** SDK günlük düzeyi ([Monaryo.logLevel]). Her düzey kendinden önemli olanları da yazar. */
public enum class LogLevel(
    /** Köprü kütüphanelerinin kullandığı adı. */
    public val value: String,
) {
    /** Hiçbir şey yazılmaz. */
    NONE("none"),

    /** Yalnız kalıcı hatalar (örn. sunucunun reddettiği satın alma). */
    ERROR("error"),

    /** Hatalar ve geçici sorunlar; varsayılan. */
    WARN("warn"),

    /** Ek olarak yapılandırma ve arka plan eşitlemesi bilgileri. */
    INFO("info"),

    /** Ek olarak yeniden deneme ve önbellek ayrıntıları. */
    DEBUG("debug");

    public companion object {
        /** [value] değerinden düzeyi bulur (büyük/küçük harf ayrımı yapmaz); tanınmıyorsa `null`. */
        @JvmStatic
        public fun fromValue(value: String?): LogLevel? = entries.firstOrNull { it.value.equals(value?.trim(), ignoreCase = true) }
    }
}
