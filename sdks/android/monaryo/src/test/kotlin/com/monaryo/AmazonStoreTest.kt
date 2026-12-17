@file:OptIn(InternalMonaryoApi::class)

package com.monaryo

import com.monaryo.amazon.AmazonBillingException
import com.monaryo.amazon.AmazonIntroductoryPrice
import com.monaryo.amazon.AmazonPrice
import com.monaryo.amazon.AmazonProductType
import com.monaryo.amazon.AmazonPurchaseFailure
import com.monaryo.amazon.AmazonPurchaseOutcome
import com.monaryo.amazon.AmazonPurchases
import com.monaryo.amazon.AmazonReceipt
import com.monaryo.amazon.InternalMonaryoApi
import com.monaryo.internal.AmazonModule
import com.monaryo.internal.PaywallRenderModel
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Locale

class AmazonStoreTest {
    private val offerings = """
        { "currentOfferingId": "default", "offerings": [ { "identifier": "default", "packages": [
          { "identifier": "${'$'}annual", "platformProductIds": { "google": "premium:annual", "amazon": "gold_annual" } },
          { "identifier": "${'$'}monthly", "platformProductIds": { "google": "premium:monthly", "amazon": "gold_monthly" } },
          { "identifier": "only_play", "platformProductIds": { "google": "coins" } }
        ] } ] }
    """.trimIndent()

    private fun env() = TestEnv().apply {
        amazon.products = listOf(
            FakeAmazonClient.subscription("gold_annual", "$59.99", "P1Y", trial = "P1W"),
            FakeAmazonClient.subscription("gold_monthly", "$9.99"),
        )
    }

    private fun TestEnv.amazonSdk(observerMode: Boolean = false, syncOnStart: Boolean = false) =
        create(appUserId = "u1", billingStore = Store.AMAZON, observerMode = observerMode, syncOnStart = syncOnStart)

    private fun TestEnv.completed(vararg receipts: AmazonReceipt) {
        amazon.outcome = AmazonPurchaseOutcome.Completed(AmazonPurchases(amazon.user, receipts.toList()))
    }

    private fun error(block: suspend () -> Unit): MonaryoException =
        assertThrows(MonaryoException::class.java) { runBlocking { block() } }

    private fun TestEnv.packages(sdk: Monaryo) = runBlocking {
        http.enqueue(200, offerings)
        sdk.getOfferings().current!!
    }

    @Test
    fun `teklifler Amazon SKU ile eslesir ve fiyat cozulur`() {
        val env = env()
        val offering = env.packages(env.amazonSdk())
        assertEquals(listOf("\$annual", "\$monthly"), offering.availablePackages.map { it.identifier })
        val annual = offering.annual!!
        assertEquals("gold_annual", annual.productId)
        assertEquals("$59.99", annual.formattedPrice)
        assertEquals(59_990_000L, annual.priceMicros)
        assertEquals("USD", annual.currencyCode)
        assertEquals("P1Y", annual.billingPeriod)
        assertEquals("P1W", annual.freeTrialPeriod)
        assertTrue(annual.isSubscription)
        assertFalse(annual.isTestStoreProduct)
        assertEquals("Başlık gold_annual", annual.amazonProduct?.title)
        assertNull(annual.storeProductDetails)
        assertTrue(env.billing.productQueries.isEmpty())
    }

    @Test
    fun `cozulemeyen fiyat bildirilmez`() {
        val env = env()
        env.amazon.products = listOf(FakeAmazonClient.subscription("gold_monthly", "kr 99,00"))
        env.amazon.user = env.amazon.user.copy(marketplace = null)
        val sdk = env.amazonSdk()
        val monthly = env.packages(sdk).monthly!!
        assertEquals("kr 99,00", monthly.formattedPrice)
        assertEquals(0L, monthly.priceMicros)
        assertEquals("", monthly.currencyCode)
        env.completed(FakeAmazonClient.receipt("r1", "gold_monthly"))
        env.http.enqueue(200, Fixtures.subscriber("u1", "premium"))
        runBlocking { sdk.purchase(fakeActivity(), monthly) }
        assertFalse(JSONObject(env.http.requests.last().body!!).has("priceMicros"))
    }

