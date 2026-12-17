package com.monaryo.kmp

import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals

/** Web satın almasını bağlama (sözleşme 3.16). */
class WebRedemptionTest {
    private val bridge = FakeNativeBridge()

    private suspend fun configured() {
        Monaryo.bridgeOverride = { bridge }
        Monaryo.configure(SAMPLE_PUBLIC_KEY)
    }

    private fun sentCode(): String = bridge.lastCall("redeemWebPurchase").args.getValue("codeOrUrl").jsonPrimitive.content

    @AfterTest
    fun tearDown() = Monaryo.resetForTests()

    @Test
    fun sendsTheCodeAndUpdatesCustomerInfo() = runTest {
        configured()
        val info = Monaryo.redeemWebPurchase(" abcd-efgh-jkmn-pqrs ")
        assertEquals("abcd-efgh-jkmn-pqrs", sentCode())
        assertEquals(info, Monaryo.cachedCustomerInfo)
    }

    @Test
    fun readsTheCodeFromTheAppUrl() = runTest {
        configured()
        for (url in listOf(
            "acme://kullan?monaryo_code=ABCD-EFGH-JKMN-PQRS",
            "https://acme.example/app?x=1&monaryo_code=ABCD-EFGH-JKMN-PQRS&y=2#son",
        )) {
            Monaryo.redeemWebPurchase(url)
            assertEquals("ABCD-EFGH-JKMN-PQRS", sentCode())
        }
    }

    @Test
    fun rejectsMissingCodeWithoutCallingNative() = runTest {
        configured()
        for (value in listOf("", "  ", "acme://kullan", "acme://kullan?monaryo_code=&x=1")) {
            val error = assertMonaryoError(MonaryoErrorCode.VALIDATION_FAILED) { Monaryo.redeemWebPurchase(value) }
            assertEquals(mapOf("code" to "required"), error.fields)
        }
        assertEquals(0, bridge.count("redeemWebPurchase"))
    }

    @Test
    fun reportsServerCodes() = runTest {
        configured()
        bridge.responder = { FakeNativeBridge.failure("redemption_code_used") }
        assertMonaryoError(MonaryoErrorCode.REDEMPTION_CODE_USED) { Monaryo.redeemWebPurchase("ABCD-EFGH-JKMN-PQRS") }
    }
}
