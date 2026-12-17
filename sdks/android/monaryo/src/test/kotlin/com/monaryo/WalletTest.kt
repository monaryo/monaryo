package com.monaryo

import com.monaryo.internal.HttpRequest
import com.monaryo.internal.HttpResponse
import com.monaryo.internal.ResponseSignature
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.net.URI
import java.util.UUID

/** Oyun cüzdanı (sözleşme 3.10). */
class WalletTest {
    private val env = TestEnv()
    private val base = "https://api.test.monaryo.com/sdk/v1/subscribers/user_42/wallet"

    private fun monaryo() = env.create(appUserId = "user_42", verification = EntitlementVerificationMode.DISABLED)

    private fun keys() = env.http.requests.map { it.headers["Idempotency-Key"] }

    private fun failure(block: suspend () -> Unit): MonaryoException = runBlocking {
        try {
            block()
        } catch (e: MonaryoException) {
            return@runBlocking e
        }
        throw AssertionError("hata bekleniyordu")
    }

    @Test
    fun `bakiyeleri 64 bit okur ve ag yoksa eski degeri dondurmez`() = runBlocking {
        env.http.enqueue(200, WALLET)
        val monaryo = monaryo()
        val wallet = monaryo.getWallet()
        assertEquals("user_42", wallet.appUserId)
        assertEquals(listOf(0L, 9_007_199_254_740_993L), wallet.balances.map { it.balance })
        assertNull(wallet.balances[0].updatedAt)
        assertNotNull(wallet.balances[1].updatedAt)
        assertEquals(VerificationResult.NOT_REQUESTED, wallet.verification)
        assertEquals("GET", env.http.requests.single().method)
        assertEquals(base, env.http.requests.single().url)
        repeat(3) { env.http.enqueueIOException() }
        assertEquals(MonaryoException.NETWORK_ERROR, failure { monaryo.getWallet() }.code)
    }

    @Test
    fun `tamsayi olmayan ya da tasan bakiye reddedilir`() {
        for (bad in listOf("1.5", "\"12\"", "99999999999999999999")) {
            env.http.enqueue(200, WALLET.replace("9007199254740993", bad))
            assertEquals(bad, MonaryoException.INVALID_RESPONSE, failure { monaryo().getWallet() }.code)
        }
    }

    @Test
    fun `harcama govdesi yeni anahtar ve sonuc`() = runBlocking {
        env.http.enqueue(200, OPERATION)
        env.http.enqueue(200, OPERATION)
        val monaryo = monaryo()
        val result = monaryo.spendCurrency("gems", 50, reference = "sword")
        assertEquals(300L, result.balance)
        assertEquals(-50L, result.transaction.amount)
        assertEquals(WalletTransactionReasons.SPEND, result.transaction.reason)
        assertNull(result.transaction.store)
        monaryo.spendCurrency("gems", 50)
        val first = env.http.requests[0]
        assertEquals("POST", first.method)
        assertEquals("$base/spend", first.url)
        val body = JSONObject(first.body!!)
        assertEquals("gems", body.getString("currency"))
        assertEquals(50, body.getInt("amount"))
        assertEquals("sword", body.getString("reference"))
        assertFalse(JSONObject(env.http.requests[1].body!!).has("reference"))
        UUID.fromString(keys()[0])
        assertNotEquals(keys()[0], keys()[1])
    }

    @Test
    fun `5xx ve ag hatasinda ayni anahtarla yeniden dener`() = runBlocking {
        env.http.enqueue(503, null)
        env.http.enqueueIOException()
        env.http.enqueue(200, OPERATION)
        monaryo().spendCurrency("gems", 50)
        assertEquals(3, keys().size)
        assertEquals(1, keys().toSet().size)
    }

    @Test
    fun `belirsiz sonucta anahtar hatadan okunur ve yinelenir`() = runBlocking {
        val outcomes = listOf<Pair<String, () -> Unit>>(
            MonaryoException.NETWORK_ERROR to { repeat(3) { env.http.enqueueIOException() } },
            MonaryoException.UNKNOWN_ERROR to { repeat(3) { env.http.enqueue(503, null) } },
            MonaryoException.INVALID_RESPONSE to { env.http.enqueue(200, "{}") },
        )
        for ((code, prepare) in outcomes) {
            env.http.requests.clear()
            prepare()
            val monaryo = monaryo()
            val error = failure { monaryo.spendCurrency("gems", 50) }
            assertEquals(code, error.code)
            assertEquals(keys()[0], error.idempotencyKey)
            env.http.enqueue(200, OPERATION)
            monaryo.spendCurrency("gems", 50, idempotencyKey = error.idempotencyKey)
            assertEquals(error.idempotencyKey, keys().last())
        }
    }

    @Test
    fun `sunucu ret kodlari yeniden denenmeden tasinir`() {
        for ((status, code) in listOf(
            409 to MonaryoException.INSUFFICIENT_BALANCE,
            403 to MonaryoException.CLIENT_SPEND_DISABLED,
            404 to MonaryoException.CURRENCY_NOT_FOUND,
            409 to MonaryoException.IDEMPOTENCY_KEY_REUSED,
        )) {
            env.http.requests.clear()
            env.http.enqueue(status, """{ "status": $status, "code": "$code", "trace_id": "t1" }""")
            val error = failure { monaryo().spendCurrency("gems", 50, idempotencyKey = "order-1") }
            assertEquals(code, error.code)
            assertEquals(status, error.status)
            assertEquals("order-1", error.idempotencyKey)
            assertEquals(1, env.http.requests.size)
        }
    }

