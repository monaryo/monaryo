package com.monaryo.capacitor

import com.monaryo.EntitlementVerificationMode
import com.monaryo.FlowPresentationResult
import com.monaryo.FlowResult
import com.monaryo.FlowStatus
import com.monaryo.MonaryoException
import com.monaryo.OfferKind
import com.monaryo.PresentationResult
import com.monaryo.Store
import com.monaryo.StoreOffer
import com.monaryo.VerificationResult
import com.monaryo.Wallet
import com.monaryo.WalletBalance
import com.monaryo.WalletOperation
import com.monaryo.WalletTransaction
import com.monaryo.WalletTransactionPage
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.util.Date

class BridgeJsonTest {
    @Test
    fun cuzdanYanitlariSozlesmeBicimindeKodlanir() {
        val transaction = WalletTransaction(
            id = "t1", currency = "gems", amount = -50, reason = "season_bonus", balanceAfter = 9_007_199_254_740_993,
            reference = "sword", createdAt = Date(0),
        )
        val operation = BridgeJson.walletOperation(WalletOperation("user_42", transaction, 300, VerificationResult.VERIFIED))
        assertEquals(300L, operation.getJSONObject("balance").getLong("balance"))
        assertEquals("gems", operation.getJSONObject("balance").getString("currency"))
        assertEquals("verified", operation.getString("verification"))
        val json = operation.getJSONObject("transaction")
        assertEquals("season_bonus", json.getString("reason"))
        assertEquals(9_007_199_254_740_993L, json.getLong("balanceAfter"))
        assertEquals("1970-01-01T00:00:00Z", json.getString("createdAt"))
        assertFalse(json.has("store"))

        val wallet = BridgeJson.wallet(Wallet("user_42", listOf(WalletBalance("gems", "Gems", 0))))
        assertFalse(wallet.getJSONArray("balances").getJSONObject(0).has("updatedAt"))
        val page = BridgeJson.walletTransactionPage(WalletTransactionPage(listOf(transaction.copy(store = Store.GOOGLE)), nextCursor = "17"))
        assertEquals("google", page.getJSONArray("transactions").getJSONObject(0).getString("store"))
        assertEquals("17", page.getString("nextCursor"))
    }

    @Test
    fun testStorePaketiFiyatsizYazilir() {
        val json = BridgeJson.packageJson(
            identifier = "\$annual",
            productId = "premium_annual",
            details = null,
            priceMicros = 0,
            formattedPrice = "",
            currencyCode = "",
            billingPeriod = "P1Y",
            basePlanId = null,
            isTestStoreProduct = true,
        )
        val product = json.getJSONObject("product")
        assertEquals("\$annual", json.getString("identifier"))
        assertEquals("premium_annual", product.getString("identifier"))
        assertEquals("premium_annual", product.getString("title"))
        assertEquals("", product.getString("priceString"))
        assertEquals(0L, product.getLong("priceMicros"))
        assertFalse(product.has("currencyCode"))
        assertEquals("P1Y", product.getString("subscriptionPeriod"))
        assertTrue(product.getBoolean("isTestStoreProduct"))
    }

    @Test
    fun magazaPaketiFiyatiniKorur() {
        val product = BridgeJson.packageJson(
            identifier = "\$monthly",
            productId = "premium_monthly",
            details = "Aylık" to "Bütün özellikler",
            priceMicros = 59_990_000,
            formattedPrice = "₺59,99",
            currencyCode = "TRY",
            billingPeriod = "P1M",
            basePlanId = "monthly-base",
            isTestStoreProduct = false,
        ).getJSONObject("product")
        assertEquals("Aylık", product.getString("title"))
        assertEquals(59.99, product.getDouble("price"), 0.0001)
        assertEquals("TRY", product.getString("currencyCode"))
        assertEquals("monthly-base", product.getString("basePlanId"))
        assertFalse(product.getBoolean("isTestStoreProduct"))
    }

    @Test
    fun islemKimligiSirasiylaSecilir() {
        assertEquals("GPA.1", BridgeJson.transactionIdentifier("GPA.1", "jeton", null))
        assertEquals("jeton", BridgeJson.transactionIdentifier("", "jeton", null))
        assertEquals("test_Q2x", BridgeJson.transactionIdentifier(null, null, "test_Q2x"))
        assertEquals("", BridgeJson.transactionIdentifier(null, null, null))
    }

