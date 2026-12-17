package com.monaryo.internal

import com.monaryo.MonaryoException
import com.monaryo.SubscriberAttributeKeys

/** Öznitelikleri istemci tarafında sözleşme bölüm 3.5'e göre doğrular. */
internal object AttributeValidator {
    const val MAX_VALUE_LENGTH: Int = 500
    const val MAX_ATTRIBUTES_PER_REQUEST: Int = 50
    private val CUSTOM_KEY_PATTERN = Regex("^[A-Za-z][A-Za-z0-9_.-]{0,39}$")

    /**
     * Rezerve olmayan `$` anahtarları (`$ip` dahil) ve desen dışı özel anahtarlar reddedilir; değer en çok
     * 500 karakter (Unicode kod noktası), tek çağrıda en çok 50 anahtar.
     *
     * @throws MonaryoException `validation_failed`; [MonaryoException.fields] hatalı anahtarları içerir.
     */
    fun validate(attributes: Map<String, String?>) {
        if (attributes.isEmpty()) throw invalid(mapOf("attributes" to "required"))
        if (attributes.size > MAX_ATTRIBUTES_PER_REQUEST) throw invalid(mapOf("attributes" to "too_many"))
        val fields = LinkedHashMap<String, String>()
        for ((key, value) in attributes) {
            when {
                key.startsWith("$") && key !in SubscriberAttributeKeys.RESERVED -> fields[key] = "unknown_reserved_key"
                !key.startsWith("$") && !CUSTOM_KEY_PATTERN.matches(key) -> fields[key] = "invalid_key"
                value != null && value.codePointCount(0, value.length) > MAX_VALUE_LENGTH -> fields[key] = "too_long"
            }
        }
        if (fields.isNotEmpty()) throw invalid(fields)
    }

    private fun invalid(fields: Map<String, String>) = MonaryoException(
        code = MonaryoException.VALIDATION_FAILED,
        message = "Geçersiz öznitelik: ${fields.keys.joinToString(", ")}",
        fields = fields,
    )
}
