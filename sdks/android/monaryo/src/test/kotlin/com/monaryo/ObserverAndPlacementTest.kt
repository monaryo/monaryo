package com.monaryo

import com.monaryo.internal.HttpResponse
import com.monaryo.internal.OfferingsCache
import com.monaryo.internal.PaywallEvent
import com.monaryo.internal.ProductType
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.IOException

class ObserverAndPlacementTest {

    private val env = TestEnv(captureEvents = false)

    private suspend fun expectCode(code: String, block: suspend () -> Unit) {
        try {
            block()
        } catch (e: MonaryoException) {
            assertEquals(code, e.code)
            return
        }
        fail("$code bekleniyordu")
    }

    private fun subscriberFallback() {
        env.http.fallback = { HttpResponse(200, Fixtures.subscriber("user_1", "premium"), emptyMap()) }
    }

    private fun purchaseBodies() = env.http.requests.filter { it.url.endsWith("/purchases") }.map { JSONObject(it.body!!) }

    // --- Gözlemci kipi ---

    @Test
    fun `kayit observerMode ile bildirilir ve tuketilmez`() = runBlocking {
        subscriberFallback()
        env.billing.purchasesByType = mapOf(ProductType.SUBS to listOf(PlayObjects.purchase("premium", "abonelik")))
        val monaryo = env.create(appUserId = "user_1", consumables = setOf("coins"), observerMode = true)

        val info = monaryo.recordPurchase(PlayObjects.purchase("premium", "abonelik"), presentedOfferingId = "default")
        monaryo.recordPurchase(PlayObjects.purchase("coins", "jeton"))
        monaryo.recordPurchase("lifetime", "omur", isSubscription = false)

        assertTrue(info!!.entitlements.getValue("premium").isActive)
        val bodies = purchaseBodies()
        assertEquals(listOf(true, false, false), bodies.map { it.getBoolean("isSubscription") })
        assertTrue(bodies.all { it.getBoolean("observerMode") })
        assertEquals("default", bodies.first().getString("presentedOfferingId"))
        assertTrue("Tüketmek uygulamanın işidir", env.billing.consumed.isEmpty())
    }

    @Test
    fun `bekleyen satin alma bildirilmez`() = runBlocking {
        val monaryo = env.create(appUserId = "user_1", observerMode = true)
        assertNull(monaryo.recordPurchase(PlayObjects.purchase("premium", "t", pending = true)))
        assertTrue(env.http.requests.isEmpty())
    }

    @Test
    fun `syncPurchases ve acilis esitlemesi tuketmez`() = runBlocking {
        subscriberFallback()
        env.billing.purchasesByType = mapOf(
            ProductType.SUBS to listOf(PlayObjects.purchase("premium", "a", acknowledged = true)),
            ProductType.INAPP to listOf(
                PlayObjects.purchase("coins", "b", acknowledged = true),
                PlayObjects.purchase("coins", "c"),
            ),
        )
        val monaryo = env.create(appUserId = "user_1", consumables = setOf("coins"), observerMode = true)
        monaryo.syncUnfinishedPurchases()
        // Onaylanmış ama tüketilmemiş ürün gözlemci kipinde her açılışta yeniden bildirilmez.
        assertEquals(listOf("c"), purchaseBodies().map { it.getString("purchaseToken") })
        monaryo.syncPurchases()
        assertEquals(listOf("c", "a", "b", "c"), purchaseBodies().map { it.getString("purchaseToken") })
        assertTrue(env.billing.consumed.isEmpty())
    }

    @Test
    fun `yanlis kullanimda anlasilir hata`() = runBlocking {
        env.billing.products = mapOf(
            ProductType.SUBS to listOf(PlayObjects.subscription("premium_annual", Triple("annual-base", "₺1", 1L))),
        )
        val observer = env.create(appUserId = "user_1", observerMode = true)
        env.http.enqueue(200, Fixtures.OFFERINGS)
        val pkg = observer.getOfferings().current!!.annual!!
        expectCode(MonaryoException.OBSERVER_MODE_ENABLED) { observer.purchase(fakeActivity(), pkg) }
        expectCode(MonaryoException.OBSERVER_MODE_ENABLED) { observer.changeSubscription(fakeActivity(), pkg) }
        expectCode(MonaryoException.VALIDATION_FAILED) { observer.recordPurchase(" ", "t") }
        assertFalse(env.events.any { it.startsWith("launch:") })

        val normal = env.create(appUserId = "user_1")
        expectCode(MonaryoException.OBSERVER_MODE_REQUIRED) { normal.recordPurchase("premium", "t") }
        assertThrows(IllegalArgumentException::class.java) { env.create(useTestStore = true, observerMode = true) }
        Unit
    }