    @Test
    fun `teslim yalniz sunucu dogrulamasindan sonra bildirilir`() {
        val env = env()
        val sdk = env.amazonSdk()
        val annual = env.packages(sdk).annual!!
        env.completed(FakeAmazonClient.receipt("r1", "gold_annual"))
        env.http.enqueue(200, Fixtures.subscriber("u1", "premium"))
        val result = runBlocking { sdk.purchase(fakeActivity(), annual) }

        val body = JSONObject(env.http.requests.last().body!!)
        assertEquals(
            mapOf(
                "appUserId" to "u1", "store" to "amazon", "receiptId" to "r1", "amazonUserId" to "amzn-user",
                "presentedOfferingId" to "default", "priceMicros" to 59_990_000, "currency" to "USD",
            ),
            body.toMap().mapValues { (_, v) -> if (v is Long) v.toInt() else v },
        )
        assertEquals(listOf("purchase:gold_annual", "POST /sdk/v1/purchases", "fulfilled:r1"), env.events.takeLast(3))
        assertEquals("r1", result.transactionId)
        assertEquals(Store.AMAZON, result.store)
        assertFalse(result.isTestStore)
        assertNull(result.storePurchase)
        assertTrue(result.customerInfo.entitlements.getValue("premium").isActive)
    }

    @Test
    fun `reddedilen makbuz teslim edilmez ve oturumda yinelenmez`() {
        val env = env()
        env.amazon.unfulfilled = listOf(FakeAmazonClient.receipt("r1", "gold_annual"))
        val sdk = env.amazonSdk()
        env.http.enqueue(422, """{ "status": 422, "code": "store_verification_failed" }""")
        runBlocking { sdk.syncUnfinishedPurchases() }
        runBlocking { sdk.syncUnfinishedPurchases() }
        assertEquals(1, env.http.requests.size)
        assertTrue(env.events.none { it.startsWith("fulfilled") })
    }

    @Test
    fun `gecici hatada makbuz sonraki esitlemeye kalir`() {
        val env = env()
        env.amazon.unfulfilled = listOf(FakeAmazonClient.receipt("r1", "gold_annual"), FakeAmazonClient.receipt("r0", "gold_annual", canceled = true))
        val sdk = env.amazonSdk()
        env.http.fallback = { com.monaryo.internal.HttpResponse(503, """{ "status": 503, "code": "store_unavailable" }""", emptyMap()) }
        runBlocking { sdk.syncUnfinishedPurchases() }
        assertTrue(env.events.none { it.startsWith("fulfilled") })
        env.http.fallback = null
        env.http.enqueue(200, Fixtures.subscriber("u1", "premium"))
        runBlocking { sdk.syncUnfinishedPurchases() }
        assertEquals("fulfilled:r1", env.events.last())
        assertTrue(env.events.none { it == "fulfilled:r0" })
        assertTrue(sdk.customerInfoFlow.value!!.entitlements.getValue("premium").isActive)
    }

    @Test
    fun `onaylanan bekleyen satin alma acilista ve sahipsiz yanitta bildirilir`() {
        val env = env()
        env.amazon.unfulfilled = listOf(FakeAmazonClient.receipt("r1", "gold_annual"))
        env.http.fallback = { com.monaryo.internal.HttpResponse(200, Fixtures.subscriber("u1", "premium"), emptyMap()) }
        env.amazonSdk(syncOnStart = true)
        assertEquals(1, env.events.count { it == "fulfilled:r1" })
        env.unclaimedAmazonPurchase()
        assertEquals(2, env.events.count { it == "fulfilled:r1" })
    }

    @Test
    fun `Amazon sonuclari ortak hata kodlarina cevrilir`() {
        val expected = mapOf(
            AmazonPurchaseFailure.FAILED to "purchase_cancelled",
            AmazonPurchaseFailure.PENDING to "purchase_pending",
            AmazonPurchaseFailure.INVALID_SKU to "product_not_available",
            AmazonPurchaseFailure.ALREADY_PURCHASED to "product_already_owned",
            AmazonPurchaseFailure.NOT_SUPPORTED to "billing_unavailable",
            AmazonPurchaseFailure.INACTIVE_BASE_SUBSCRIPTION to "no_active_subscription",
            AmazonPurchaseFailure.INVALID_REQUEST to "store_problem",
        )
        assertEquals(AmazonPurchaseFailure.entries.toSet(), expected.keys)
        val env = env()
        val sdk = env.amazonSdk()
        val annual = env.packages(sdk).annual!!
        for ((reason, code) in expected) {
            env.amazon.outcome = AmazonPurchaseOutcome.Failed(reason)
            assertEquals(code, error { sdk.purchase(fakeActivity(), annual) }.code)
        }
    }

