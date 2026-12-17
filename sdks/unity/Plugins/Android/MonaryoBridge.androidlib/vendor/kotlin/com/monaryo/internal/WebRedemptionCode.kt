package com.monaryo.internal

import com.monaryo.MonaryoException

/** Web satın almasının kullanma kodu (sözleşme 3.16); biçimini sunucu doğrular. */
internal object WebRedemptionCode {
    private val PARAMETER = Regex("[?&#]monaryo_code=([^&#]*)")

    /** Elle yazılan kodu olduğu gibi, uygulamayı açan adresten `monaryo_code` değerini alır. */
    fun parse(value: String): String {
        val text = value.trim()
        val code = PARAMETER.find(text)?.groupValues?.get(1) ?: if ("://" in text) "" else text
        if (code.isEmpty()) {
            throw MonaryoException(
                code = MonaryoException.VALIDATION_FAILED,
                message = "Kullanma kodu bulunamadı.",
                fields = mapOf("code" to "required"),
            )
        }
        return code
    }
}
