@file:OptIn(InternalMonaryoApi::class)

package com.monaryo

import com.monaryo.amazon.AmazonBillingException
import com.monaryo.amazon.AmazonPurchaseFailure
import com.monaryo.amazon.AmazonPurchaseOutcome
import com.monaryo.amazon.InternalMonaryoApi
import com.monaryo.internal.BillingErrors
import com.monaryo.internal.ProductType
import com.monaryo.internal.PurchaseFlowResult
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/** Sözleşme 7.5: `code` değişmez; mağaza hataları `failureReason` ve `storeCode` taşır. */
class PurchaseFailureReasonTest {

    private data class Expected(val responseCode: Int, val code: String, val reason: String, val storeCode: String)

    /** Play Billing 8 `BillingResponseCode` değerlerinin tamamı (OK hariç) ve tanınmayan bir kod. */
    private val google = listOf(
        Expected(-3, MonaryoException.STORE_PROBLEM, "store_unavailable", "SERVICE_TIMEOUT(-3)"),
        Expected(-2, MonaryoException.BILLING_UNAVAILABLE, "feature_not_supported", "FEATURE_NOT_SUPPORTED(-2)"),
        Expected(-1, MonaryoException.STORE_PROBLEM, "store_unavailable", "SERVICE_DISCONNECTED(-1)"),
        Expected(1, MonaryoException.PURCHASE_CANCELLED, "cancelled", "USER_CANCELED(1)"),
        Expected(2, MonaryoException.STORE_PROBLEM, "store_unavailable", "SERVICE_UNAVAILABLE(2)"),
        Expected(3, MonaryoException.BILLING_UNAVAILABLE, "billing_unavailable", "BILLING_UNAVAILABLE(3)"),
        Expected(4, MonaryoException.PRODUCT_NOT_AVAILABLE, "product_not_available", "ITEM_UNAVAILABLE(4)"),
        Expected(5, MonaryoException.STORE_PROBLEM, "developer_error", "DEVELOPER_ERROR(5)"),
        Expected(6, MonaryoException.STORE_PROBLEM, "store_problem", "ERROR(6)"),
        Expected(7, MonaryoException.PRODUCT_ALREADY_OWNED, "product_already_owned", "ITEM_ALREADY_OWNED(7)"),
        Expected(8, MonaryoException.STORE_PROBLEM, "product_not_owned", "ITEM_NOT_OWNED(8)"),
        Expected(12, MonaryoException.STORE_PROBLEM, "network_error", "NETWORK_ERROR(12)"),
        Expected(99, MonaryoException.STORE_PROBLEM, "store_problem", "UNKNOWN(99)"),
    )

    @Test
    fun `her Play yanit kodu sozlesmedeki nedene eslenir ve code degismez`() {
        for (expected in google) {
            val error = BillingErrors.toException(expected.responseCode, "debug ayrıntısı")
            assertEquals("code ${expected.responseCode}", expected.code, error.code)
            assertEquals("reason ${expected.responseCode}", expected.reason, error.failureReason)
            assertEquals("storeCode ${expected.responseCode}", expected.storeCode, error.storeCode)
        }
        assertTrue(BillingErrors.toException(1, null) is MonaryoException.PurchaseCancelled)
    }

    @Test
    fun `Play ayrinti kodu nedeni belirler ve ham koda eklenir`() {
        val declined = BillingErrors.toException(3, "debug", 1)
        assertEquals(MonaryoException.BILLING_UNAVAILABLE, declined.code)
        assertEquals("insufficient_funds", declined.failureReason)
        assertEquals("BILLING_UNAVAILABLE(3)/PAYMENT_DECLINED_DUE_TO_INSUFFICIENT_FUNDS(1)", declined.storeCode)

        val ineligible = BillingErrors.toException(6, "debug", 2)
        assertEquals(MonaryoException.STORE_PROBLEM, ineligible.code)
        assertEquals("offer_not_eligible", ineligible.failureReason)
        assertEquals("ERROR(6)/USER_INELIGIBLE(2)", ineligible.storeCode)

        // Tanınmayan ayrıntı nedeni değiştirmez ama ham kodda kalır; sunucunun 80 karakter sınırı aşılmaz.
        val unknown = BillingErrors.toException(2, "debug", 99)
        assertEquals("store_unavailable", unknown.failureReason)
        assertEquals("SERVICE_UNAVAILABLE(2)/UNKNOWN(99)", unknown.storeCode)
        for (response in google) {
            assertTrue(BillingErrors.storeCode(response.responseCode, 1).length <= 80)
        }
    }

