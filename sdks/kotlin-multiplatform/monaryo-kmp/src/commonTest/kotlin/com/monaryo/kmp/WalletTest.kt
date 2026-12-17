package com.monaryo.kmp

import com.monaryo.kmp.internal.MonaryoClient
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlin.uuid.ExperimentalUuidApi
import kotlin.uuid.Uuid

/** Oyun cüzdanı (sözleşme 3.10): doğrulama, köprü çağrıları ve yanıt çözme. */
class WalletTest {
    private val bridge = FakeNativeBridge()

    private suspend fun client(): MonaryoClient = MonaryoClient(bridge) { }.also {
        it.configure(
            MonaryoClient.configureArgs(
                apiKey = SAMPLE_PUBLIC_KEY,
                appUserId = "user_42",
                baseUrl = null,
                entitlementVerification = EntitlementVerificationMode.INFORMATIONAL,
                signingPublicKeys = emptyList(),
                useTestStore = false,
                androidConsumableProductIds = emptySet(),
            ),
        )
    }

    private fun keys(): List<String> =
        bridge.calls.filter { it.method == "spendCurrency" }.map { it.args.getValue("idempotencyKey").jsonPrimitive.content }

    @Test
    fun readsBalancesWithVerification() = runTest {
        val wallet = client().getWallet()
        assertEquals("user_42", wallet.appUserId)
        assertEquals(listOf(0L, 9_007_199_254_740_993L), wallet.balances.map { it.balance })
        assertNull(wallet.balances[0].updatedAtMillis)
        assertEquals(1_797_067_800_000L, wallet.balances[1].updatedAtMillis)
        assertEquals(VerificationResult.VERIFIED, wallet.verification)
    }

    @Test
    fun rejectsBalancesThatAreNotInt64() = runTest {
        val client = client()
        for (balance in listOf("1.5", "99999999999999999999", "\"5\"", "null")) {
            bridge.responder = { FakeNativeBridge.text(Fixtures.WALLET.replace("9007199254740993", balance)) }
            assertMonaryoError(MonaryoErrorCode.UNEXPECTED_RESPONSE) { client.getWallet() }
        }
    }

    @OptIn(ExperimentalUuidApi::class)
    @Test
    fun spendSendsNewKeyPerCall() = runTest {
        val client = client()
        val result = client.spendCurrency("gems", 50, "sword", null)
        assertEquals(300L, result.balance)
        assertEquals(-50L, result.transaction.amount)
        assertEquals(WalletTransactionReasons.SPEND, result.transaction.reason)
        assertNull(result.transaction.store)
        val args = bridge.lastCall("spendCurrency").args
        assertEquals(setOf("currency", "amount", "reference", "idempotencyKey"), args.keys)
        assertEquals(JsonPrimitive(50L), args["amount"])
        client.spendCurrency("gems", 50, null, null)
        assertTrue("reference" !in bridge.lastCall("spendCurrency").args)
        val (first, second) = keys()
        Uuid.parse(first)
        assertNotEquals(first, second)
    }

    @Test
    fun ambiguousFailureExposesKeyForRetry() = runTest {
        val client = client()
        bridge.responder = { FakeNativeBridge.failure("network_error") }
        val error = assertMonaryoError(MonaryoErrorCode.NETWORK_ERROR) { client.spendCurrency("gems", 50, null, null) }
        assertTrue(error.isRetryable)
        assertEquals(keys().single(), error.idempotencyKey)
        bridge.responder = { FakeNativeBridge.text("{}") }
        val malformed = assertMonaryoError(MonaryoErrorCode.UNEXPECTED_RESPONSE) {
            client.spendCurrency("gems", 50, null, error.idempotencyKey)
        }
        assertEquals(error.idempotencyKey, malformed.idempotencyKey)
        assertEquals(1, keys().distinct().size)
    }

    @Test
    fun serverCodesAreKept() = runTest {
        val client = client()
        val codes = mapOf(
            MonaryoErrorCode.INSUFFICIENT_BALANCE to 409,
            MonaryoErrorCode.IDEMPOTENCY_KEY_REUSED to 409,
            MonaryoErrorCode.CLIENT_SPEND_DISABLED to 403,
            MonaryoErrorCode.CURRENCY_NOT_FOUND to 404,
            MonaryoErrorCode.BALANCE_LIMIT_EXCEEDED to 409,
        )
        for ((code, status) in codes) {
            bridge.responder = { Reply.Failure(buildJsonObject { put("code", code); put("message", "ret"); put("status", status) }) }
            val error = assertMonaryoError(code) { client.spendCurrency("gems", 50, null, "order-1") }
            assertEquals(status, error.status)
            assertEquals("order-1", error.idempotencyKey)
        }
    }

    @Test
    fun invalidInputNeverReachesBridge() = runTest {
        val client = client()
        val before = bridge.calls.size
        for (amount in listOf(0L, -1L, 1_000_000_001L)) {
            val error = assertMonaryoError(MonaryoErrorCode.VALIDATION_FAILED) { client.spendCurrency("gems", amount, null, null) }
            assertEquals(mapOf("amount" to "invalid"), error.fields)
        }
        for (key in listOf("", " a", "ş", "a\nb", "x".repeat(201))) {
            val error = assertMonaryoError(MonaryoErrorCode.VALIDATION_FAILED) { client.spendCurrency("gems", 1, null, key) }
            assertEquals(mapOf("Idempotency-Key" to "invalid"), error.fields)
        }
        val page = assertMonaryoError(MonaryoErrorCode.VALIDATION_FAILED) { client.getWalletTransactions(" ", 201, "") }
        assertEquals(setOf("currency", "limit", "cursor"), page.fields.keys)
        assertEquals(before, bridge.calls.size)
    }

    @Test
    fun pagesHistoryAndKeepsUnknownReason() = runTest {
        val client = client()
        bridge.responder = {
            FakeNativeBridge.text(
                """{"transactions":[{"id":"t2","currency":"gems","amount":100,"reason":"season_bonus","balanceAfter":400,
                "store":"apple","storeTransactionId":"2000","createdAt":"2026-12-12T09:31:00Z"}],"nextCursor":"17","verification":"failed"}""",
            )
        }
        val first = client.getWalletTransactions("gems", 1, null)
        assertEquals("season_bonus", first.transactions.single().reason)
        assertEquals(Store.APPLE, first.transactions.single().store)
        assertEquals(VerificationResult.FAILED, first.verification)
        bridge.responder = { FakeNativeBridge.defaultReply(it) }
        val second = client.getWalletTransactions("gems", 1, first.nextCursor)
        assertNull(second.nextCursor)
        assertEquals("""{"currency":"gems","limit":1,"cursor":"17"}""", bridge.lastCall("getWalletTransactions").args.toString())
    }
}