    @Test
    fun `geri yukleme gecerli gecmisi gonderir, hepsi basarisizsa ilk hatayi verir`() {
        val env = env()
        env.amazon.history = listOf(
            FakeAmazonClient.receipt("old", "gold_monthly", canceled = true),
            FakeAmazonClient.receipt("r1", "gold_annual"),
            AmazonReceipt("r2", "coins", null, AmazonProductType.CONSUMABLE, false),
        )
        val sdk = env.amazonSdk()
        env.http.enqueue(422, """{ "status": 422, "code": "store_verification_failed" }""")
        env.http.enqueue(200, Fixtures.subscriber("u1", "premium"))
        val info = runBlocking { sdk.restorePurchases() }
        assertTrue(info.entitlements.getValue("premium").isActive)
        assertEquals(listOf("r1", "r2"), env.http.requests.map { JSONObject(it.body!!).getString("receiptId") })
        assertEquals(listOf("fulfilled:r2"), env.events.filter { it.startsWith("fulfilled") })

        env.amazon.history = env.amazon.history.take(2)
        env.http.enqueue(422, """{ "status": 422, "code": "store_verification_failed" }""")
        assertEquals("store_verification_failed", error { sdk.restorePurchases() }.code)

        env.amazon.history = emptyList()
        env.http.enqueue(200, Fixtures.subscriber("u1"))
        assertTrue(runBlocking { sdk.restorePurchases() }.entitlements.isEmpty())
        assertTrue(env.http.requests.last().url.endsWith("/sdk/v1/subscribers/u1"))
    }

    @Test
    fun `sorgu hatalari cevrilir`() {
        val env = env()
        val sdk = env.amazonSdk()
        env.amazon.queryError = AmazonBillingException(notSupported = true, "yok")
        assertEquals("billing_unavailable", error { sdk.restorePurchases() }.code)
        env.amazon.queryError = AmazonBillingException(notSupported = false, "hata")
        env.http.enqueue(200, offerings)
        assertEquals("store_problem", error { sdk.getOfferings() }.code)
    }

    @Test
    fun `plan degisimi yalniz hemen ve donem sonunda desteklenir`() {
        val env = env()
        val sdk = env.amazonSdk()
        val annual = env.packages(sdk).annual!!
        val unsupported = SubscriptionReplacementMode.entries - SubscriptionReplacementMode.AUTOMATIC - SubscriptionReplacementMode.DEFERRED
        for (mode in unsupported) {
            val e = error { sdk.changeSubscription(fakeActivity(), annual, mode) }
            assertEquals("validation_failed", e.code)
            assertEquals("not_supported", e.fields["replacementMode"])
        }
        assertEquals("no_active_subscription", error { sdk.changeSubscription(fakeActivity(), annual) }.code)

        env.amazon.history = listOf(FakeAmazonClient.receipt("old", "gold_monthly"))
        assertEquals("no_active_subscription", error { sdk.changeSubscription(fakeActivity(), annual, oldProductId = "x") }.code)

        // Hemen değişim: önce kapanan eski makbuz, sonra yenisi bildirilir; yalnız yenisi teslim edilir.
        env.completed(FakeAmazonClient.receipt("new", "gold_annual"), FakeAmazonClient.receipt("old", "gold_monthly", canceled = true))
        env.http.enqueue(200, Fixtures.subscriber("u1"))
        env.http.enqueue(200, Fixtures.subscriber("u1", "premium"))
        val result = runBlocking { sdk.changeSubscription(fakeActivity(), annual, oldProductId = "gold_monthly") }
        assertTrue("modify:gold_annual:true" in env.events)
        assertEquals(listOf("old", "new"), env.http.requests.takeLast(2).map { JSONObject(it.body!!).getString("receiptId") })
        assertEquals(listOf("fulfilled:new"), env.events.filter { it.startsWith("fulfilled") })
        assertEquals("new", result.transactionId)

        // Ertelenen değişim: makbuz hâlâ eski plana ait; yeni planın fiyatı gönderilmez.
        env.completed(FakeAmazonClient.receipt("old", "gold_monthly"))
        env.http.enqueue(200, Fixtures.subscriber("u1", "premium"))
        runBlocking { sdk.changeSubscription(fakeActivity(), annual, SubscriptionReplacementMode.DEFERRED) }
        assertTrue("modify:gold_annual:false" in env.events)
        assertFalse(JSONObject(env.http.requests.last().body!!).has("priceMicros"))
    }

    @Test
    fun `teklifler desteklenmez`() {
        val env = env()
        val sdk = env.amazonSdk()
        val annual = env.packages(sdk).annual!!
        val offer = StoreOffer(Store.GOOGLE, OfferKind.DEVELOPER_OFFER, "premium", "x", "X", isEligible = true, requiresSignature = false)
        assertEquals("offer_not_supported", error { sdk.purchase(fakeActivity(), annual, offer) }.code)
        assertEquals("offer_not_supported", error { sdk.redeemOfferCode(fakeActivity(), offer) }.code)
    }