    @Test
    fun `ham magaza kodu hata iletisini tasimaz ve sunucunun kabul ettigi bicimdedir`() {
        val printable = Regex("^[ -~]{1,80}$")
        for (expected in google) {
            val error = BillingErrors.toException(expected.responseCode, "Kullanıcı ali@example.com için hata")
            assertTrue(printable.matches(error.storeCode!!))
            assertTrue("example.com" !in error.storeCode!!)
            assertTrue(Regex("^[a-z][a-z0-9_]{1,47}$").matches(error.failureReason!!))
        }
    }

    @Test
    fun `nedenler genel sabitlerle aynidir`() {
        assertEquals(
            listOf(
                "cancelled", "pending", "network_error", "store_unavailable", "billing_unavailable", "insufficient_funds",
                "feature_not_supported", "product_not_available", "product_already_owned", "product_not_owned", "offer_not_eligible", "offer_invalid",
                "not_entitled", "developer_error", "store_problem",
            ),
            listOf(
                PurchaseFailureReason.CANCELLED, PurchaseFailureReason.PENDING, PurchaseFailureReason.NETWORK_ERROR,
                PurchaseFailureReason.STORE_UNAVAILABLE, PurchaseFailureReason.BILLING_UNAVAILABLE,
                PurchaseFailureReason.INSUFFICIENT_FUNDS,
                PurchaseFailureReason.FEATURE_NOT_SUPPORTED, PurchaseFailureReason.PRODUCT_NOT_AVAILABLE,
                PurchaseFailureReason.PRODUCT_ALREADY_OWNED, PurchaseFailureReason.PRODUCT_NOT_OWNED,
                PurchaseFailureReason.OFFER_NOT_ELIGIBLE, PurchaseFailureReason.OFFER_INVALID, PurchaseFailureReason.NOT_ENTITLED,
                PurchaseFailureReason.DEVELOPER_ERROR, PurchaseFailureReason.STORE_PROBLEM,
            ),
        )
    }

    @Test
    fun `iptal ve bekleme hatalari nedeni kendiliginden tasir, magaza disi hatalar tasimaz`() {
        assertEquals("cancelled", MonaryoException.PurchaseCancelled().failureReason)
        assertNull(MonaryoException.PurchaseCancelled().storeCode)
        assertEquals("pending", MonaryoException.PurchasePending().failureReason)
        val server = MonaryoException(MonaryoException.STORE_VERIFICATION_FAILED, "reddedildi", status = 422)
        assertNull(server.failureReason)
        assertNull(server.storeCode)
        assertNull(MonaryoException.NetworkError(null).failureReason)
    }

    @Test
    fun `satin alma akisindaki Play hatasi nedeni ve ham kodu tasir`() = runBlocking {
        val env = TestEnv()
        env.billing.products = mapOf(
            ProductType.SUBS to listOf(PlayObjects.subscription("premium_annual", Triple("annual-base", "₺599,99", 599_990_000L))),
        )
        val monaryo = env.create(appUserId = "user_42")
        env.http.enqueue(200, Fixtures.OFFERINGS)
        val annual = monaryo.getOfferings().current!!.annual!!

        env.billing.nextFlowResult = PurchaseFlowResult.Failed(2, "servis yok")
        val unavailable = assertThrows(MonaryoException::class.java) { runBlocking { monaryo.purchase(fakeActivity(), annual) } }
        assertEquals(MonaryoException.STORE_PROBLEM, unavailable.code)
        assertEquals("store_unavailable", unavailable.failureReason)
        assertEquals("SERVICE_UNAVAILABLE(2)", unavailable.storeCode)

        env.billing.nextFlowResult = PurchaseFlowResult.Cancelled
        val cancelled = assertThrows(MonaryoException.PurchaseCancelled::class.java) {
            runBlocking { monaryo.purchase(fakeActivity(), annual) }
        }
        assertEquals("cancelled", cancelled.failureReason)
        assertEquals("USER_CANCELED(1)", cancelled.storeCode)

        env.billing.nextFlowResult =
            PurchaseFlowResult.Success(listOf(PlayObjects.purchase("premium_annual", "tok", pending = true)))
        val pending = assertThrows(MonaryoException.PurchasePending::class.java) {
            runBlocking { monaryo.purchase(fakeActivity(), annual) }
        }
        assertEquals("pending", pending.failureReason)
    }

