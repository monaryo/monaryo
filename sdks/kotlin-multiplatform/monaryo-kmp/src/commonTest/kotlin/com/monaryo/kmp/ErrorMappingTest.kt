package com.monaryo.kmp

import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class ErrorMappingTest {
    private val bridge = FakeNativeBridge()

    private suspend fun configured() {
        Monaryo.bridgeOverride = { bridge }
        Monaryo.configure(SAMPLE_PUBLIC_KEY)
    }

    @AfterTest
    fun tearDown() = Monaryo.resetForTests()

    @Test
    fun codesAreNormalized() {
        assertEquals("rate_limited", MonaryoErrorCode.normalize("rate_limited"))
        // Swift ve Kotlin SDK'larının farklı adlandırdığı kodlar tek tipe çevrilir.
        assertEquals(MonaryoErrorCode.CONFIGURATION_ERROR, MonaryoErrorCode.normalize("invalid_configuration"))
        assertEquals(MonaryoErrorCode.UNEXPECTED_RESPONSE, MonaryoErrorCode.normalize("decoding_failed"))
        assertEquals(MonaryoErrorCode.PAYWALL_NOT_AVAILABLE, MonaryoErrorCode.normalize("paywall_unavailable"))
        assertEquals(MonaryoErrorCode.PAYMENT_PENDING, MonaryoErrorCode.normalize("purchase_pending"))
        assertEquals(MonaryoErrorCode.UNEXPECTED_RESPONSE, MonaryoErrorCode.normalize("invalid_response"))
        assertEquals(MonaryoErrorCode.STORE_ERROR, MonaryoErrorCode.normalize("store_problem"))
        assertEquals(MonaryoErrorCode.STORE_NOT_AVAILABLE, MonaryoErrorCode.normalize("billing_unavailable"))
        assertEquals(MonaryoErrorCode.NETWORK_ERROR, MonaryoErrorCode.normalize("timeout"))
        // Sözleşmede olmayan sunucu kodu duruma göre genelleştirilir.
        assertEquals(MonaryoErrorCode.RATE_LIMITED, MonaryoErrorCode.normalize("yeni_kod", 429))
        assertEquals(MonaryoErrorCode.UNEXPECTED_RESPONSE, MonaryoErrorCode.normalize("yeni_kod", 418))
        assertEquals(MonaryoErrorCode.UNKNOWN_ERROR, MonaryoErrorCode.normalize("yeni_kod"))
        assertEquals(MonaryoErrorCode.UNKNOWN_ERROR, MonaryoErrorCode.normalize(null))
    }

    @Test
    fun errorPayloadBecomesMonaryoException() = runTest {
        configured()
        bridge.responder = {
            Reply.Failure(
                buildJsonObject {
                    put("code", "validation_failed")
                    put("message", "Doğrulama başarısız")
                    put("status", 422)
                    put("traceId", "trace-123")
                    put("detail", "email geçersiz")
                    putJsonObject("fields") {
                        put("email", "invalid")
                        put("sayi", 3)
                    }
                },
            )
        }
        val error = assertMonaryoError(MonaryoErrorCode.VALIDATION_FAILED) { Monaryo.getCustomerInfo() }
        assertEquals("Doğrulama başarısız", error.message)
        assertEquals(422, error.status)
        assertEquals("trace-123", error.traceId)
        assertEquals("email geçersiz", error.detail)
        assertEquals(mapOf("email" to "invalid"), error.fields)
        assertEquals("validation_failed", error.nativeCode)
        assertFalse(error.isRetryable)
        assertFalse(error.userCancelled)
        assertEquals("MonaryoException(validation_failed, 422): Doğrulama başarısız [trace_id: trace-123]", error.toString())
    }

    @Test
    fun nativeCodesAreMappedAndFlagsDerived() = runTest {
        configured()
        bridge.responder = { FakeNativeBridge.failure("purchase_cancelled", "İptal edildi") }
        assertTrue(assertMonaryoError(MonaryoErrorCode.PURCHASE_CANCELLED) { Monaryo.restorePurchases() }.userCancelled)

        bridge.responder = { FakeNativeBridge.failure("store_problem", "Play hatası") }
        val store = assertMonaryoError(MonaryoErrorCode.STORE_ERROR) { Monaryo.restorePurchases() }
        assertEquals("store_problem", store.nativeCode)

        bridge.responder = { FakeNativeBridge.failure("network_error", "Ağ yok") }
        assertTrue(assertMonaryoError(MonaryoErrorCode.NETWORK_ERROR) { Monaryo.getOfferings() }.isRetryable)

        bridge.responder = { FakeNativeBridge.failure("sunucu_patladi", "Sunucu hatası") { put("status", 503) } }
        val server = assertMonaryoError(MonaryoErrorCode.UNEXPECTED_RESPONSE) { Monaryo.getOfferings() }
        assertTrue(server.isRetryable)
        assertEquals("sunucu_patladi", server.nativeCode)

        bridge.responder = { Reply.Failure(buildJsonObject { }) }
        val empty = assertMonaryoError(MonaryoErrorCode.UNKNOWN_ERROR) { Monaryo.getOfferings() }
        assertEquals("Monaryo: unknown_error", empty.message)
        assertNull(empty.status)
    }

    @Test
    fun brokenBridgeRepliesBecomeUnexpectedResponse() = runTest {
        configured()
        bridge.responder = { Reply.Raw(success = true, json = "bozuk {") }
        assertMonaryoError(MonaryoErrorCode.UNEXPECTED_RESPONSE) { Monaryo.getCustomerInfo() }
        bridge.responder = { Reply.Raw(success = true, json = "[1]") }
        assertMonaryoError(MonaryoErrorCode.UNEXPECTED_RESPONSE) { Monaryo.getCustomerInfo() }
        bridge.responder = { Reply.Raw(success = false, json = "null") }
        assertMonaryoError(MonaryoErrorCode.UNEXPECTED_RESPONSE) { Monaryo.getCustomerInfo() }
        // Değer metin olmalı; model JSON'u bozuksa da aynı kod döner.
        bridge.responder = { FakeNativeBridge.text("{}") }
        assertMonaryoError(MonaryoErrorCode.UNEXPECTED_RESPONSE) { Monaryo.getCustomerInfo() }
    }

    @Test
    fun throwingBridgeBecomesNativeModuleUnavailable() = runTest {
        configured()
        bridge.responder = { Reply.Throw(IllegalStateException("simge yok")) }
        val error = assertMonaryoError(MonaryoErrorCode.NATIVE_MODULE_UNAVAILABLE) { Monaryo.getCustomerInfo() }
        assertTrue(error.cause is IllegalStateException)
    }
}
