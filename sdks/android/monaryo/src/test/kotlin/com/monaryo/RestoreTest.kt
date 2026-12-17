package com.monaryo

import com.monaryo.internal.HttpResponse
import com.monaryo.internal.ProductType
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class RestoreTest {

    private val env = TestEnv()

    @Test
    fun `restore her gecerli islemi dogru tiple gonderir ve son durumu dondurur`() = runBlocking {
        env.billing.purchasesByType = mapOf(
            ProductType.SUBS to listOf(PlayObjects.purchase("premium_annual", "tok-sub", acknowledged = true)),
            ProductType.INAPP to listOf(
                PlayObjects.purchase("coins_100", "tok-coin", acknowledged = true),
                PlayObjects.purchase("lifetime", "tok-life", acknowledged = true),
                PlayObjects.purchase("lifetime", "tok-pending", pending = true),
            ),
        )
        env.http.enqueue(200, Fixtures.subscriber("user_42"))
        env.http.enqueue(200, Fixtures.subscriber("user_42"))
        env.http.enqueue(200, Fixtures.subscriber("user_42", activeEntitlement = "premium"))
        val monaryo = env.create(appUserId = "user_42", consumables = setOf("coins_100"))

        val info = monaryo.restorePurchases()

        assertTrue(info.isEntitlementActive("premium"))
        val bodies = env.http.requests.map { JSONObject(it.body!!) }
        assertEquals(listOf("tok-sub", "tok-coin", "tok-life"), bodies.map { it.getString("purchaseToken") })
        assertEquals(listOf(true, false, false), bodies.map { it.getBoolean("isSubscription") })
        assertTrue(bodies.all { it.getString("appUserId") == "user_42" && it.getString("store") == "google" })
        assertEquals(listOf("tok-coin"), env.billing.consumed)
        assertEquals(
            listOf(
                "query:subs", "query:inapp",
                "POST /sdk/v1/purchases",
                "POST /sdk/v1/purchases", "consume:tok-coin",
                "POST /sdk/v1/purchases",
            ),
            env.events.toList(),
        )
        assertEquals(info, monaryo.customerInfoFlow.value)
    }

    @Test
    fun `islem yoksa sunucudan guncel durum alinir`() = runBlocking {
        env.http.enqueue(200, Fixtures.subscriber("user_42"))
        val monaryo = env.create(appUserId = "user_42")
        val info = monaryo.restorePurchases()
        assertEquals("user_42", info.appUserId)
        assertEquals("GET", env.http.requests.single().method)
    }

    @Test
    fun `bir islem basarisiz olsa da digerleri gonderilir`() = runBlocking {
        env.billing.purchasesByType = mapOf(
            ProductType.SUBS to listOf(
                PlayObjects.purchase("a", "tok-a", acknowledged = true),
                PlayObjects.purchase("b", "tok-b", acknowledged = true),
            ),
        )
        env.http.enqueue(422, """{"status":422,"code":"product_not_configured","trace_id":"x"}""")
        env.http.enqueue(200, Fixtures.subscriber("user_42", activeEntitlement = "premium"))
        val monaryo = env.create(appUserId = "user_42")
        assertTrue(monaryo.restorePurchases().isEntitlementActive("premium"))
        assertEquals(2, env.http.requests.size)
    }

    @Test
    fun `tum islemler basarisizsa ilk hata firlatilir`() = runBlocking {
        env.billing.purchasesByType = mapOf(
            ProductType.SUBS to listOf(PlayObjects.purchase("a", "tok-a", acknowledged = true)),
        )
        env.http.fallback = {
            HttpResponse(409, """{"status":409,"code":"store_not_configured","trace_id":"y"}""")
        }
        val monaryo = env.create(appUserId = "user_42")
        try {
            monaryo.restorePurchases()
            fail("hata bekleniyordu")
        } catch (e: MonaryoException) {
            assertEquals(MonaryoException.STORE_NOT_CONFIGURED, e.code)
            assertEquals(409, e.status)
        }
    }
}
