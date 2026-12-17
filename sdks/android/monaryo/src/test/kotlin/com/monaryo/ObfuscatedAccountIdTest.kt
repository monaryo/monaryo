package com.monaryo

import com.monaryo.internal.HttpResponse
import com.monaryo.internal.ProductType
import com.monaryo.internal.PurchaseFlowResult
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Locale

/** Sözleşme 7.6: Play'e `obfuscatedAccountId` olarak `appUserId`'nin (UTF-8) SHA-256 özeti gönderilir. */
class ObfuscatedAccountIdTest {

    private val user42 = "573baabb5ca42a23f3a118d027eadd8dc9bed70e40708a1b1ed9410b00feed0e"

    @Test
    fun `ozet sozlesmedeki bicimdedir`() {
        assertEquals(user42, Monaryo.obfuscate("user_42"))
        // Bilinen SHA-256 vektörü: boş dizgi.
        assertEquals("e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", Monaryo.obfuscate(""))
        for (id in listOf("user_42", "\$anon:3f1c", "a@b.co", "x".repeat(128))) {
            assertTrue(id, Regex("^[0-9a-f]{64}$").matches(Monaryo.obfuscate(id)))
        }
    }

    @Test
    fun `ozet cihaz dilinden etkilenmez`() {
        val original = Locale.getDefault()
        try {
            for (tag in listOf("tr-TR", "ar-SA", "hi-IN", "fa-IR")) {
                Locale.setDefault(Locale.forLanguageTag(tag))
                assertEquals(tag, user42, Monaryo.obfuscate("user_42"))
            }
        } finally {
            Locale.setDefault(original)
        }
    }

    @Test
    fun `satin almada ham kimlik yerine ozet gonderilir ve kimlik degisince yenilenir`() = runBlocking {
        val env = TestEnv()
        env.billing.products = mapOf(
            ProductType.SUBS to listOf(PlayObjects.subscription("premium_annual", Triple("annual-base", "₺599,99", 599_990_000L))),
        )
        env.http.fallback = { request ->
            HttpResponse(200, if ("/offerings" in request.url) Fixtures.OFFERINGS else Fixtures.subscriber("user_42", "premium"))
        }
        val monaryo = env.create(appUserId = "user_42")
        val annual = monaryo.getOfferings().current!!.annual!!
        env.billing.nextFlowResult = PurchaseFlowResult.Success(listOf(PlayObjects.purchase("premium_annual", "tok-1")))
        monaryo.purchase(fakeActivity(), annual)
        assertEquals(user42, env.billing.launchedAccountId)

        monaryo.logIn("user_43")
        env.billing.nextFlowResult = PurchaseFlowResult.Success(listOf(PlayObjects.purchase("premium_annual", "tok-2")))
        monaryo.purchase(fakeActivity(), annual)
        assertEquals(Monaryo.obfuscate("user_43"), env.billing.launchedAccountId)
        assertTrue(env.billing.launchedAccountId != user42)
    }
}