    // --- Yerleşim ---

    private fun placementOfferings(placement: String, offering: String) = """
        { "currentOfferingId": "$offering", "offerings": [ { "identifier": "$offering", "packages": [],
          "paywall": { "id": "pw_$offering", "version": 2, "placement": "$placement", "document": { "schemaVersion": 1 } } } ] }
    """.trimIndent()

    @Test
    fun `yerlesim istenir ve ayri onbellege alinir`() = runBlocking {
        var offline = false
        env.http.fallback = { request ->
            if (offline) throw IOException("bağlantı yok")
            val body = when {
                "placement=ayarlar%20%26%20profil" in request.url -> placementOfferings("ayarlar & profil", "settings")
                "placement=" in request.url -> placementOfferings("onboarding", "welcome")
                "/offerings" in request.url -> """{ "currentOfferingId": "default", "offerings": [ { "identifier": "default", "packages": [] } ] }"""
                else -> Fixtures.subscriber("x")
            }
            HttpResponse(200, body, emptyMap())
        }
        val monaryo = env.create(appUserId = "user_1")
        val settings = monaryo.getOfferings("ayarlar & profil").current!!
        assertEquals("ayarlar & profil", settings.paywall!!.placement)
        monaryo.getOfferings("onboarding")
        monaryo.getOfferings()

        offline = true
        assertEquals("settings", monaryo.getOfferings("ayarlar & profil").current!!.identifier)
        assertEquals("welcome", monaryo.getOfferings("onboarding").current!!.identifier)
        assertEquals("default", monaryo.getOfferings().current!!.identifier)
        // Hiç yüklenmemiş yerleşim başka yerleşimin kaydına düşmez.
        expectCode(MonaryoException.NETWORK_ERROR) { monaryo.getOfferings("yeni") }

        offline = false
        monaryo.logOut()
        assertFalse(env.store.values.keys.any { it.startsWith("monaryo.offerings") })
    }

    @Test
    fun `bos yerlesim reddedilir ve onbellek sinirlidir`() = runBlocking {
        val monaryo = env.create()
        expectCode(MonaryoException.VALIDATION_FAILED) { monaryo.getOfferings(" ") }
        assertTrue(env.http.requests.isEmpty())

        val cache = OfferingsCache(env.store, NoopLogger)
        for (i in 0..OfferingsCache.MAX_PLACEMENTS) cache.save("u", Fixtures.OFFERINGS, "p$i")
        assertNull(cache.load("u", "p0"))
        assertNotNull(cache.load("u", "p${OfferingsCache.MAX_PLACEMENTS}"))
    }

    @Test
    fun `olay yerlesimi yalniz sunucu dondurduyse tasir`() = runBlocking {
        val monaryo = env.create(appUserId = "user_1")
        env.http.enqueue(200, placementOfferings("onboarding", "welcome"))
        val offering = monaryo.loadPaywallOffering("onboarding")
        env.http.enqueue(200, placementOfferings("", "old").replace("\"placement\": \"\",", ""))
        val old = monaryo.loadPaywallOffering(null)
        env.http.fallback = { throw IOException("bağlantı yok") }
        monaryo.enqueuePaywallEvent(PaywallEventType.PAYWALL_IMPRESSION, offering)
        monaryo.enqueuePaywallEvent(PaywallEventType.PAYWALL_IMPRESSION, old)
        val events = monaryo.pendingEvents().filterIsInstance<PaywallEvent>()
        assertEquals(listOf("onboarding", null), events.map { it.placement })
        assertFalse(events.last().toJson().has("placement"))

        env.http.fallback = null
        env.http.enqueue(200, """{ "currentOfferingId": null, "offerings": [] }""")
        expectCode(MonaryoException.PAYWALL_NOT_AVAILABLE) { monaryo.loadPaywallOffering("onboarding") }
    }
}
