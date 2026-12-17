package com.monaryo.kmp.internal

import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject
import com.monaryo.MonaryoException as NativeMonaryoException

/** Ortak koda dönecek hatanın bileşenleri; kodlar `MonaryoErrorCode.normalize` ile tek tip kodlara çevrilir. */
internal data class BridgeFailure(
    val code: String,
    override val message: String,
    val status: Int? = null,
    val traceId: String? = null,
    val fields: Map<String, String> = emptyMap(),
    /** Mağaza kaynaklı hatanın platformdan bağımsız nedeni (sözleşme 7.5); mağaza dışı hatalarda `null`. */
    val failureReason: String? = null,
    /** Mağazanın ham hata kodu (ör. `SERVICE_UNAVAILABLE(2)`); bilinmiyorsa `null`. */
    val storeCode: String? = null,
) : Exception(message) {
    /** `{ code, message, status, traceId, fields, failureReason, storeCode }` yükü. */
    fun toJson(): JsonObject = buildJsonObject {
        put("code", code)
        put("message", message)
        status?.let { put("status", it) }
        traceId?.let { put("traceId", it) }
        if (fields.isNotEmpty()) putJsonObject("fields") { fields.forEach { (key, value) -> put(key, value) } }
        failureReason?.let { put("failureReason", it) }
        storeCode?.let { put("storeCode", it) }
    }
}

internal object BridgeErrors {
    const val NOT_CONFIGURED = "not_configured"
    const val CONFIGURATION_ERROR = "configuration_error"
    const val UNKNOWN_ERROR = "unknown_error"
    const val PRESENTATION_UNAVAILABLE = "presentation_unavailable"
    const val VALIDATION_FAILED = "validation_failed"
    const val UNSUPPORTED_PLATFORM = "unsupported_platform"

    fun describe(error: Throwable): BridgeFailure = when (error) {
        is BridgeFailure -> error
        is NativeMonaryoException -> BridgeFailure(
            code = error.code,
            message = error.message ?: error.code,
            status = error.status,
            traceId = error.traceId,
            fields = error.fields,
            // `code` değişmez; mağaza hatalarının ayrımı bu iki alandadır.
            failureReason = error.failureReason,
            storeCode = error.storeCode,
        )
        // Yerel `Monaryo.configure` geçersiz baseUrl ya da imza anahtarı için IllegalArgumentException fırlatır.
        is IllegalArgumentException -> BridgeFailure(CONFIGURATION_ERROR, error.message ?: CONFIGURATION_ERROR)
        else -> BridgeFailure(UNKNOWN_ERROR, error.message ?: UNKNOWN_ERROR)
    }
}
