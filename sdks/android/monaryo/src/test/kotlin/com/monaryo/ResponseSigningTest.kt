package com.monaryo

import com.monaryo.internal.CustomerInfoCache
import com.monaryo.internal.HttpRequest
import com.monaryo.internal.HttpResponse
import com.monaryo.internal.ResponseSignature
import com.monaryo.internal.ResponseVerifier
import com.monaryo.internal.SigningKey
import com.monaryo.internal.SigningKeyStore
import com.monaryo.internal.TinkEd25519Verifier
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.net.URI
import java.security.KeyPairGenerator
import java.security.PrivateKey
import java.security.Signature

/** Sözleşme 3.7 imzalı yanıt doğrulaması; `contracts/examples/sdk-signature-v1.vectors.json` vektörleriyle. */
class ResponseSigningTest {

    private val vectors = JSONObject(
        requireNotNull(javaClass.classLoader!!.getResource("sdk-signature-v1.vectors.json")).readText(),
    )
    private val vectorKey = ResponseSignature.decodeBase64(vectors.getString("publicKey"))!!
    private val vectorKeyId = vectors.getString("keyId")
    private val vectorTimestamp = vectors.getString("timestamp").toLong()

    private fun cases() = (0 until vectors.getJSONArray("cases").length()).map { vectors.getJSONArray("cases").getJSONObject(it) }

    private fun case(name: String) = cases().first { it.getString("name") == name }

    private fun responseFor(c: JSONObject, headers: Map<String, String> = signatureHeaders(c)) =
        HttpResponse(c.getInt("status"), c.getString("body"), headers)

    private fun signatureHeaders(c: JSONObject) = mapOf(
        ResponseSignature.HEADER_SIGNATURE to c.getString("signature"),
        ResponseSignature.HEADER_KEY_ID to c.getString("keyId"),
        ResponseSignature.HEADER_TIMESTAMP to c.getString("timestamp"),
    )

    private fun verifier(
        mode: EntitlementVerificationMode = EntitlementVerificationMode.INFORMATIONAL,
        embedded: List<SigningKey> = listOf(SigningKey(vectorKeyId, vectorKey)),
        store: InMemoryStore = InMemoryStore(),
        now: () -> Long = { vectorTimestamp },
        fetch: suspend () -> List<SigningKey>? = { fail("anahtar okunmamalıydı"); null },
    ) = ResponseVerifier(mode, embedded, SigningKeyStore(store, NoopLogger), fetch, now, NoopLogger)

    @Test
    fun `vektor iletileri birebir kurulur ve imzalar beklenen sonucu verir`() {
        assertEquals(vectorKeyId, ResponseSignature.keyId(vectorKey))
        for (c in cases()) {
            val message = ResponseSignature.message(
                keyId = c.getString("keyId"),
                nonce = c.getString("nonce").ifEmpty { null },
                method = c.getString("method"),
                pathAndQuery = c.getString("pathAndQuery"),
                status = c.getInt("status"),
                timestamp = c.getString("timestamp"),
                body = c.getString("body").toByteArray(Charsets.UTF_8),
            )
            assertEquals(c.getString("name"), c.getString("bodySha256"), ResponseSignature.sha256Hex(c.getString("body").toByteArray()))
            assertEquals(c.getString("name"), c.getString("message"), String(message, Charsets.UTF_8))
            val signature = ResponseSignature.decodeBase64(c.getString("signature"))!!
            assertEquals(c.getString("name"), c.getBoolean("valid"), TinkEd25519Verifier.verify(vectorKey, message, signature))
        }
    }

    @Test
    fun `dogrulayici bes vakada vektor sonucunu verir`() = runBlocking {
        for (c in cases()) {
            val result = verifier().verify(
                method = c.getString("method"),
                pathAndQuery = c.getString("pathAndQuery"),
                nonce = c.getString("nonce").ifEmpty { null },
                status = c.getInt("status"),
                response = responseFor(c),
            )
            val expected = if (c.getBoolean("valid")) VerificationResult.VERIFIED else VerificationResult.FAILED
            assertEquals(c.getString("name"), expected, result)
        }
    }

