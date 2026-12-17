package com.monaryo

import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Web satın almasını bağlama (sözleşme 3.16). */
class WebRedemptionTest {
    private val env = TestEnv()

    private fun monaryo() = env.create(appUserId = "user_42", verification = EntitlementVerificationMode.DISABLED)

    private fun sentCode(index: Int = 0): String = JSONObject(env.http.requests[index].body!!).getString("code")

    private fun failure(block: suspend () -> Unit): MonaryoException = runBlocking {
        try {
            block()
        } catch (e: MonaryoException) {
            return@runBlocking e
        }
        throw AssertionError("hata bekleniyordu")
    }

    @Test
    fun `kodu gecerli kullaniciyla gonderir ve yaniti yayar`() = runBlocking {
        env.http.enqueue(200, Fixtures.subscriber("user_42", "premium"))
        val monaryo = monaryo()
        val info = monaryo.redeemWebPurchase(" abcd-efgh-jkmn-pqrs ")
        assertTrue(info.isEntitlementActive("premium"))
        assertEquals(info, monaryo.customerInfoFlow.value)
        assertEquals(info, monaryo.getCustomerInfo())
        val request = env.http.requests.single()
        assertEquals("POST", request.method)
        assertEquals("https://api.test.monaryo.com/sdk/v1/web-redemptions", request.url)
        assertEquals("user_42", JSONObject(request.body!!).getString("appUserId"))
        assertEquals("abcd-efgh-jkmn-pqrs", sentCode())
    }

    @Test
    fun `uygulamayi acan adresten kodu alir`() = runBlocking {
        val monaryo = monaryo()
        listOf(
            "acme://kullan?monaryo_code=ABCD-EFGH-JKMN-PQRS",
            "https://acme.example/app?x=1&monaryo_code=ABCD-EFGH-JKMN-PQRS&y=2#son",
        ).forEachIndexed { index, url ->
            env.http.enqueue(200, Fixtures.subscriber("user_42"))
            monaryo.redeemWebPurchase(url)
            assertEquals("ABCD-EFGH-JKMN-PQRS", sentCode(index))
        }
    }

    @Test
    fun `kod yoksa istek gonderilmez`() {
        val monaryo = monaryo()
        for (value in listOf("", "  ", "acme://kullan", "acme://kullan?monaryo_code=&x=1")) {
            val error = failure { monaryo.redeemWebPurchase(value) }
            assertEquals(value, MonaryoException.VALIDATION_FAILED, error.code)
            assertEquals(mapOf("code" to "required"), error.fields)
        }
        assertTrue(env.http.requests.isEmpty())
    }

    @Test
    fun `ag kesilirse ayni kod yeniden gonderilir ve kullanilmis kod bildirilir`() = runBlocking {
        env.http.enqueueIOException()
        env.http.enqueue(409, """{ "status": 409, "code": "redemption_code_used", "title": "Conflict", "detail": "", "trace_id": "t" }""")
        env.http.enqueue(200, Fixtures.subscriber("user_42"))
        val monaryo = monaryo()
        assertEquals(MonaryoException.REDEMPTION_CODE_USED, failure { monaryo.redeemWebPurchase("ABCD-EFGH-JKMN-PQRS") }.code)
        assertEquals(2, env.http.requests.size)
        assertEquals(env.http.requests[0].body, env.http.requests[1].body)
        monaryo.getCustomerInfo()
        assertEquals(3, env.http.requests.size)
    }
}
