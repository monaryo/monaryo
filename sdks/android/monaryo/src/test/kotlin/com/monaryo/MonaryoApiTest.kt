package com.monaryo

import com.monaryo.internal.GooglePurchaseRequest
import com.monaryo.internal.MonaryoApi
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import kotlin.random.Random

class MonaryoApiTest {
    private val http = FakeHttpClient()
    private val sleeps = mutableListOf<Long>()
    private val api = MonaryoApi("mpk_abc", "https://api.test/", http, { sleeps += it }, NoopLogger, Random(1))

    @Test
    fun `her istekte kimlik ve sdk basliklari gonderilir`() = runBlocking {
        http.enqueue(200, Fixtures.SUBSCRIBER)
        api.getSubscriber("\$anon:3f1c 9")
        val req = http.requests.single()
        assertEquals("GET", req.method)
        assertEquals("https://api.test/sdk/v1/subscribers/%24anon%3A3f1c%209", req.url)
        assertEquals("Bearer mpk_abc", req.headers["Authorization"])
        assertEquals("kotlin/1.5.0", req.headers["X-Monaryo-SDK"])
        assertEquals("android", req.headers["X-Monaryo-Platform"])
        assertNull(req.headers["Idempotency-Key"])
    }

    @Test
    fun `satin alma govdesi sozlesmeye uyar`() = runBlocking {
        http.enqueue(200, Fixtures.subscriber("user_42"))
        api.postPurchase(
            GooglePurchaseRequest("user_42", "premium_annual", "tok", true, "default", 599_990_000, "TRY"),
        )
        val req = http.requests.single()
        assertEquals("POST", req.method)
        assertEquals("https://api.test/sdk/v1/purchases", req.url)
        assertNotNull(req.headers["Idempotency-Key"])
        val body = JSONObject(req.body!!)
        assertEquals("user_42", body.getString("appUserId"))
        assertEquals("google", body.getString("store"))
        assertEquals("premium_annual", body.getString("productId"))
        assertEquals("tok", body.getString("purchaseToken"))
        assertEquals(true, body.getBoolean("isSubscription"))
        assertEquals("default", body.getString("presentedOfferingId"))
        assertEquals(599_990_000L, body.getLong("priceMicros"))
        assertEquals("TRY", body.getString("currency"))
    }

    @Test
    fun `503 ve 429 yeniden denenir ve ucuncu denemede basarili olur`() = runBlocking {
        http.enqueue(503, null)
        http.enqueue(429, null, mapOf("Retry-After" to "2"))
        http.enqueue(200, Fixtures.SUBSCRIBER)
        val res = api.getSubscriber("user_42")
        assertEquals("user_42", res.customerInfo.appUserId)
        assertEquals(3, http.requests.size)
        assertEquals(2, sleeps.size)
        assertTrue(sleeps[0] in 500..750)
        assertEquals(2000L, sleeps[1])
    }

    @Test
    fun `yeniden denemelerde ayni idempotency anahtari kullanilir`() = runBlocking {
        http.enqueue(502, null)
        http.enqueue(200, Fixtures.subscriber("u"))
        api.postPurchase(GooglePurchaseRequest("u", "p", "t", false))
        assertEquals(2, http.requests.size)
        assertEquals(http.requests[0].headers["Idempotency-Key"], http.requests[1].headers["Idempotency-Key"])
    }

    @Test
    fun `en cok uc deneme yapilir ve son hata dondurulur`() = runBlocking {
        repeat(5) { http.enqueue(504, """{"status":504,"code":"store_unavailable","trace_id":"t1"}""") }
        try {
            api.getSubscriber("u")
            fail("hata bekleniyordu")
        } catch (e: MonaryoException) {
            assertEquals("store_unavailable", e.code)
            assertEquals(504, e.status)
            assertEquals("t1", e.traceId)
        }
        assertEquals(3, http.requests.size)
    }

    @Test
    fun `diger 4xx yanitlari yeniden denenmez`() = runBlocking {
        http.enqueue(401, """{"status":401,"code":"invalid_api_key","title":"Unauthorized","trace_id":"x"}""")
        try {
            api.getSubscriber("u")
            fail("hata bekleniyordu")
        } catch (e: MonaryoException) {
            assertEquals(MonaryoException.INVALID_API_KEY, e.code)
            assertEquals(401, e.status)
        }
        assertEquals(1, http.requests.size)
        assertTrue(sleeps.isEmpty())
    }

    @Test
    fun `ag hatalari yeniden denenir ve sonunda NetworkError uretir`() = runBlocking {
        repeat(3) { http.enqueueIOException() }
        try {
            api.getSubscriber("u")
            fail("hata bekleniyordu")
        } catch (e: MonaryoException.NetworkError) {
            assertEquals(MonaryoException.NETWORK_ERROR, e.code)
            assertTrue(e.isTransient)
        }
        assertEquals(3, http.requests.size)
    }

    @Test
    fun `identify ve offerings yollari dogru kurulur`() = runBlocking {
        http.enqueue(200, Fixtures.subscriber("user_42", extra = ""","created": true"""))
        http.enqueue(200, Fixtures.OFFERINGS)
        val res = api.identify("\$anon:1", "user_42")
        assertEquals(true, res.created)
        api.getOfferings("user 42")
        assertEquals("https://api.test/sdk/v1/subscribers/%24anon%3A1/identify", http.requests[0].url)
        assertEquals("user_42", JSONObject(http.requests[0].body!!).getString("newAppUserId"))
        assertEquals("https://api.test/sdk/v1/offerings?appUserId=user%2042", http.requests[1].url)
    }

    private val openCheckout = """{"checkout":{"id":"chk_1","status":"open","url":"https://pay.test/chk_1"}}"""

    @Test
    fun `web odemesinde kupon kirpilarak gonderilir, bossa alan yoktur`() = runBlocking {
        repeat(3) { http.enqueue(200, openCheckout) }
        api.createCheckout("u", "pro_web", "default", "tr-TR", "TR", "k1", couponCode = "  yaz25 ")
        api.createCheckout("u", "pro_web", "default", "tr-TR", "TR", "k2", couponCode = "   ")
        api.createCheckout("u", "pro_web", null, null, null, "k3")
        val first = JSONObject(http.requests[0].body!!)
        assertEquals("https://api.test/sdk/v1/checkouts", http.requests[0].url)
        assertEquals("yaz25", first.getString("couponCode"))
        assertEquals("TR", first.getString("storefrontCountry"))
        assertTrue(!JSONObject(http.requests[1].body!!).has("couponCode"))
        assertTrue(!JSONObject(http.requests[2].body!!).has("couponCode"))
    }

    @Test
    fun `uygulanamayan kupon sunucunun coupon kodunu tasir ve yeniden denenmez`() = runBlocking {
        http.enqueue(422, """{"status":422,"code":"coupon_provider_unsupported","title":"Unprocessable","trace_id":"t"}""")
        try {
            api.createCheckout("u", "pro_web", null, null, null, "k1", couponCode = "YAZ25")
            fail("hata bekleniyordu")
        } catch (e: MonaryoException) {
            assertEquals(MonaryoException.COUPON_PROVIDER_UNSUPPORTED, e.code)
            assertEquals(422, e.status)
        }
        assertEquals(1, http.requests.size)
    }
}