    @Test
    fun `saat kaymasi bes dakikayi asarsa basarisiz olur`() = runBlocking {
        val c = case("subscriber_get")
        val nonce = c.getString("nonce")
        val path = c.getString("pathAndQuery")
        val within = verifier(now = { vectorTimestamp + ResponseSignature.MAX_CLOCK_SKEW_MILLIS }).verify("GET", path, nonce, 200, responseFor(c))
        val ahead = verifier(now = { vectorTimestamp + ResponseSignature.MAX_CLOCK_SKEW_MILLIS + 1 }).verify("GET", path, nonce, 200, responseFor(c))
        val behind = verifier(now = { vectorTimestamp - 6 * 60 * 1000L }).verify("GET", path, nonce, 200, responseFor(c))
        assertEquals(VerificationResult.VERIFIED, within)
        assertEquals(VerificationResult.FAILED, ahead)
        assertEquals(VerificationResult.FAILED, behind)
    }

    @Test
    fun `eksik basliklar basarisiz sayilir`() = runBlocking {
        val c = case("subscriber_get")
        for (missing in signatureHeaders(c).keys) {
            val headers = signatureHeaders(c) - missing
            val result = verifier().verify("GET", c.getString("pathAndQuery"), c.getString("nonce"), 200, responseFor(c, headers))
            assertEquals(missing, VerificationResult.FAILED, result)
        }
    }

    @Test
    fun `gomulu anahtar verilmisse keys okunmaz ve baska anahtarla imza reddedilir`() = runBlocking {
        val c = case("subscriber_get")
        val other = TestSigner()
        val result = verifier(embedded = listOf(SigningKey(other.keyId, other.publicKey)))
            .verify("GET", c.getString("pathAndQuery"), c.getString("nonce"), 200, responseFor(c))
        assertEquals(VerificationResult.FAILED, result)
    }

    @Test
    fun `bilinmeyen keyId icin keys bir kez okunur onbellege yazilir ve dakikada bir sinirlanir`() = runBlocking {
        val c = case("subscriber_get")
        val store = InMemoryStore()
        var now = vectorTimestamp
        var fetches = 0
        var served = listOf(SigningKey(vectorKeyId, vectorKey))
        val v = verifier(embedded = emptyList(), store = store, now = { now }, fetch = { fetches++; served })

        assertEquals(VerificationResult.VERIFIED, v.verify("GET", c.getString("pathAndQuery"), c.getString("nonce"), 200, responseFor(c)))
        assertEquals(1, fetches)
        assertArrayEquals(vectorKey, SigningKeyStore(store, NoopLogger).load()[vectorKeyId])
        // Önbellekteki anahtarla ikinci doğrulama ağ gerektirmez.
        assertEquals(VerificationResult.VERIFIED, v.verify("GET", c.getString("pathAndQuery"), c.getString("nonce"), 200, responseFor(c)))
        assertEquals(1, fetches)

        // Anahtar döndürme: yeni keyId bilinmiyor; sunucu yeni anahtarı henüz yayınlamamış.
        val rotated = TestSigner()
        served = listOf(SigningKey(vectorKeyId, vectorKey))
        val headers = rotated.sign(null, "GET", "/sdk/v1/offerings?appUserId=u", 200, "{}", now)
        val response = HttpResponse(200, "{}", headers)
        assertEquals(VerificationResult.FAILED, v.verify("GET", "/sdk/v1/offerings?appUserId=u", null, 200, response))
        assertEquals(2, fetches)
        // Aynı keyId için bir dakika dolmadan yeniden okunmaz.
        now += 30_000
        served = listOf(SigningKey(vectorKeyId, vectorKey), SigningKey(rotated.keyId, rotated.publicKey))
        val again = HttpResponse(200, "{}", rotated.sign(null, "GET", "/sdk/v1/offerings?appUserId=u", 200, "{}", now))
        assertEquals(VerificationResult.FAILED, v.verify("GET", "/sdk/v1/offerings?appUserId=u", null, 200, again))
        assertEquals(2, fetches)
        // Bir dakika sonra yeniden okunur; yeni anahtar listeye eklenmiştir.
        now += 31_000
        val later = HttpResponse(200, "{}", rotated.sign(null, "GET", "/sdk/v1/offerings?appUserId=u", 200, "{}", now))
        assertEquals(VerificationResult.VERIFIED, v.verify("GET", "/sdk/v1/offerings?appUserId=u", null, 200, later))
        assertEquals(3, fetches)
        assertEquals(setOf(vectorKeyId, rotated.keyId), SigningKeyStore(store, NoopLogger).load().keys)
    }

