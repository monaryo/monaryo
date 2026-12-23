package com.monaryo

import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class AttributesTest {
    private val env = TestEnv()
    private val result = """{ "updated": 2, "deleted": 1, "ignored": [] }"""

    private fun bodyOf(index: Int): JSONObject = JSONObject(env.http.requests[index].body!!).getJSONObject("attributes")

    @Test
    fun `dogru yol, baslik ve govdeyle POST yapar, null JSON null olarak gider`() = runBlocking {
        val monaryo = env.create(appUserId = "user@x:1")
        env.http.enqueue(200, result)
        val res = monaryo.setAttributes(
            mapOf("\$email" to "ayse@example.com", "favorite_team" to "Fenerbahçe", "plan_hint" to null),
        )
        assertEquals(SetAttributesResult(updated = 2, deleted = 1, ignored = emptyList()), res)
        val req = env.http.requests.single()
        assertEquals("POST", req.method)
        assertEquals("https://api.test.monaryo.com/sdk/v1/subscribers/user%40x%3A1/attributes", req.url)
        assertEquals("Bearer mpk_test_123", req.headers["Authorization"])
        assertEquals("kotlin/1.5.0", req.headers["X-Monaryo-SDK"])
        assertEquals("android", req.headers["X-Monaryo-Platform"])
        val attributes = bodyOf(0)
        assertEquals(3, attributes.length())
        assertEquals("ayse@example.com", attributes.getString("\$email"))
        assertEquals("Fenerbahçe", attributes.getString("favorite_team"))
        assertTrue(attributes.has("plan_hint"))
        assertTrue(attributes.isNull("plan_hint"))
        assertEquals(JSONObject.NULL, attributes.get("plan_hint"))
    }

    @Test
    fun `anonim kimlik icin yuzde-kodlanmis anonim kimligi kullanir`() = runBlocking {
        val monaryo = env.create()
        env.http.enqueue(200, result)
        monaryo.setAttributes(mapOf("plan_hint" to "pro"))
        val url = env.http.requests.single().url
        assertTrue(url, url.startsWith("https://api.test.monaryo.com/sdk/v1/subscribers/%24anon%3A"))
        assertTrue(url.endsWith("/attributes"))
    }

    @Test
    fun `logIn sonrasi yeni kimlige yazar`() = runBlocking {
        val monaryo = env.create()
        env.http.enqueue(200, Fixtures.subscriber("user_42", extra = ""","created": true"""))
        env.http.enqueue(200, result)
        monaryo.logIn("user_42")
        monaryo.setEmail("ayse@example.com")
        assertEquals("https://api.test.monaryo.com/sdk/v1/subscribers/user_42/attributes", env.http.requests[1].url)
    }

    @Test
    fun `yanittaki ignored listesi cozulur, eksikse bos kabul edilir`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        env.http.enqueue(200, """{ "updated": 1, "deleted": 0, "ignored": ["${'$'}ip"] }""")
        env.http.enqueue(200, """{ "updated": 0, "deleted": 1 }""")
        assertEquals(listOf("\$ip"), monaryo.setAttributes(mapOf("a" to "b")).ignored)
        assertEquals(SetAttributesResult(0, 1, emptyList()), monaryo.setAttributes(mapOf("a" to null)))
    }

    @Test
    fun `bozuk yanit invalid_response uretir`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        env.http.enqueue(200, """{ "updated": "x" }""")
        try {
            monaryo.setAttributes(mapOf("a" to "b"))
            fail("hata bekleniyordu")
        } catch (e: MonaryoException) {
            assertEquals(MonaryoException.INVALID_RESPONSE, e.code)
        }
    }

    @Test
    fun `ip, bilinmeyen dolar anahtari ve desen disi anahtar istek gondermeden reddedilir`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        val cases = mapOf(
            "\$ip" to "unknown_reserved_key",
            "\$unknown" to "unknown_reserved_key",
            "1abc" to "invalid_key",
            "has space" to "invalid_key",
            "_x" to "invalid_key",
            "ğ" to "invalid_key",
            "a".repeat(41) to "invalid_key",
        )
        for ((key, reason) in cases) {
            try {
                monaryo.setAttributes(mapOf(key to "x"))
                fail("hata bekleniyordu: $key")
            } catch (e: MonaryoException) {
                assertEquals(MonaryoException.VALIDATION_FAILED, e.code)
                assertNull(e.status)
                assertEquals(mapOf(key to reason), e.fields)
            }
        }
        assertTrue(env.http.requests.isEmpty())
    }

    @Test
    fun `uzun deger, 50 ustu anahtar ve bos harita reddedilir, sinir degerler kabul edilir`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        val invalid = listOf(
            mapOf("note" to "x".repeat(501)),
            (0 until 51).associate { "k$it" to "v" },
            emptyMap(),
        )
        for (attributes in invalid) {
            try {
                monaryo.setAttributes(attributes)
                fail("hata bekleniyordu")
            } catch (e: MonaryoException) {
                assertEquals(MonaryoException.VALIDATION_FAILED, e.code)
            }
        }
        assertTrue(env.http.requests.isEmpty())
        env.http.enqueue(200, result)
        // Emoji iki UTF-16 birimidir ama tek karakter sayılır.
        monaryo.setAttributes((0 until 50).associate { "k$it" to "😀".repeat(500) })
        assertEquals(1, env.http.requests.size)
    }

    @Test
    fun `kisayollar dogru rezerve anahtara yazar`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        env.http.fallback = { com.monaryo.internal.HttpResponse(200, result) }
        monaryo.setEmail("ayse@example.com")
        monaryo.setDisplayName("Ayşe")
        monaryo.setPhoneNumber(null)
        monaryo.setPushToken("fcm-token")
        monaryo.setAdvertisingId("gaid-1")
        assertEquals(5, env.http.requests.size)
        assertEquals("ayse@example.com", bodyOf(0).getString("\$email"))
        assertEquals("Ayşe", bodyOf(1).getString("\$displayName"))
        assertTrue(bodyOf(2).isNull("\$phoneNumber"))
        assertEquals("fcm-token", bodyOf(3).getString("\$fcmTokens"))
        assertEquals("gaid-1", bodyOf(4).getString("\$gpsAdId"))
        (0 until 5).forEach { assertEquals(1, bodyOf(it).length()) }
    }

    @Test
    fun `sunucu dogrulama hatasi MonaryoException olarak doner`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        env.http.enqueue(422, Fixtures.ERROR_422)
        try {
            monaryo.setEmail("bozuk")
            fail("hata bekleniyordu")
        } catch (e: MonaryoException) {
            assertEquals(422, e.status)
            assertEquals(MonaryoException.VALIDATION_FAILED, e.code)
            assertEquals("6a94abc", e.traceId)
        }
        assertEquals(1, env.http.requests.size)
    }
}