    @Test
    fun teklifSozlesmeBiciminde() {
        val offer = StoreOffer(
            store = Store.GOOGLE,
            kind = OfferKind.OFFER_CODE,
            productId = "premium_annual",
            offerIdentifier = "SPRING",
            displayName = "Bahar",
            isEligible = true,
            requiresSignature = false,
            code = "SPRING2026",
            redemptionUrl = "https://play.google.com/redeem?code=SPRING2026",
        )
        val json = BridgeJson.offer(offer)
        assertEquals("google", json.getString("store"))
        assertEquals("offer_code", json.getString("kind"))
        assertEquals("premium_annual", json.getString("productId"))
        assertTrue(json.getBoolean("eligible"))
        assertEquals("https://play.google.com/redeem?code=SPRING2026", json.getString("redemptionUrl"))

        assertTrue(OfferReference("google", "offer_code", "premium_annual", "SPRING").matches(offer))
        assertFalse(OfferReference("apple", "offer_code", "premium_annual", "SPRING").matches(offer))
        assertFalse(OfferReference("", "", "", "").matches(offer))
    }

    @Test
    fun sunumSonuclari() {
        assertEquals("cancelled", BridgeJson.presentation(PresentationResult.Cancelled).getString("result"))
        val error = BridgeJson.presentationError(BridgeFailure("paywall_not_available", "paywall yok", status = 404))
        assertEquals("error", error.getString("result"))
        assertEquals("paywall_not_available", error.getJSONObject("error").getString("code"))
        assertEquals("paywall yok", error.getJSONObject("error").getString("message"))
        assertEquals(404, error.getJSONObject("error").getInt("status"))
    }

    @Test
    fun akisSonuclari() {
        val completed = BridgeJson.flow(
            FlowPresentationResult.Finished(
                FlowResult(FlowStatus.COMPLETED, linkedMapOf("goal" to listOf("work"), "topics" to listOf("notes", "habits")), "offer"),
            ),
        )
        assertEquals("completed", completed.getString("status"))
        assertEquals("offer", completed.getString("lastScreenId"))
        assertEquals("work", completed.getJSONObject("answers").getJSONArray("goal").getString(0))
        assertEquals(2, completed.getJSONObject("answers").getJSONArray("topics").length())
        assertEquals("habits", completed.getJSONObject("answers").getJSONArray("topics").getString(1))
        assertFalse(completed.has("error"))

        // Akış daha yüklenirken kapatıldıysa son ekran yoktur.
        val dismissed = BridgeJson.flow(FlowPresentationResult.Finished(FlowResult(FlowStatus.DISMISSED, emptyMap(), null)))
        assertEquals("dismissed", dismissed.getString("status"))
        assertEquals(0, dismissed.getJSONObject("answers").length())
        assertFalse(dismissed.has("lastScreenId"))

        val error = BridgeJson.flow(
            FlowPresentationResult.Error(MonaryoException(MonaryoException.FLOW_NOT_FOUND, "Akış yayında değil.", status = 404, traceId = "t1")),
        )
        assertEquals("error", error.getString("status"))
        assertEquals(0, error.getJSONObject("answers").length())
        assertEquals("flow_not_found", error.getJSONObject("error").getString("code"))
        assertEquals("Akış yayında değil.", error.getJSONObject("error").getString("message"))
        assertEquals(404, error.getJSONObject("error").getInt("status"))
        assertEquals("t1", error.getJSONObject("error").getString("traceId"))
    }

    @Test
    fun paywallDegiskenleriBosDegerleriAtlar() {
        assertEquals(mapOf("firstName" to "Ada"), BridgeJson.paywallVariables("""{"firstName":"Ada","plan":null}"""))
        try {
            BridgeJson.paywallVariables("[]")
            fail("nesne olmayan girdi reddedilmeliydi")
        } catch (e: MonaryoException) {
            assertEquals(MonaryoException.VALIDATION_FAILED, e.code)
        }
    }

    @Test
    fun dogrulamaKipiCozumlenir() {
        assertEquals(EntitlementVerificationMode.INFORMATIONAL, MonaryoPlugin.verificationMode(null))
        assertEquals(EntitlementVerificationMode.DISABLED, MonaryoPlugin.verificationMode("disabled"))
        assertEquals(EntitlementVerificationMode.ENFORCED, MonaryoPlugin.verificationMode("enforced"))
        try {
            MonaryoPlugin.verificationMode("strict")
            fail("geçersiz kip reddedilmeliydi")
        } catch (e: MonaryoException) {
            assertEquals("configuration_error", e.code)
        }
    }
}