    @Test
    fun `keys yanitinda uyumsuz anahtarlar atilir`() {
        val good = TestSigner()
        val body = JSONObject()
            .put("signatureVersion", ResponseSignature.VERSION)
            .put(
                "keys",
                org.json.JSONArray()
                    .put(JSONObject().put("keyId", good.keyId).put("algorithm", "Ed25519").put("publicKey", ResponseSignature.encodeBase64(good.publicKey)))
                    .put(JSONObject().put("keyId", "0000000000000000").put("algorithm", "Ed25519").put("publicKey", vectors.getString("publicKey")))
                    .put(JSONObject().put("keyId", vectorKeyId).put("algorithm", "RSA").put("publicKey", vectors.getString("publicKey")))
                    .put(JSONObject().put("keyId", "abc").put("algorithm", "Ed25519").put("publicKey", "AAEC")),
            ).toString()
        val keys = ResponseSignature.parseKeys(body, NoopLogger)
        assertEquals(listOf(good.keyId), keys.map { it.keyId })
    }

    @Test
    fun `gomulu anahtar dogrulamasi gecersiz girdiyi reddeder`() {
        assertEquals(vectorKeyId, ResponseSignature.parseEmbeddedKeys(listOf(vectors.getString("publicKey"))).single().keyId)
        for (bad in listOf("AAEC", "değil-base64!!")) {
            try {
                ResponseSignature.parseEmbeddedKeys(listOf(bad))
                fail("hata bekleniyordu: $bad")
            } catch (_: IllegalArgumentException) {
            }
        }
    }

    // --- SDK uçtan uca davranışı ---

    private val env = TestEnv()
    private val signer = TestSigner()

    /** Sahte sunucu: isteğin nonce'u ve yoluyla gövdeyi imzalar. */
    private fun signedResponse(status: Int, body: String, tamper: (String) -> String = { it }): (HttpRequest) -> HttpResponse = { req ->
        val uri = URI(req.url)
        val path = uri.rawPath + (uri.rawQuery?.let { "?$it" } ?: "")
        HttpResponse(status, tamper(body), signer.sign(req.headers[ResponseSignature.HEADER_NONCE], req.method, path, status, body, env.now))
    }

