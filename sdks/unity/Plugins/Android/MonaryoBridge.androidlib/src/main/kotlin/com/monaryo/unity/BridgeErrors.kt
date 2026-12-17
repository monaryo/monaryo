package com.monaryo.unity

import com.monaryo.MonaryoException
import org.json.JSONObject

/** C# katmanına dönecek hatanın bileşenleri; kodlar `MonaryoErrorCode.Normalize` ile tek tip kodlara çevrilir. */
internal data class BridgeFailure(
    val code: String,
    val message: String,
    val status: Int? = null,
    val traceId: String? = null,
    val fields: Map<String, String> = emptyMap(),
    /** Mağaza kaynaklı hatanın tek tip nedeni (sözleşme 7.5); mağaza hatası değilse `null`. */
    val failureReason: String? = null,
    /** Mağazanın ham hata kodu (örn. `SERVICE_UNAVAILABLE(2)`). */
    val storeCode: String? = null,
) {
    /** `{ code, message, status, traceId, fields, failureReason, storeCode }` yükü; boş alanlar yazılmaz. */
    fun toJson(): JSONObject = JSONObject().apply {
        put("code", code)
        put("message", message)
        status?.let { put("status", it) }
        traceId?.let { put("traceId", it) }
        if (fields.isNotEmpty()) put("fields", JSONObject(fields))
        failureReason?.let { put("failureReason", it) }
        storeCode?.let { put("storeCode", it) }
    }
}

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
