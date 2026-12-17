package com.monaryo.internal

import com.monaryo.MonaryoException

/** Cüzdan isteklerini istemci tarafında sözleşme bölüm 3.10'a göre doğrular. */
internal object WalletValidator {
    const val MAX_AMOUNT: Long = 1_000_000_000
    const val MAX_PAGE_SIZE: Int = 200

    // Başlık değeri olarak taşınabilen anahtar: 1–200 yazdırılabilir ASCII, uçlarda boşluk yok.
    private val IDEMPOTENCY_KEY_PATTERN = Regex("""[\x21-\x7E](?:[\x20-\x7E]{0,198}[\x21-\x7E])?""")

    fun validateSpend(currency: String, amount: Long, idempotencyKey: String) {
        val fields = LinkedHashMap<String, String>()
        if (currency.isBlank()) fields["currency"] = "invalid"
        if (amount !in 1..MAX_AMOUNT) fields["amount"] = "invalid"
        if (!IDEMPOTENCY_KEY_PATTERN.matches(idempotencyKey)) fields["Idempotency-Key"] = "invalid"
        throwIfInvalid(fields)
    }

    fun validatePage(currency: String?, limit: Int?, cursor: String?) {
        val fields = LinkedHashMap<String, String>()
        if (currency != null && currency.isBlank()) fields["currency"] = "invalid"
        if (limit != null && limit !in 1..MAX_PAGE_SIZE) fields["limit"] = "invalid"
        if (cursor != null && cursor.isEmpty()) fields["cursor"] = "invalid"
        throwIfInvalid(fields)
    }

    private fun throwIfInvalid(fields: Map<String, String>) {
        if (fields.isEmpty()) return
        throw MonaryoException(
            code = MonaryoException.VALIDATION_FAILED,
            message = "Geçersiz cüzdan isteği: ${fields.keys.joinToString(", ")}",
            fields = fields,
        )
    }
}