    @Test
    fun `informational kipte gecerli imza verified olarak isaretlenir ve nonce gonderilir`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42", signingKeys = listOf(signer.publicKeyBase64))
        env.http.fallback = signedResponse(200, Fixtures.subscriber("user_42", activeEntitlement = "premium"))
        val info = monaryo.getCustomerInfo()
        assertEquals(VerificationResult.VERIFIED, info.verification)
        val nonce = env.http.requests.single().headers[ResponseSignature.HEADER_NONCE]
        assertNotNull(nonce)
        assertEquals(16, ResponseSignature.decodeBase64(nonce!!)!!.size)
        // Önbellekten dönen değer kaydedildiği andaki sonucu taşır.
        assertEquals(VerificationResult.VERIFIED, env.create(appUserId = "user_42").getCustomerInfo().verification)
    }

    @Test
    fun `informational kipte gecersiz imza failed olur ama haklar doner`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42", signingKeys = listOf(signer.publicKeyBase64))
        env.http.fallback = signedResponse(200, Fixtures.subscriber("user_42")) {
            Fixtures.subscriber("user_42", activeEntitlement = "premium")
        }
        val info = monaryo.getCustomerInfo()
        assertEquals(VerificationResult.FAILED, info.verification)
        assertTrue(info.isEntitlementActive("premium"))
    }

    @Test
    fun `enforced kipte gecersiz imza hata uretir ve onbellek guncellenmez`() = runBlocking {
        val monaryo = env.create(
            appUserId = "user_42",
            verification = EntitlementVerificationMode.ENFORCED,
            signingKeys = listOf(signer.publicKeyBase64),
        )
        env.http.fallback = signedResponse(200, Fixtures.subscriber("user_42")) {
            Fixtures.subscriber("user_42", activeEntitlement = "premium")
        }
        try {
            monaryo.getCustomerInfo()
            fail("hata bekleniyordu")
        } catch (e: MonaryoException) {
            assertEquals(MonaryoException.SIGNATURE_VERIFICATION_FAILED, e.code)
        }
        assertNull(CustomerInfoCache(env.store, { env.now }, NoopLogger).load("user_42"))
        assertNull(monaryo.customerInfoFlow.value)

        // Teklifler de aynı kurala tabidir; imzasız yanıt reddedilir.
        env.http.fallback = null
        env.http.enqueue(200, Fixtures.OFFERINGS)
        try {
            monaryo.getOfferings()
            fail("hata bekleniyordu")
        } catch (e: MonaryoException) {
            assertEquals(MonaryoException.SIGNATURE_VERIFICATION_FAILED, e.code)
        }
    }

    @Test
    fun `enforced kipte gecerli imzali hata yaniti sunucu hatasi olarak doner`() = runBlocking {
        val monaryo = env.create(
            appUserId = "user_42",
            verification = EntitlementVerificationMode.ENFORCED,
            signingKeys = listOf(signer.publicKeyBase64),
        )
        env.http.fallback = signedResponse(404, """{"status":404,"code":"offer_not_found","trace_id":"t1"}""")
        try {
            monaryo.getOffers("premium_annual")
            fail("hata bekleniyordu")
        } catch (e: MonaryoException) {
            assertEquals(MonaryoException.OFFER_NOT_FOUND, e.code)
            assertEquals("t1", e.traceId)
        }
    }

    private fun offersError(status: Int, signed: Boolean, body: String): MonaryoException = runBlocking {
        val monaryo = env.create(
            appUserId = "user_42",
            verification = EntitlementVerificationMode.ENFORCED,
            signingKeys = listOf(signer.publicKeyBase64),
        )
        env.http.fallback = if (signed) signedResponse(status, body) else { _ -> HttpResponse(status, body) }
        try {
            monaryo.getOffers("premium_annual")
            throw AssertionError("hata bekleniyordu (HTTP $status)")
        } catch (e: MonaryoException) {
            e
        }
    }

    @Test
    fun `enforced kipte imzasiz 429 ve 5xx govdesi okunmadan gecici sunucu hatasi olur`() {
        // Gövde başka bir hata gibi davranmaya çalışır; güvenilmediği için kodu ve durumu dikkate alınmaz.
        val forged = """{"status":404,"code":"offer_not_found","trace_id":"sahte"}"""
        for (status in listOf(429, 500, 502, 503)) {
            val error = offersError(status, signed = false, body = forged)
            assertEquals(status, error.status)
            assertTrue(error.isTransient)
            assertFalse(error.code in setOf(MonaryoException.SIGNATURE_VERIFICATION_FAILED, MonaryoException.OFFER_NOT_FOUND))
            assertNull(error.traceId)
        }
    }

    @Test
    fun `enforced kipte imzasiz 5xx guvenilir onbellege doner`() = runBlocking {
        val monaryo = env.create(
            appUserId = "user_42",
            verification = EntitlementVerificationMode.ENFORCED,
            signingKeys = listOf(signer.publicKeyBase64),
        )
        env.http.fallback = signedResponse(200, Fixtures.subscriber("user_42", activeEntitlement = "premium"))
        monaryo.getCustomerInfo()
        env.http.fallback = { HttpResponse(502, "<html>Bad Gateway</html>") }
        val cached = monaryo.getCustomerInfo(forceRefresh = true)
        assertEquals(VerificationResult.VERIFIED, cached.verification)
        assertTrue(cached.isEntitlementActive("premium"))
    }

    @Test
    fun `enforced kipte imzasiz 2xx ve diger 4xx reddedilir imzali 5xx sunucu kodunu korur`() {
        for (status in listOf(200, 400, 401, 404, 409, 422)) {
            val error = offersError(status, signed = false, body = """{"status":$status,"code":"x","offers":[]}""")
            assertEquals(MonaryoException.SIGNATURE_VERIFICATION_FAILED, error.code)
        }
        val signed = offersError(503, signed = true, body = """{"status":503,"code":"store_unavailable"}""")
        assertEquals("store_unavailable", signed.code)
    }

    @Test
    fun `disabled kipte nonce gonderilmez ve sonuc notRequested olur`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42", verification = EntitlementVerificationMode.DISABLED)
        env.http.enqueue(200, Fixtures.subscriber("user_42"))
        val info = monaryo.getCustomerInfo()
        assertEquals(VerificationResult.NOT_REQUESTED, info.verification)
        assertFalse(env.http.requests.single().headers.containsKey(ResponseSignature.HEADER_NONCE))
    }

    @Test
    fun `gomulu anahtar yoksa ilk yanitta keys okunur TOFU`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        val keysBody = JSONObject().put(
            "keys",
            org.json.JSONArray().put(
                JSONObject().put("keyId", signer.keyId).put("algorithm", "Ed25519").put("publicKey", signer.publicKeyBase64),
            ),
        ).toString()
        val subscriber = signedResponse(200, Fixtures.subscriber("user_42"))
        env.http.fallback = { req ->
            if (req.url.endsWith(ResponseSignature.KEYS_PATH)) HttpResponse(200, keysBody) else subscriber(req)
        }
        assertEquals(VerificationResult.VERIFIED, monaryo.getCustomerInfo(forceRefresh = true).verification)
        assertEquals(VerificationResult.VERIFIED, monaryo.getCustomerInfo(forceRefresh = true).verification)
        val keyRequests = env.http.requests.filter { it.url.endsWith(ResponseSignature.KEYS_PATH) }
        assertEquals(1, keyRequests.size)
        assertFalse(keyRequests.single().headers.containsKey(ResponseSignature.HEADER_NONCE))
    }

    @Test
    fun `yeniden denemede her denemeye yeni nonce gider`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42", signingKeys = listOf(signer.publicKeyBase64))
        env.http.enqueue(503, null)
        env.http.fallback = signedResponse(200, Fixtures.subscriber("user_42"))
        assertEquals(VerificationResult.VERIFIED, monaryo.getCustomerInfo().verification)
        val nonces = env.http.requests.map { it.headers[ResponseSignature.HEADER_NONCE] }
        assertEquals(2, nonces.toSet().size)
    }

    @Test
    fun `dogrulama sonucu olmayan eski onbellek notRequested doner`() {
        env.store.putString("monaryo.customerInfo.appUserId", "user_42")
        env.store.putString("monaryo.customerInfo.json", Fixtures.subscriber("user_42"))
        env.store.putLong("monaryo.customerInfo.fetchedAt", env.now)
        val cached = CustomerInfoCache(env.store, { env.now }, NoopLogger).load("user_42")
        assertEquals(VerificationResult.NOT_REQUESTED, cached!!.info.verification)
    }
}

