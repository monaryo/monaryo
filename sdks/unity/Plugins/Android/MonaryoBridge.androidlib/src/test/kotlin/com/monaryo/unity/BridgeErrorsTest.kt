package com.monaryo.unity

import com.monaryo.MonaryoException
import com.monaryo.PurchaseFailureReason
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test

class BridgeErrorsTest {
    @Test
    fun sunucuHatasiDurumIzVeAlanlariTasir() {
        val failure = BridgeErrors.describe(
            MonaryoException(
                code = MonaryoException.VALIDATION_FAILED,
                message = "Monaryo API hatası 422",
                status = 422,
                traceId = "6a94",
                fields = mapOf("appUserId" to "required"),
            ),
        )
        val json = failure.toJson()
        assertEquals("validation_failed", json.getString("code"))
        assertEquals("Monaryo API hatası 422", json.getString("message"))
        assertEquals(422, json.getInt("status"))
        assertEquals("6a94", json.getString("traceId"))
        assertEquals("required", json.getJSONObject("fields").getString("appUserId"))
    }

    @Test
    fun yerelKodlarKorunurVeBosAlanlarYazilmaz() {
        assertEquals("purchase_cancelled", BridgeErrors.describe(MonaryoException.PurchaseCancelled()).code)
        val pending = BridgeErrors.describe(MonaryoException.PurchasePending()).toJson()
        assertEquals("purchase_pending", pending.getString("code"))
        assertFalse(pending.has("status"))
        assertFalse(pending.has("fields"))
    }

    @Test
    fun magazaHatasiNedenVeHamKoduTasir() {
        val error = MonaryoException(MonaryoException.STORE_PROBLEM, "Play Billing hatası").apply {
            failureReason = PurchaseFailureReason.STORE_UNAVAILABLE
            storeCode = "SERVICE_UNAVAILABLE(2)"
        }
        val json = BridgeErrors.describe(error).toJson()
        // `code` değişmez; neden ve ham kod ek alanlardır.
        assertEquals(MonaryoException.STORE_PROBLEM, json.getString("code"))
        assertEquals("store_unavailable", json.getString("failureReason"))
        assertEquals("SERVICE_UNAVAILABLE(2)", json.getString("storeCode"))
    }

    @Test
    fun iptalVeBeklemeNedenleriHazirHatalardanGelir() {
        assertEquals("cancelled", BridgeErrors.describe(MonaryoException.PurchaseCancelled()).toJson().getString("failureReason"))
        assertEquals("pending", BridgeErrors.describe(MonaryoException.PurchasePending()).toJson().getString("failureReason"))
    }

    @Test
    fun magazaDisiHatadaNedenVeHamKodYazilmaz() {
        val json = BridgeErrors.describe(MonaryoException(MonaryoException.VALIDATION_FAILED, "x", status = 422)).toJson()
        assertFalse(json.has("failureReason"))
        assertFalse(json.has("storeCode"))
        val unknown = BridgeErrors.describe(IllegalStateException("x")).toJson()
        assertFalse(unknown.has("failureReason"))
        assertFalse(unknown.has("storeCode"))
    }

    @Test
    fun yapilandirmaVeBilinmeyenHatalarEslenir() {
        assertEquals("configuration_error", BridgeErrors.describe(IllegalArgumentException("baseUrl")).code)
        val unknown = BridgeErrors.describe(IllegalStateException("x"))
        assertEquals("unknown_error", unknown.code)
        assertNull(unknown.status)
    }
}