    @Test
    fun `gecersiz girdi istek gonderilmeden reddedilir`() {
        val monaryo = monaryo()
        for (amount in listOf(0L, -1L, 1_000_000_001L)) {
            val error = failure { monaryo.spendCurrency("gems", amount) }
            assertEquals(MonaryoException.VALIDATION_FAILED, error.code)
            assertNull(error.status)
            assertEquals(mapOf("amount" to "invalid"), error.fields)
        }
        for (key in listOf("", " a", "ş", "a\nb", "x".repeat(201))) {
            assertEquals(mapOf("Idempotency-Key" to "invalid"), failure { monaryo.spendCurrency("gems", 1, idempotencyKey = key) }.fields)
        }
        assertEquals(setOf("currency"), failure { monaryo.spendCurrency(" ", 1) }.fields.keys)
        assertEquals(setOf("limit"), failure { monaryo.getWalletTransactions(limit = 201) }.fields.keys)
        assertTrue(env.http.requests.isEmpty())
    }

    @Test
    fun `islem gecmisi sayfalanir ve bilinmeyen reason ham degeriyle korunur`() = runBlocking {
        env.http.enqueue(
            200,
            """{ "transactions": [ { "id": "t2", "currency": "gems", "amount": 100, "reason": "season_bonus", "balanceAfter": 400,
                "store": "google", "storeTransactionId": "GPA.1", "createdAt": "2026-12-12T09:31:00Z" } ], "nextCursor": "17" }""",
        )
        env.http.enqueue(200, """{ "transactions": [] }""")
        val monaryo = monaryo()
        val first = monaryo.getWalletTransactions(currency = "gems", limit = 1)
        assertEquals("season_bonus", first.transactions.single().reason)
        assertEquals(Store.GOOGLE, first.transactions.single().store)
        assertEquals("17", first.nextCursor)
        val second = monaryo.getWalletTransactions(currency = "gems", limit = 1, cursor = first.nextCursor)
        assertTrue(second.transactions.isEmpty())
        assertNull(second.nextCursor)
        assertEquals(
            listOf("$base/transactions?currency=gems&limit=1", "$base/transactions?currency=gems&limit=1&cursor=17"),
            env.http.requests.map { it.url },
        )
    }

    @Test
    fun `imza gecerliyse verified degistirilmisse enforced kipte reddedilir`() = runBlocking {
        val signer = TestSigner()
        fun signed(body: (HttpRequest) -> String, tamper: (String) -> String = { it }): (HttpRequest) -> HttpResponse = { req ->
            val uri = URI(req.url)
            val path = uri.rawPath + (uri.rawQuery?.let { "?$it" } ?: "")
            val text = body(req)
            HttpResponse(200, tamper(text), signer.sign(req.headers[ResponseSignature.HEADER_NONCE], req.method, path, 200, text, env.now))
        }
        fun client(mode: EntitlementVerificationMode) =
            env.create(appUserId = "user_42", verification = mode, signingKeys = listOf(signer.publicKeyBase64))

        env.http.fallback = signed({ req ->
            when {
                req.method == "POST" -> OPERATION
                "/transactions" in req.url -> """{ "transactions": [] }"""
                else -> WALLET
            }
        })
        val enforced = client(EntitlementVerificationMode.ENFORCED)
        assertEquals(VerificationResult.VERIFIED, enforced.getWallet().verification)
        assertEquals(VerificationResult.VERIFIED, enforced.spendCurrency("gems", 50).verification)
        assertEquals(VerificationResult.VERIFIED, enforced.getWalletTransactions(limit = 5).verification)

        env.http.fallback = signed({ OPERATION }, tamper = { it.replace("300", "999") })
        val error = failure { enforced.spendCurrency("gems", 50) }
        assertEquals(MonaryoException.SIGNATURE_VERIFICATION_FAILED, error.code)
        assertNotNull(error.idempotencyKey)
        val informational = client(EntitlementVerificationMode.INFORMATIONAL)
        assertEquals(VerificationResult.FAILED, informational.spendCurrency("gems", 50).verification)
    }

    private companion object {
        val WALLET = """
            { "appUserId": "user_42", "balances": [
              { "currency": "coins", "name": "Altın", "balance": 0, "updatedAt": null },
              { "currency": "gems", "name": "Gems", "balance": 9007199254740993, "updatedAt": "2026-12-12T09:30:00Z" } ] }
        """.trimIndent()
        val OPERATION = """
            { "appUserId": "user_42", "transaction": { "id": "t1", "currency": "gems", "amount": -50, "reason": "spend",
              "balanceAfter": 300, "reference": "sword", "createdAt": "2026-12-12T09:31:00Z" },
              "balance": { "currency": "gems", "balance": 300 } }
        """.trimIndent()
    }
}
