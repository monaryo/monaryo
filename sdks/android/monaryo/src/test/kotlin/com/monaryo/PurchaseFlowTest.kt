package com.monaryo

import com.monaryo.internal.ProductType
import com.monaryo.internal.PurchaseFlowResult
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class PurchaseFlowTest {

    private val env = TestEnv()

    private suspend fun offerings(monaryo: Monaryo, offeringsJson: String): Offerings {
        env.http.enqueue(200, offeringsJson)
        return monaryo.getOfferings()
    }

    private val mixedOfferings = """
        { "currentOfferingId": "default", "offerings": [ { "identifier": "default", "metadata": { "theme": "dark", "n": 2 },
          "packages": [
            { "identifier": "${'$'}annual", "platformProductIds": { "google": "premium_annual:annual-base" } },
            { "identifier": "${'$'}monthly", "platformProductIds": { "google": "premium_monthly:monthly-base" } },
            { "identifier": "coins", "platformProductIds": { "google": "coins_100" } },
            { "identifier": "${'$'}lifetime", "platformProductIds": { "google": "lifetime" } },
            { "identifier": "ios_only", "platformProductIds": { "apple": "com.acme.x" } }
          ] },
          { "identifier": "promo", "packages": [] } ] }
    """.trimIndent()

    private fun stockProducts() {
        env.billing.products = mapOf(
            ProductType.SUBS to listOf(
                PlayObjects.subscription(
                    "premium_annual",
                    Triple("annual-base", "₺599,99", 599_990_000L),
                    Triple("annual-other", "₺499,99", 499_990_000L),
                ),
            ),
            ProductType.INAPP to listOf(
                PlayObjects.inApp("coins_100", "₺49,99", 49_990_000L),
                PlayObjects.inApp("lifetime", "₺1.999,99", 1_999_990_000L),
            ),
        )
    }

    @Test
    fun `teklifler play urunleriyle eslesir ve bulunamayanlar atlanir`() = runBlocking {
        stockProducts()
        val monaryo = env.create(appUserId = "user_42")
        val result = offerings(monaryo, mixedOfferings)

        val current = result.current!!
        assertEquals("default", current.identifier)
        assertEquals(listOf("\$annual", "coins", "\$lifetime"), current.availablePackages.map { it.identifier })
        assertEquals(mapOf("theme" to "dark", "n" to 2), current.metadata)
        assertTrue(result["promo"]!!.availablePackages.isEmpty())

        val annual = current.annual!!
        assertEquals(PackageType.ANNUAL, annual.packageType)
        assertTrue(annual.isSubscription)
        assertEquals("premium_annual", annual.productId)
        assertEquals("annual-base", annual.basePlanId)
        assertEquals("premium_annual:annual-base", annual.platformProductId)
        assertEquals("token-annual-base", annual.offerToken)
        assertEquals("₺599,99", annual.formattedPrice)
        assertEquals(599_990_000L, annual.priceMicros)
        assertEquals("TRY", annual.currencyCode)
        assertEquals("P1Y", annual.billingPeriod)
        assertEquals("premium_annual", annual.productDetails.productId)

        val coins = current.getPackage("coins")!!
        assertEquals(PackageType.CUSTOM, coins.packageType)
        assertFalse(coins.isSubscription)
        assertEquals("₺49,99", coins.formattedPrice)
        assertEquals(null, coins.offerToken)
        assertEquals(PackageType.LIFETIME, current.lifetime!!.packageType)

        assertEquals(
            listOf(
                ProductType.SUBS to listOf("premium_annual", "premium_monthly"),
                ProductType.INAPP to listOf("coins_100", "lifetime"),
            ),
            env.billing.productQueries,
        )
    }

    @Test
    fun `abonelik satin alinir dogrulanir ve tuketilmez`() = runBlocking {
        stockProducts()
        val monaryo = env.create(appUserId = "user_42", consumables = setOf("coins_100"))
        val annual = offerings(monaryo, mixedOfferings).current!!.annual!!
        env.events.clear()

        env.billing.nextFlowResult = PurchaseFlowResult.Success(listOf(PlayObjects.purchase("premium_annual", "tok-sub")))
        env.http.enqueue(200, Fixtures.subscriber("user_42", activeEntitlement = "premium"))
        val result = monaryo.purchase(fakeActivity(), annual)

        assertTrue(result.customerInfo.isEntitlementActive("premium"))
        assertEquals("tok-sub", result.purchase.purchaseToken)
        assertEquals(listOf("launch:premium_annual", "POST /sdk/v1/purchases"), env.events.toList())
        assertEquals("token-annual-base", env.billing.launchedOfferToken)
        assertEquals(Monaryo.obfuscate("user_42"), env.billing.launchedAccountId)
        val body = JSONObject(env.http.requests.last().body!!)
        assertEquals("google", body.getString("store"))
        assertEquals("premium_annual", body.getString("productId"))
        assertEquals("tok-sub", body.getString("purchaseToken"))
        assertEquals(true, body.getBoolean("isSubscription"))
        assertEquals("default", body.getString("presentedOfferingId"))
        assertEquals(599_990_000L, body.getLong("priceMicros"))
        assertEquals("TRY", body.getString("currency"))
        assertTrue(env.billing.consumed.isEmpty())
        assertTrue(monaryo.customerInfoFlow.value!!.isEntitlementActive("premium"))
    }

    @Test
    fun `tuketilebilir urun monaryo 200 dondukten sonra tuketilir`() = runBlocking {
        stockProducts()
        val monaryo = env.create(appUserId = "user_42", consumables = setOf("coins_100"))
        val coins = offerings(monaryo, mixedOfferings).current!!.getPackage("coins")!!
        env.events.clear()

        env.billing.nextFlowResult = PurchaseFlowResult.Success(listOf(PlayObjects.purchase("coins_100", "tok-coin")))
        env.http.enqueue(200, Fixtures.subscriber("user_42"))
        monaryo.purchase(fakeActivity(), coins)

        assertEquals(
            listOf("launch:coins_100", "POST /sdk/v1/purchases", "consume:tok-coin"),
            env.events.toList(),
        )
        assertEquals(false, JSONObject(env.http.requests.last().body!!).getBoolean("isSubscription"))
    }

    @Test
    fun `tuketilebilir olarak bildirilmeyen tek seferlik urun tuketilmez`() = runBlocking {
        stockProducts()
        val monaryo = env.create(appUserId = "user_42", consumables = setOf("coins_100"))
        val lifetime = offerings(monaryo, mixedOfferings).current!!.lifetime!!
        env.billing.nextFlowResult = PurchaseFlowResult.Success(listOf(PlayObjects.purchase("lifetime", "tok-life")))
        env.http.enqueue(200, Fixtures.subscriber("user_42"))
        monaryo.purchase(fakeActivity(), lifetime)
        assertTrue(env.billing.consumed.isEmpty())
    }

    @Test
    fun `dogrulama basarisizsa tuketme yapilmaz ve hata iletilir`() = runBlocking {
        stockProducts()
        val monaryo = env.create(appUserId = "user_42", consumables = setOf("coins_100"))
        val coins = offerings(monaryo, mixedOfferings).current!!.getPackage("coins")!!
        env.billing.nextFlowResult = PurchaseFlowResult.Success(listOf(PlayObjects.purchase("coins_100", "tok-coin")))
        env.http.enqueue(422, """{"status":422,"code":"store_verification_failed","trace_id":"tr"}""")
        try {
            monaryo.purchase(fakeActivity(), coins)
            fail("hata bekleniyordu")
        } catch (e: MonaryoException) {
            assertEquals(MonaryoException.STORE_VERIFICATION_FAILED, e.code)
            assertEquals("tr", e.traceId)
        }
        assertTrue(env.billing.consumed.isEmpty())
    }

    @Test
    fun `kullanici iptal ederse PurchaseCancelled firlatilir ve sunucuya gidilmez`() = runBlocking {
        stockProducts()
        val monaryo = env.create(appUserId = "user_42")
        val annual = offerings(monaryo, mixedOfferings).current!!.annual!!
        val before = env.http.requests.size
        env.billing.nextFlowResult = PurchaseFlowResult.Cancelled
        try {
            monaryo.purchase(fakeActivity(), annual)
            fail("hata bekleniyordu")
        } catch (e: MonaryoException.PurchaseCancelled) {
            assertEquals(MonaryoException.PURCHASE_CANCELLED, e.code)
        }
        assertEquals(before, env.http.requests.size)
    }

    @Test
    fun `bekleyen odeme PurchasePending uretir`() = runBlocking {
        stockProducts()
        val monaryo = env.create(appUserId = "user_42")
        val coins = offerings(monaryo, mixedOfferings).current!!.getPackage("coins")!!
        val before = env.http.requests.size
        env.billing.nextFlowResult =
            PurchaseFlowResult.Success(listOf(PlayObjects.purchase("coins_100", "tok-p", pending = true)))
        try {
            monaryo.purchase(fakeActivity(), coins)
            fail("hata bekleniyordu")
        } catch (e: MonaryoException.PurchasePending) {
            assertEquals(MonaryoException.PURCHASE_PENDING, e.code)
        }
        assertEquals(before, env.http.requests.size)
    }

    @Test
    fun `play hatasi tip guvenli hataya cevrilir`() = runBlocking {
        stockProducts()
        val monaryo = env.create(appUserId = "user_42")
        val annual = offerings(monaryo, mixedOfferings).current!!.annual!!
        env.billing.nextFlowResult = PurchaseFlowResult.Failed(7, "owned")
        try {
            monaryo.purchase(fakeActivity(), annual)
            fail("hata bekleniyordu")
        } catch (e: MonaryoException) {
            assertEquals(MonaryoException.PRODUCT_ALREADY_OWNED, e.code)
        }
    }

    @Test
    fun `akis disinda tamamlanan odeme otomatik bildirilir`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42", consumables = setOf("coins_100"))
        env.http.enqueue(200, Fixtures.subscriber("user_42", activeEntitlement = "coins"))
        env.billing.updates.emit(listOf(PlayObjects.purchase("coins_100", "tok-late")))

        assertEquals(
            listOf("query:subs", "POST /sdk/v1/purchases", "consume:tok-late"),
            env.events.toList(),
        )
        assertTrue(monaryo.customerInfoFlow.value!!.isEntitlementActive("coins"))
    }

    @Test
    fun `acilista onaylanmamis islemler esitlenir`() = runBlocking {
        env.billing.purchasesByType = mapOf(
            ProductType.SUBS to listOf(
                PlayObjects.purchase("premium_annual", "tok-unack"),
                PlayObjects.purchase("premium_monthly", "tok-ack", acknowledged = true),
            ),
            ProductType.INAPP to listOf(PlayObjects.purchase("coins_100", "tok-coin", acknowledged = true)),
        )
        env.http.fallback = { com.monaryo.internal.HttpResponse(200, Fixtures.subscriber("user_42")) }
        val monaryo = env.create(appUserId = "user_42", consumables = setOf("coins_100"))
        monaryo.syncUnfinishedPurchases()

        val posted = env.http.requests.map { JSONObject(it.body!!).getString("purchaseToken") }
        assertEquals(listOf("tok-unack", "tok-coin"), posted)
        assertEquals(listOf("tok-coin"), env.billing.consumed)
    }
}
