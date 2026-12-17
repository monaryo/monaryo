package com.monaryo.unity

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
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Date
import java.util.Locale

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
    fun teklifSozlesmeBicimindeKodlanirVeGeriCozulur() {
        val offer = StoreOffer(
            store = Store.GOOGLE,
            kind = OfferKind.OFFER_CODE,
            productId = "premium_annual",
            offerIdentifier = "basin",
            displayName = "Basın",
            isEligible = true,
            requiresSignature = false,
            code = "BASIN2026",
            redemptionUrl = "https://play.google.com/redeem?code=BASIN2026",
        )
        val json = BridgeJson.offers(listOf(offer)).getJSONArray("offers").getJSONObject(0)
        assertEquals("google", json.getString("store"))
        assertEquals("offer_code", json.getString("kind"))
        assertEquals("premium_annual", json.getString("productId"))
        assertTrue(json.getBoolean("eligible"))
        assertEquals(offer, BridgeJson.offer(json))
    }

    @Test
    fun bilinmeyenTurVeBosAlanlarGuvenliCozulur() {
        val offer = BridgeJson.offer(
            JSONObject("""{"store":"apple","kind":"gelecek","productId":"p","offerIdentifier":"o","code":null,"redemptionUrl":""}"""),
        )
        assertEquals(Store.APPLE, offer.store)
        assertEquals(OfferKind.UNKNOWN, offer.kind)
        assertFalse(offer.isEligible)
        assertNull(offer.code)
        assertNull(offer.redemptionUrl)
    }

    @Test(expected = MonaryoException::class)
    fun eksikTeklifKimligiReddedilir() {
        BridgeJson.offer(JSONObject("""{"store":"google","kind":"developer_offer","productId":"p"}"""))
    }

    @Test
    fun customerCenterSecenekleriCozulur() {
        val options = BridgeJson.customerCenterOptions(
            JSONObject("""{"supportEmail":"destek@ornek.com","supportUrl":null,"localeOverride":"tr-TR","strings":{"title":"Aboneliğim"}}"""),
        )
        assertEquals("destek@ornek.com", options.supportEmail)
        assertNull(options.supportUrl)
        assertEquals(Locale.forLanguageTag("tr-TR"), options.localeOverride)
        assertEquals(mapOf("title" to "Aboneliğim"), options.strings)
        assertNull(BridgeJson.customerCenterOptions(null).supportEmail)
    }

    @Test
    fun kapatmaSonucuEkranaGoreAdlandirilir() {
        assertEquals("cancelled", BridgeJson.presentationResult(PresentationResult.Cancelled).getString("type"))
        assertEquals("dismissed", BridgeJson.presentationResult(PresentationResult.Cancelled, customerCenter = true).getString("type"))
    }

    @Test
    fun akisSonucuTurYanitVeSonEkranTasir() {
        val completed = BridgeJson.flowResult(
            FlowResult(FlowStatus.COMPLETED, mapOf("goal" to listOf("work"), "topics" to listOf("notes", "habits")), "offer"),
        )
        assertEquals("completed", completed.getString("type"))
        assertEquals("offer", completed.getString("lastScreenId"))
        assertEquals("work", completed.getJSONObject("answers").getJSONArray("goal").getString(0))
        assertEquals(2, completed.getJSONObject("answers").getJSONArray("topics").length())

        // Akış yüklenirken kapatıldıysa son ekran yoktur.
        val dismissed = BridgeJson.flowResult(FlowResult(FlowStatus.DISMISSED, emptyMap(), null))
        assertEquals("dismissed", dismissed.getString("type"))
        assertEquals(0, dismissed.getJSONObject("answers").length())
        assertFalse(dismissed.has("lastScreenId"))
    }

    @Test
    fun akisBulunamadiHatasiKodunuVeDurumunuKorur() {
        val failure = BridgeErrors.describe(
            MonaryoException(code = MonaryoException.FLOW_NOT_FOUND, message = "Akış yayında değil", status = 404, traceId = "t1"),
        ).toJson()
        assertEquals("flow_not_found", failure.getString("code"))
        assertEquals(404, failure.getInt("status"))
        assertEquals("t1", failure.getString("traceId"))
    }
}