    @Test
    fun `gozlemci kipi Amazona dokunmaz`() {
        val env = env()
        val sdk = env.amazonSdk(observerMode = true, syncOnStart = true)
        assertFalse(env.amazonClientCreated)
        val annual = env.packages(sdk).annual!!
        assertEquals("gold_annual", annual.productId)
        assertEquals("", annual.formattedPrice)
        assertEquals("P1Y", annual.billingPeriod)
        assertEquals("observer_mode_enabled", error { sdk.purchase(fakeActivity(), annual) }.code)
        assertEquals("observer_mode_enabled", error { sdk.syncPurchases() }.code)

        env.http.enqueue(200, Fixtures.subscriber("u1", "premium"))
        val info = runBlocking { sdk.recordAmazonPurchase("r1", "amzn-user", priceMicros = 1_000_000, currency = "USD") }
        assertTrue(info.entitlements.getValue("premium").isActive)
        val body = JSONObject(env.http.requests.last().body!!)
        assertEquals("amazon", body.getString("store"))
        assertFalse(body.has("observerMode"))
        assertTrue(env.events.none { it.startsWith("fulfilled") })
        assertEquals("validation_failed", error { sdk.recordAmazonPurchase("", "u") }.code)
        assertEquals("validation_failed", error { sdk.recordAmazonPurchase("r", "u", priceMicros = 5) }.code)
        assertEquals("validation_failed", error { sdk.recordPurchase("p", "t") }.code)
    }

    @Test
    fun `recordAmazonPurchase uygun yapilandirma ister`() {
        assertEquals("observer_mode_required", error { env().amazonSdk().recordAmazonPurchase("r", "u") }.code)
        assertEquals("validation_failed", error { env().create(observerMode = true).recordAmazonPurchase("r", "u") }.code)
    }

    @Test
    fun `yalniz Google ve Amazon secilebilir, modul yoksa acik hata verilir`() {
        assertThrows(IllegalArgumentException::class.java) { env().create(billingStore = Store.APPLE) }
        assertEquals("billing_unavailable", assertThrows(MonaryoException::class.java) { AmazonModule.load() }.code)
    }

    @Test
    fun `Test Store Amazondan once gelir`() {
        val env = env()
        val sdk = env.create(appUserId = "u1", billingStore = Store.AMAZON, useTestStore = true)
        assertFalse(env.amazonClientCreated)
        assertTrue(env.packages(sdk).annual!!.isTestStoreProduct)
    }

    @Test
    fun `giris fiyati Amazon metnini korur`() {
        val env = env()
        env.amazon.products = listOf(
            FakeAmazonClient.subscription("gold_annual", "59,99 €", "P1Y").copy(introductoryPrice = AmazonIntroductoryPrice("4,99 €", "P1M", 2)),
        )
        val intro = env.packages(env.amazonSdk()).annual!!.introductoryPrice!!
        assertEquals(IntroductoryPrice("4,99 €", 4_990_000, "EUR", "P1M", 2), intro)
    }

    @Test
    fun `fiyat metni yalniz kesinse cozulur`() {
        fun p(text: String?, country: String?) = AmazonPrice.parse(text, country)?.let { it.micros to it.currency }
        assertEquals(4_990_000L to "USD", p("$4.99", "US"))
        assertEquals(1_234_560_000L to "USD", p("$1,234.56", "US"))
        assertEquals(1_234_560_000L to "EUR", p("1.234,56 €", "DE"))
        assertEquals(4_990_000L to "EUR", p("€4,99", null))
        assertEquals(480_000_000L to "JPY", p("¥480", "JP"))
        assertEquals(1_480_000_000L to "JPY", p("￥1,480", "JP"))
        assertEquals(9_900_000L to "BRL", p("R$ 9,90", "BR"))
        assertEquals(6_490_000L to "CAD", p("$6.49", "CA"))
        assertEquals(599_990_000L to "TRY", p("₺599,99", "TR"))
        assertEquals(12_500_000_000L to "INR", p("₹12,500", "IN"))
        assertEquals(5_000_000L to "AUD", p("AUD 5.00", "US"))
        assertNull(p("$4.99", null))
        assertNull(p("$4.99", "DE"))
        assertNull(p("$4.9", "US"))
        assertNull(p("Ücretsiz", "TR"))
        assertNull(p("2 x $4.99", "US"))
        assertNull(p(null, "US"))
    }

    @Test
    fun `paywall Amazon urun adini ve fiyatini gosterir`() {
        val env = env()
        val packages = """
            { "identifier": "${'$'}annual", "platformProductIds": { "amazon": "gold_annual" } },
            { "identifier": "${'$'}monthly", "platformProductIds": { "amazon": "gold_monthly" } }
        """.trimIndent()
        env.http.enqueue(200, PaywallFixtures.offerings(experiment = false, packages = packages))
        val offering = runBlocking { env.amazonSdk().getOfferings() }.current!!
        val model = PaywallRenderModel.create(offering, listOf(Locale.US))
        assertEquals("Başlık gold_annual", model.packageTitle(offering.annual!!))
        assertEquals("$59.99 / year", model.priceLine(offering.annual!!))
    }
}