/** Testler için JDK Ed25519 anahtarıyla sunucu imzası üretir. */
internal class TestSigner {
    private val privateKey: PrivateKey
    val publicKey: ByteArray

    init {
        val pair = KeyPairGenerator.getInstance("Ed25519").generateKeyPair()
        privateKey = pair.private
        // X.509 SubjectPublicKeyInfo kodlamasının son 32 baytı ham açık anahtardır.
        publicKey = pair.public.encoded.takeLast(32).toByteArray()
    }

    val keyId: String get() = ResponseSignature.keyId(publicKey)
    val publicKeyBase64: String get() = ResponseSignature.encodeBase64(publicKey)

    fun sign(nonce: String?, method: String, pathAndQuery: String, status: Int, body: String, now: Long): Map<String, String> {
        val timestamp = now.toString()
        val message = ResponseSignature.message(keyId, nonce, method, pathAndQuery, status, timestamp, body.toByteArray())
        val signature = Signature.getInstance("Ed25519").apply {
            initSign(privateKey)
            update(message)
        }.sign()
        return mapOf(
            ResponseSignature.HEADER_SIGNATURE to ResponseSignature.encodeBase64(signature),
            ResponseSignature.HEADER_KEY_ID to keyId,
            ResponseSignature.HEADER_TIMESTAMP to timestamp,
        )
    }
}
