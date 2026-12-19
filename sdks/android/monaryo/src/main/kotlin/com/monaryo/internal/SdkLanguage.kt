package com.monaryo.internal

import java.util.Locale

/** SDK'nın yerleşik metinlerinin dilleri ve cihaz dilinin bu dillere indirgenmesi. */
internal object SdkLanguage {
    const val FALLBACK = "en"

    val SUPPORTED: Set<String> = CustomerCenterTranslations.LANGUAGES + setOf("tr", "en")

    /** Eski ya da yakın dil kodları; `Locale.language` eski Java sürümlerinde `iw` ve `in` verir. */
    private val ALIASES = mapOf("iw" to "he", "in" to "id", "no" to "nb", "nn" to "nb", "mo" to "ro")

    /** Dil kodunun (bölge eki olmadan) SDK'daki karşılığı; desteklenmiyorsa `null`. */
    fun match(code: String): String? {
        val language = code.lowercase(Locale.ROOT)
        return (ALIASES[language] ?: language).takeIf { it in SUPPORTED }
    }
}
