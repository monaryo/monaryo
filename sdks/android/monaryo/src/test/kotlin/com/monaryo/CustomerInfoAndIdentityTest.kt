package com.monaryo

import com.monaryo.internal.CustomerInfoCache
import com.monaryo.internal.IdentityManager
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class CustomerInfoAndIdentityTest {

    private val env = TestEnv()

    @Test
    fun `anonim kimlik uretilir ve yeniden baslatmada korunur`() {
        val first = env.create()
        assertTrue(first.appUserId.startsWith("\$anon:"))
        assertTrue(first.isAnonymous)
        val uuid = first.appUserId.removePrefix("\$anon:")
        assertTrue(uuid.matches(Regex("[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}")))
        val second = env.create()
        assertEquals(first.appUserId, second.appUserId)
    }

    @Test
    fun `yapilandirmada verilen kimlik kullanilir`() {
        val monaryo = env.create(appUserId = "user_42")
        assertEquals("user_42", monaryo.appUserId)
        assertFalse(monaryo.isAnonymous)
    }

    @Test
    fun `taze onbellek ag cagrisi yapmadan doner`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        env.http.enqueue(200, Fixtures.SUBSCRIBER)
        val first = monaryo.getCustomerInfo()
        env.now += CustomerInfoCache.TTL_MILLIS - 1
        val second = monaryo.getCustomerInfo()
        assertEquals(first, second)
        assertEquals(1, env.http.requests.size)
        assertEquals(first, monaryo.customerInfoFlow.value)
    }

    @Test
    fun `bes dakika sonra yeniden istek atilir`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        env.http.enqueue(200, Fixtures.subscriber("user_42"))
        env.http.enqueue(200, Fixtures.subscriber("user_42", activeEntitlement = "premium"))
        assertFalse(monaryo.getCustomerInfo().isEntitlementActive("premium"))
        env.now += CustomerInfoCache.TTL_MILLIS
        assertTrue(monaryo.getCustomerInfo().isEntitlementActive("premium"))
        assertEquals(2, env.http.requests.size)
        assertTrue(monaryo.customerInfoFlow.value!!.isEntitlementActive("premium"))
    }

    @Test
    fun `forceRefresh taze onbellegi yok sayar`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        env.http.enqueue(200, Fixtures.subscriber("user_42"))
        env.http.enqueue(200, Fixtures.subscriber("user_42"))
        monaryo.getCustomerInfo()
        monaryo.getCustomerInfo(forceRefresh = true)
        assertEquals(2, env.http.requests.size)
    }

    @Test
    fun `ag yokken eski onbellek dondurulur`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        env.http.enqueue(200, Fixtures.subscriber("user_42", activeEntitlement = "premium"))
        monaryo.getCustomerInfo()
        env.now += CustomerInfoCache.TTL_MILLIS * 10
        repeat(3) { env.http.enqueueIOException() }
        val offline = monaryo.getCustomerInfo()
        assertTrue(offline.isEntitlementActive("premium"))
        assertEquals(4, env.http.requests.size)
    }

    @Test
    fun `uc gunden eski onbellekte suresi dolmus hak etkin sayilmaz`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        // Saat 1970'in başındadır; hak bir gün sonra biter.
        env.http.enqueue(
            200,
            Fixtures.subscriber("user_42", activeEntitlement = "premium")
                .replace("\"expiresAt\": null", "\"expiresAt\": \"1970-01-02T00:00:00Z\""),
        )
        monaryo.getCustomerInfo()
        env.now += CustomerInfoCache.ENTITLEMENT_GRACE_MILLIS
        repeat(3) { env.http.enqueueIOException() }
        assertTrue(monaryo.getCustomerInfo().isEntitlementActive("premium"))
        env.now += 1
        repeat(3) { env.http.enqueueIOException() }
        assertFalse(monaryo.getCustomerInfo().isEntitlementActive("premium"))
        assertFalse(monaryo.customerInfoFlow.value!!.isEntitlementActive("premium"))
    }

    @Test
    fun `onbellek kalici depodan yeni ornege aktarilir ve akisin ilk degeri olur`() = runBlocking {
        env.http.enqueue(200, Fixtures.subscriber("user_42", activeEntitlement = "premium"))
        env.create(appUserId = "user_42").getCustomerInfo()
        val restarted = env.create(appUserId = "user_42")
        assertTrue(restarted.customerInfoFlow.value!!.isEntitlementActive("premium"))
        env.now += CustomerInfoCache.TTL_MILLIS + 1
        repeat(3) { env.http.enqueue(503, null) }
        assertTrue(restarted.getCustomerInfo().isEntitlementActive("premium"))
    }

    @Test
    fun `onbellek yokken ag hatasi firlatilir`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        repeat(3) { env.http.enqueueIOException() }
        try {
            monaryo.getCustomerInfo()
            fail("hata bekleniyordu")
        } catch (e: MonaryoException.NetworkError) {
            assertNull(monaryo.customerInfoFlow.value)
        }
    }

    @Test
    fun `kalici istemci hatasinda onbellege donulmez`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        env.http.enqueue(200, Fixtures.subscriber("user_42"))
        monaryo.getCustomerInfo()
        env.now += CustomerInfoCache.TTL_MILLIS
        env.http.enqueue(401, """{"status":401,"code":"invalid_api_key","trace_id":"t"}""")
        try {
            monaryo.getCustomerInfo()
            fail("hata bekleniyordu")
        } catch (e: MonaryoException) {
            assertEquals(MonaryoException.INVALID_API_KEY, e.code)
            assertEquals("t", e.traceId)
        }
    }

    @Test
    fun `logIn anonim kimligi identify ile baglar`() = runBlocking {
        val monaryo = env.create()
        val anon = monaryo.appUserId
        env.http.enqueue(200, Fixtures.subscriber("user_42", activeEntitlement = "premium", extra = ""","created": true"""))
        val result = monaryo.logIn("user_42")
        assertTrue(result.created)
        assertTrue(result.customerInfo.isEntitlementActive("premium"))
        assertEquals("user_42", monaryo.appUserId)
        assertEquals("user_42", env.store.getString(IdentityManager.KEY_APP_USER_ID))
        val req = env.http.requests.single()
        assertEquals("POST", req.method)
        assertTrue(req.url.endsWith("/sdk/v1/subscribers/${anon.replace("$", "%24").replace(":", "%3A")}/identify"))
        assertEquals("user_42", JSONObject(req.body!!).getString("newAppUserId"))
        assertEquals(result.customerInfo, monaryo.customerInfoFlow.value)
        // identify yanıtı önbelleğe yazıldığı için yeni istek gerekmez.
        assertEquals(result.customerInfo, monaryo.getCustomerInfo())
        assertEquals(1, env.http.requests.size)
    }

    @Test
    fun `logIn gecersiz kimligi reddeder ve kimligi degistirmez`() = runBlocking {
        val monaryo = env.create()
        val before = monaryo.appUserId
        try {
            monaryo.logIn("geçersiz kimlik")
            fail("hata bekleniyordu")
        } catch (e: MonaryoException) {
            assertEquals(MonaryoException.INVALID_APP_USER_ID, e.code)
        }
        assertEquals(before, monaryo.appUserId)
        assertTrue(env.http.requests.isEmpty())
    }

    @Test
    fun `logIn basarisiz olursa kimlik degismez`() = runBlocking {
        val monaryo = env.create()
        val before = monaryo.appUserId
        env.http.enqueue(422, Fixtures.ERROR_422)
        try {
            monaryo.logIn("user_42")
            fail("hata bekleniyordu")
        } catch (e: MonaryoException) {
            assertEquals(MonaryoException.VALIDATION_FAILED, e.code)
        }
        assertEquals(before, monaryo.appUserId)
    }

    @Test
    fun `logOut yeni anonim kimlik uretir ve onbellegi temizler`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        env.http.enqueue(200, Fixtures.subscriber("user_42", activeEntitlement = "premium"))
        monaryo.getCustomerInfo()
        env.http.fallback = { req ->
            val id = java.net.URLDecoder.decode(req.url.substringAfterLast('/'), "UTF-8")
            com.monaryo.internal.HttpResponse(200, Fixtures.subscriber(id))
        }
        val info = monaryo.logOut()
        assertTrue(monaryo.isAnonymous)
        assertNotEquals("user_42", monaryo.appUserId)
        assertEquals(monaryo.appUserId, info.appUserId)
        assertFalse(info.isEntitlementActive("premium"))
        assertEquals(info, monaryo.customerInfoFlow.value)
        assertEquals("GET", env.http.requests.last().method)
    }
}
