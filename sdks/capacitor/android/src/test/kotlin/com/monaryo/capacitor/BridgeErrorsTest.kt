package com.monaryo.capacitor

import com.monaryo.LogLevel
import com.monaryo.Monaryo
import com.monaryo.MonaryoException
import com.monaryo.PurchaseFailureReason
import com.monaryo.withStoreFailure
import org.junit.Assert.assertEquals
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
        assertEquals("validation_failed", failure.code)
        assertEquals(422, failure.status)
        assertEquals("6a94", failure.traceId)
        assertEquals(mapOf("appUserId" to "required"), failure.fields)
    }

    @Test
    fun yerelKodlarKorunur() {
        assertEquals("purchase_cancelled", BridgeErrors.describe(MonaryoException.PurchaseCancelled()).code)
        assertEquals("purchase_pending", BridgeErrors.describe(MonaryoException.PurchasePending()).code)
        assertEquals(
            "signature_verification_failed",
            BridgeErrors.describe(MonaryoException(MonaryoException.SIGNATURE_VERIFICATION_FAILED, "imza")).code,
        )
        assertEquals("offer_not_supported", BridgeErrors.describe(MonaryoException(MonaryoException.OFFER_NOT_SUPPORTED, "x")).code)
    }

    @Test
    fun magazaHatasiNedenVeHamKoduTasirKodDegismez() {
        val unavailable = BridgeErrors.describe(
            MonaryoException(MonaryoException.STORE_PROBLEM, "Mağaza yanıt vermiyor.")
                .withStoreFailure(PurchaseFailureReason.STORE_UNAVAILABLE, "SERVICE_UNAVAILABLE(2)"),
        )
        assertEquals("store_problem", unavailable.code)
        assertEquals("store_unavailable", unavailable.failureReason)
        assertEquals("SERVICE_UNAVAILABLE(2)", unavailable.storeCode)

        val cancelled = BridgeErrors.describe(MonaryoException.PurchaseCancelled())
        assertEquals("purchase_cancelled", cancelled.code)
        assertEquals("cancelled", cancelled.failureReason)
        assertNull(cancelled.storeCode)
        assertEquals("pending", BridgeErrors.describe(MonaryoException.PurchasePending()).failureReason)
    }

    @Test
    fun magazaDisiHatalardaNedenVeHamKodBostur() {
        val server = BridgeErrors.describe(MonaryoException(MonaryoException.VALIDATION_FAILED, "Monaryo API hatası 422", status = 422))
        assertNull(server.failureReason)
        assertNull(server.storeCode)
        val unknown = BridgeErrors.describe(IllegalStateException("x"))
        assertNull(unknown.failureReason)
        assertNull(unknown.storeCode)
    }

    @Test
    fun gunlukDuzeyiAdlariYerelDuzeylereCevrilir() {
        // Eklenti JS'teki adı `LogLevel.fromValue` ile çevirir; tanınmayan ad reddedilir.
        assertEquals(LogLevel.NONE, LogLevel.fromValue("none"))
        assertEquals(LogLevel.ERROR, LogLevel.fromValue("error"))
        assertEquals(LogLevel.WARN, LogLevel.fromValue("warn"))
        assertEquals(LogLevel.INFO, LogLevel.fromValue("info"))
        assertEquals(LogLevel.DEBUG, LogLevel.fromValue("debug"))
        assertNull(LogLevel.fromValue("verbose"))
        assertNull(LogLevel.fromValue(null))

        val previous = Monaryo.logLevel
        try {
            Monaryo.logLevel = LogLevel.DEBUG
            assertEquals(LogLevel.DEBUG, Monaryo.logLevel)
        } finally {
            Monaryo.logLevel = previous
        }
    }

    @Test
    fun yapilandirmaVeBilinmeyenHatalarEslenir() {
        assertEquals("configuration_error", BridgeErrors.describe(IllegalArgumentException("baseUrl")).code)
        val unknown = BridgeErrors.describe(IllegalStateException("x"))
        assertEquals("unknown_error", unknown.code)
        assertNull(unknown.status)
    }
}
