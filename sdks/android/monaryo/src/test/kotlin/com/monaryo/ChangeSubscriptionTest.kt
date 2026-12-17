package com.monaryo

import com.android.billingclient.api.BillingFlowParams.ProductDetailsParams.SubscriptionProductReplacementParams.ReplacementMode
import com.monaryo.internal.PlayBillingGateway
import com.monaryo.internal.ProductType
import com.monaryo.internal.PurchaseFlowResult
import com.monaryo.internal.SubscriptionReplacement
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class ChangeSubscriptionTest {

    private val env = TestEnv()

    private val offerings = """
        { "currentOfferingId": "default", "offerings": [ { "identifier": "default", "packages": [
          { "identifier": "gold", "platformProductIds": { "google": "gold:monthly" } },
          { "identifier": "silver", "platformProductIds": { "google": "silver:monthly" } },
          { "identifier": "euro", "platformProductIds": { "google": "euro:monthly" } },
          { "identifier": "prepaid", "platformProductIds": { "google": "prepaid:month" } },
          { "identifier": "coins", "platformProductIds": { "google": "coins" } } ] } ] }
    """.trimIndent()

    private fun plan(id: String, micros: Long, currency: String = "TRY", prepaid: Boolean = false, period: String = "P1M") =
        PlayObjects.BasePlan(id, "$micros", micros, billingPeriod = period, currency = currency, prepaid = prepaid)

    private suspend fun setUp(vararg owned: String): Monaryo {
        env.billing.products = mapOf(
            ProductType.SUBS to listOf(
                PlayObjects.subscriptionWith("gold", listOf(plan("monthly", 200_000_000L), plan("yearly", 1_900_000_000L, period = "P1Y"))),
                PlayObjects.subscriptionWith("silver", listOf(plan("monthly", 100_000_000L))),
                PlayObjects.subscriptionWith("euro", listOf(plan("monthly", 5_000_000L, currency = "EUR"))),
                PlayObjects.subscriptionWith("prepaid", listOf(plan("month", 90_000_000L, prepaid = true))),
            ),
            ProductType.INAPP to listOf(PlayObjects.inApp("coins", "1", 1L)),
        )
        env.billing.purchasesByType = mapOf(
            ProductType.SUBS to owned.map { PlayObjects.purchase(it, "eski-$it", acknowledged = true) },
        )
        env.http.fallback = { request ->
            val body = if ("/offerings" in request.url) offerings else Fixtures.subscriber("user_1", "premium")
            com.monaryo.internal.HttpResponse(200, body, emptyMap())
        }
        return env.create(appUserId = "user_1")
    }

    private suspend fun Monaryo.pkg(id: String) = getOfferings().current!!.getPackage(id)!!

    private suspend fun change(
        monaryo: Monaryo,
        id: String,
        mode: SubscriptionReplacementMode = SubscriptionReplacementMode.AUTOMATIC,
        old: String? = null,
        returned: String = id,
    ): SubscriptionReplacement? {
        env.billing.launchedReplacement = null
        env.billing.nextFlowResult = PurchaseFlowResult.Success(listOf(PlayObjects.purchase(returned, "yeni")))
        monaryo.changeSubscription(fakeActivity(), monaryo.pkg(id), mode, old)
        return env.billing.launchedReplacement
    }

    private suspend fun expectCode(code: String, block: suspend () -> Unit) {
        try {
            block()
        } catch (e: MonaryoException) {
            assertEquals(code, e.code)
            return
        }
        fail("$code bekleniyordu")
    }

    @Test
    fun `yukseltmede eski jeton bulunur ve fark alinir`() = runBlocking {
        val monaryo = setUp("silver")
        assertEquals(
            SubscriptionReplacement("silver", "eski-silver", SubscriptionReplacementMode.CHARGE_PRORATED_PRICE),
            change(monaryo, "gold"),
        )
    }

    @Test
    fun `dusurme ertelenir ve eski urunle donen yeni jeton fiyatsiz bildirilir`() = runBlocking {
        val monaryo = setUp("gold")
        val replacement = change(monaryo, "silver", returned = "gold")
        assertEquals(SubscriptionReplacementMode.DEFERRED, replacement?.mode)
        val body = JSONObject(env.http.requests.last { it.url.endsWith("/purchases") }.body!!)
        assertEquals("gold", body.getString("productId"))
        assertEquals("yeni", body.getString("purchaseToken"))
        assertEquals("default", body.getString("presentedOfferingId"))
        assertFalse(body.has("priceMicros"))
        assertFalse(body.has("observerMode"))
    }

    @Test
    fun `karsilastirilamayan fiyatta play varsayilani on odemelide tam fiyat`() = runBlocking {
        val monaryo = setUp("silver")
        assertEquals(SubscriptionReplacementMode.WITH_TIME_PRORATION, change(monaryo, "euro")?.mode)
        assertEquals(SubscriptionReplacementMode.CHARGE_FULL_PRICE, change(monaryo, "prepaid")?.mode)
    }

    @Test
    fun `ayni urunde console ayari gecerli acik mod ise uygulanir`() = runBlocking {
        val monaryo = setUp("gold")
        assertNull(change(monaryo, "gold"))
        assertEquals(
            SubscriptionReplacement("gold", "eski-gold", SubscriptionReplacementMode.WITHOUT_PRORATION),
            change(monaryo, "gold", SubscriptionReplacementMode.WITHOUT_PRORATION),
        )
    }

    @Test
    fun `eski abonelik yoksa ya da belirsizse anlasilir hata`() = runBlocking {
        val none = setUp()
        expectCode(MonaryoException.NO_ACTIVE_SUBSCRIPTION) { change(none, "gold") }
        expectCode(MonaryoException.VALIDATION_FAILED) { none.changeSubscription(fakeActivity(), none.pkg("coins")) }

        val many = setUp("silver", "euro")
        expectCode(MonaryoException.VALIDATION_FAILED) { change(many, "gold") }
        assertEquals("eski-euro", change(many, "gold", old = "euro:monthly")?.oldPurchaseToken)
        expectCode(MonaryoException.NO_ACTIVE_SUBSCRIPTION) { change(many, "gold", old = "bronze") }
        assertTrue(env.events.count { it.startsWith("launch:") } == 1)
    }

    @Test
    fun `modlar play sabitlerine eslenir`() {
        assertEquals(
            listOf(
                ReplacementMode.WITH_TIME_PRORATION,
                ReplacementMode.WITH_TIME_PRORATION,
                ReplacementMode.CHARGE_PRORATED_PRICE,
                ReplacementMode.WITHOUT_PRORATION,
                ReplacementMode.CHARGE_FULL_PRICE,
                ReplacementMode.DEFERRED,
            ),
            SubscriptionReplacementMode.entries.map(PlayBillingGateway::playReplacementMode),
        )
    }
}