    @Test
    fun `Amazon durumlari uyan nedenlere eslenir ve code degismez`() {
        val offerings = """
            { "currentOfferingId": "default", "offerings": [ { "identifier": "default", "packages": [
              { "identifier": "${'$'}monthly", "platformProductIds": { "amazon": "gold_monthly" } } ] } ] }
        """.trimIndent()
        val cases = listOf(
            Triple(AmazonPurchaseFailure.FAILED, MonaryoException.PURCHASE_CANCELLED, "cancelled"),
            Triple(AmazonPurchaseFailure.PENDING, MonaryoException.PURCHASE_PENDING, "pending"),
            Triple(AmazonPurchaseFailure.INVALID_SKU, MonaryoException.PRODUCT_NOT_AVAILABLE, "product_not_available"),
            Triple(AmazonPurchaseFailure.ALREADY_PURCHASED, MonaryoException.PRODUCT_ALREADY_OWNED, "product_already_owned"),
            Triple(AmazonPurchaseFailure.NOT_SUPPORTED, MonaryoException.BILLING_UNAVAILABLE, "store_problem"),
            Triple(AmazonPurchaseFailure.INACTIVE_BASE_SUBSCRIPTION, MonaryoException.NO_ACTIVE_SUBSCRIPTION, "store_problem"),
            Triple(AmazonPurchaseFailure.INVALID_REQUEST, MonaryoException.STORE_PROBLEM, "store_problem"),
        )
        assertEquals(AmazonPurchaseFailure.entries.toSet(), cases.map { it.first }.toSet())
        val env = TestEnv()
        env.amazon.products = listOf(FakeAmazonClient.subscription("gold_monthly", "$9.99"))
        val sdk = env.create(appUserId = "u1", billingStore = Store.AMAZON)
        env.http.enqueue(200, offerings)
        val monthly = runBlocking { sdk.getOfferings().current!!.monthly!! }
        for ((failure, code, reason) in cases) {
            env.amazon.outcome = AmazonPurchaseOutcome.Failed(failure)
            val error = assertThrows(MonaryoException::class.java) { runBlocking { sdk.purchase(fakeActivity(), monthly) } }
            assertEquals(failure.name, code, error.code)
            assertEquals(failure.name, reason, error.failureReason)
            assertEquals(failure.name, error.storeCode)
        }

        env.amazon.queryError = AmazonBillingException(notSupported = false, "Amazon kullanıcı bilgisi alınamadı (FAILED).", "FAILED")
        val query = assertThrows(MonaryoException::class.java) { runBlocking { sdk.restorePurchases() } }
        assertEquals(MonaryoException.STORE_PROBLEM, query.code)
        assertEquals("store_problem", query.failureReason)
        assertEquals("FAILED", query.storeCode)
        // Modülün eski sürümü ham durumu vermez; neden yine dolar.
        env.amazon.queryError = AmazonBillingException(notSupported = true, "yok")
        val unsupported = assertThrows(MonaryoException::class.java) { runBlocking { sdk.restorePurchases() } }
        assertEquals(MonaryoException.BILLING_UNAVAILABLE, unsupported.code)
        assertEquals("store_problem", unsupported.failureReason)
        assertNull(unsupported.storeCode)
    }
}
