package com.monaryo.capacitor

import com.monaryo.MonaryoException

/** JS'e dönecek hatanın bileşenleri; kodlar JS katmanında (`src/errors.ts`) tek tip kodlara çevrilir. */
internal data class BridgeFailure(
    val code: String,
    val message: String,
    val status: Int? = null,
    val traceId: String? = null,
    val fields: Map<String, String> = emptyMap(),
    /** Mağaza kaynaklı hatanın nedeni (sözleşme 7.5); `code` değişmez. */
    val failureReason: String? = null,
    /** Mağazanın ham hata kodu. */
    val storeCode: String? = null,
)

internal object BridgeErrors {
    fun describe(error: Throwable): BridgeFailure = when (error) {
        is MonaryoException -> BridgeFailure(
            code = error.code,
            message = error.message ?: error.code,
            status = error.status,
            traceId = error.traceId,
            fields = error.fields,
            failureReason = error.failureReason,
            storeCode = error.storeCode,
        )
        // `Monaryo.configure` geçersiz baseUrl için IllegalArgumentException fırlatır.
        is IllegalArgumentException -> BridgeFailure(CONFIGURATION_ERROR, error.message ?: CONFIGURATION_ERROR)
        else -> BridgeFailure(UNKNOWN_ERROR, error.message ?: UNKNOWN_ERROR)
    }

    private const val CONFIGURATION_ERROR = "configuration_error"
    private const val UNKNOWN_ERROR = "unknown_error"
}
