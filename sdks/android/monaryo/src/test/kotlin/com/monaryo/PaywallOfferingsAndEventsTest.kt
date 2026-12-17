package com.monaryo

import com.monaryo.internal.EventQueue
import com.monaryo.internal.Iso8601
import com.monaryo.internal.ProductType
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class PaywallOfferingsAndEventsTest {

    private val env = TestEnv(now = Iso8601.parse("2026-12-12T09:30:00Z")!!.time, captureEvents = false)

    private fun stockProducts() {
        env.billing.products = mapOf(
            ProductType.SUBS to listOf(
                PlayObjects.subscription("premium_annual", Triple("annual-base", "₺599,99", 599_990_000L)),
                PlayObjects.subscription("premium_monthly", Triple("monthly-base", "₺59,99", 59_990_000L)),
            ),
        )
    }

    private val eventsAccepted = """{ "accepted": 1, "duplicates": 0 }"""

    private fun eventBodies(): List<JSONObject> =
        env.http.requests.filter { it.url.endsWith("/sdk/v1/events") }.map { JSONObject(it.body!!) }

    // --- /offerings ---

    @Test
    fun `country ve appVersion sorgu parametreleri gonderilir`() = runBlocking {
        stockProducts()
        env.country = "TR"
        env.appVersion = "1.4.0 beta"
        val monaryo = env.create(appUserId = "user_42")
        env.http.enqueue(200, Fixtures.OFFERINGS)
        monaryo.getOfferings()
        assertEquals(
            "https://api.test.monaryo.com/sdk/v1/offerings?appUserId=user_42&country=TR&appVersion=1.4.0%20beta",
            env.http.requests.single().url,
        )
    }

    @Test
    fun `bilinmeyen cihaz bilgisi parametre olarak gonderilmez`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        env.http.enqueue(200, Fixtures.OFFERINGS)
        monaryo.getOfferings()
        assertEquals("https://api.test.monaryo.com/sdk/v1/offerings?appUserId=user_42", env.http.requests.single().url)
        assertEquals("TR", com.monaryo.internal.DeviceInfo.normalizeCountry("tr"))
        assertNull(com.monaryo.internal.DeviceInfo.normalizeCountry("419"))
        assertNull(com.monaryo.internal.DeviceInfo.normalizeCountry(""))
    }

    @Test
    fun `paywall alanli teklifler paywall ve deneyle doner`() = runBlocking {
        stockProducts()
        val monaryo = env.create(appUserId = "user_42")
        env.http.enqueue(200, PaywallFixtures.offerings())
        val offerings = monaryo.getOfferings()
        val current = offerings.current!!
        assertEquals("5f0c", offerings.experiment!!.id)
        assertEquals("b", offerings.experiment!!.variant)
        assertEquals("default", current.paywall!!.id)
        assertEquals(3, current.paywall!!.version)
        assertNotNull(current.paywall!!.document)
        assertEquals(listOf("\$annual", "\$monthly"), current.availablePackages.map { it.identifier })
    }

    @Test
    fun `paywall alani olmayan teklifler eskisi gibi doner`() = runBlocking {
        stockProducts()
        val monaryo = env.create(appUserId = "user_42")
        env.http.enqueue(200, Fixtures.OFFERINGS)
        val offerings = monaryo.getOfferings()
        assertNull(offerings.experiment)
        assertNull(offerings.current!!.paywall)
        assertEquals(2, offerings.current!!.availablePackages.size)
    }

    @Test
    fun `ag hatasinda son basarili yanit paywall belgesiyle onbellekten doner`() = runBlocking {
        stockProducts()
        val monaryo = env.create(appUserId = "user_42")
        env.http.enqueue(200, PaywallFixtures.offerings())
        monaryo.getOfferings()

        repeat(3) { env.http.enqueueIOException() }
        val cached = monaryo.getOfferings()
        assertEquals("default", cached.current!!.paywall!!.id)
        assertEquals("tr", cached.current!!.paywall!!.requireDocument().defaultLocale)
        assertEquals("b", cached.experiment!!.variant)

        // Kalıcı depodan yeni örneğe de aktarılır.
        val restarted = env.create(appUserId = "user_42")
        repeat(3) { env.http.enqueueIOException() }
        assertEquals("default", restarted.getOfferings().current!!.paywall!!.id)
    }

    @Test
    fun `onbellek baska kullaniciya ve kalici istemci hatasina donmez`() = runBlocking {
        stockProducts()
        val monaryo = env.create(appUserId = "user_42")
        env.http.enqueue(200, PaywallFixtures.offerings())
        monaryo.getOfferings()

        env.http.enqueue(401, """{ "status": 401, "code": "invalid_api_key" }""")
        try {
            monaryo.getOfferings()
            fail("hata bekleniyordu")
        } catch (e: MonaryoException) {
            assertEquals(MonaryoException.INVALID_API_KEY, e.code)
        }

        val other = env.create(appUserId = "user_99")
        repeat(3) { env.http.enqueueIOException() }
        try {
            other.getOfferings()
            fail("hata bekleniyordu")
        } catch (e: MonaryoException) {
            assertEquals(MonaryoException.NETWORK_ERROR, e.code)
        }
    }

    @Test
    fun `logOut teklif onbellegini siler`() = runBlocking {
        stockProducts()
        val monaryo = env.create(appUserId = "user_42")
        env.http.enqueue(200, PaywallFixtures.offerings())
        monaryo.getOfferings()
        env.http.enqueue(200, Fixtures.subscriber("x"))
        monaryo.logOut()
        assertTrue(env.store.values.keys.none { it.startsWith("monaryo.offerings") })
    }

    // --- /events ---

    private suspend fun paywallOffering(monaryo: Monaryo): Offering {
        stockProducts()
        env.http.enqueue(200, PaywallFixtures.offerings())
        return monaryo.getOfferings().current!!
    }

    @Test
    fun `olay sozlesmedeki govdeyle gonderilir ve basarida kuyruktan silinir`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        val offering = paywallOffering(monaryo)
        env.http.enqueue(200, eventsAccepted)
        val event = monaryo.enqueuePaywallEvent(PaywallEventType.PURCHASE_STARTED, offering, "\$annual", "tr-TR")!!

        val request = env.http.requests.last()
        assertEquals("POST", request.method)
        assertEquals("https://api.test.monaryo.com/sdk/v1/events", request.url)
        val sent = JSONObject(request.body!!).getJSONArray("events")
        assertEquals(1, sent.length())
        val json = sent.getJSONObject(0)
        assertEquals(event.id, json.getString("id"))
        assertTrue(Regex("^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$").matches(json.getString("id")))
        assertEquals("purchase_started", json.getString("type"))
        assertEquals("user_42", json.getString("appUserId"))
        assertEquals("2026-12-12T09:30:00Z", json.getString("occurredAt"))
        assertEquals("default", json.getString("offeringId"))
        assertEquals("default", json.getString("paywallId"))
        assertEquals(3, json.getInt("paywallVersion"))
        assertEquals("5f0c", json.getString("experimentId"))
        assertEquals("b", json.getString("variant"))
        assertEquals("\$annual", json.getString("packageId"))
        assertEquals("tr-TR", json.getString("locale"))
        assertTrue(monaryo.pendingEvents().isEmpty())
    }

    @Test
    fun `genel trackPaywallEvent paket kimligini ister ve olayi gonderir`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        val offering = paywallOffering(monaryo)
        val error = assertThrows(MonaryoException::class.java) {
            monaryo.trackPaywallEvent(PaywallEventType.PURCHASE_STARTED, offering)
        }
        assertEquals(MonaryoException.VALIDATION_FAILED, error.code)
        env.http.enqueue(200, eventsAccepted)
        monaryo.trackPaywallEvent(PaywallEventType.PAYWALL_IMPRESSION, offering, locale = "tr-TR")
        monaryo.flushPaywallEvents()
        val sent = JSONObject(env.http.requests.last().body!!).getJSONArray("events").getJSONObject(0)
        assertEquals("paywall_impression", sent.getString("type"))
        assertTrue(monaryo.pendingEvents().isEmpty())
    }

    @Test
    fun `paywall olmayan teklifte olay uretilmez ve istege bagli alanlar gonderilmez`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        env.http.enqueue(200, Fixtures.OFFERINGS)
        val plain = monaryo.getOfferings().current!!
        assertNull(monaryo.enqueuePaywallEvent(PaywallEventType.PAYWALL_IMPRESSION, plain))

        env.http.enqueue(200, PaywallFixtures.offerings(experiment = false))
        val offering = monaryo.getOfferings().current!!
        env.http.enqueue(200, eventsAccepted)
        monaryo.enqueuePaywallEvent(PaywallEventType.PAYWALL_CLOSE, offering)
        val json = eventBodies().single().getJSONArray("events").getJSONObject(0)
        assertEquals("paywall_close", json.getString("type"))
        assertTrue(!json.has("experimentId") && !json.has("variant") && !json.has("packageId") && !json.has("locale"))
    }

    @Test
    fun `cevrimdisi olay kuyrukta kalir ve ayni id ile yeniden gonderilir`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        val offering = paywallOffering(monaryo)
        repeat(3) { env.http.enqueueIOException() }
        val event = monaryo.enqueuePaywallEvent(PaywallEventType.PAYWALL_IMPRESSION, offering, "\$annual", "tr-TR")!!
        assertEquals(listOf(event.id), monaryo.pendingEvents().map { it.id })

        // Uygulama yeniden açılınca kuyruk aynı kimlikle gönderilir.
        env.http.enqueue(200, eventsAccepted)
        val restarted = env.create(appUserId = "user_42")
        assertEquals(event.id, eventBodies().last().getJSONArray("events").getJSONObject(0).getString("id"))
        assertTrue(restarted.pendingEvents().isEmpty())
    }

    @Test
    fun `429 ve 5xx kuyrukta birakir, diger 4xx olaylari dusurur`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        val offering = paywallOffering(monaryo)
        repeat(3) { env.http.enqueue(429, """{ "status": 429, "code": "rate_limited" }""") }
        monaryo.enqueuePaywallEvent(PaywallEventType.PAYWALL_IMPRESSION, offering)
        assertEquals(1, monaryo.pendingEvents().size)

        repeat(3) { env.http.enqueue(503, null) }
        monaryo.flushEvents()
        assertEquals(1, monaryo.pendingEvents().size)

        env.http.enqueue(422, Fixtures.ERROR_422)
        monaryo.flushEvents()
        assertTrue(monaryo.pendingEvents().isEmpty())
    }

    @Test
    fun `kuyruk en cok 100 olay tutar ve 50lik gruplarla gonderilir`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        val offering = paywallOffering(monaryo)
        env.http.fallback = { throw java.io.IOException("bağlantı yok") }
        val ids = (1..105).map { monaryo.enqueuePaywallEvent(PaywallEventType.PAYWALL_IMPRESSION, offering)!!.id }
        val pending = monaryo.pendingEvents()
        assertEquals(EventQueue.MAX_SIZE, pending.size)
        assertEquals(ids.takeLast(100), pending.map { it.id })

        env.http.fallback = { com.monaryo.internal.HttpResponse(200, eventsAccepted) }
        val before = eventBodies().size
        monaryo.flushEvents()
        val batches = eventBodies().drop(before).map { it.getJSONArray("events").length() }
        assertEquals(listOf(50, 50), batches)
        assertTrue(monaryo.pendingEvents().isEmpty())
    }

    @Test
    fun `30 gunden eski olay gonderilmeden dusurulur`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        val offering = paywallOffering(monaryo)
        repeat(3) { env.http.enqueueIOException() }
        monaryo.enqueuePaywallEvent(PaywallEventType.PAYWALL_IMPRESSION, offering)
        env.now += 31L * 24 * 60 * 60 * 1000
        val requestsBefore = env.http.requests.size
        monaryo.flushEvents()
        assertEquals(requestsBefore, env.http.requests.size)
        assertTrue(monaryo.pendingEvents().isEmpty())
    }
}
