package com.monaryo

import com.monaryo.internal.ProductMatcher
import com.monaryo.internal.ProductType
import com.monaryo.internal.PurchaseFlowResult
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class OffersAndTestStoreTest {

    private val env = TestEnv()

    private val offeringsJson = """
        { "currentOfferingId": "default", "offerings": [ { "identifier": "default", "packages": [
          { "identifier": "${'$'}annual", "platformProductIds": { "apple": "com.acme.premium.annual", "google": "premium_annual:annual-base" } },
          { "identifier": "${'$'}monthly", "platformProductIds": { "google": "premium_monthly:monthly-base" } },
          { "identifier": "coins", "platformProductIds": { "google": "coins_100" } },
          { "identifier": "ios_lifetime", "platformProductIds": { "apple": "com.acme.lifetime" } },
          { "identifier": "web_only", "platformProductIds": { "stripe": "price_1" } }
        ] } ] }
    """.trimIndent()

    private val recurring = PlayObjects.Phase(599_990_000L, "₺599,99", "P1Y", recurrenceMode = 1, cycles = 0)
    private val basePlan = PlayObjects.Offer("annual-base", null, listOf(recurring))

    private fun annualWith(vararg offers: PlayObjects.Offer) {
        env.billing.products = mapOf(
            ProductType.SUBS to listOf(PlayObjects.subscriptionWithOffers("premium_annual", listOf(basePlan) + offers)),
        )
    }

    private suspend fun annual(monaryo: Monaryo): Package {
        env.http.enqueue(200, offeringsJson)
        return monaryo.getOfferings().current!!.annual!!
    }

    private fun offer(
        kind: String,
        id: String = "winback",
        store: String = "google",
        product: String = "premium_annual",
        eligible: Boolean = true,
        extra: String = "",
    ) = """{ "store": "$store", "kind": "$kind", "productId": "$product", "offerIdentifier": "$id", "displayName": "Ad",
            "eligible": $eligible, "requiresSignature": ${kind == "promotional"} $extra }"""

    // --- Varsayılan teklif seçimi (ücretsiz deneme / giriş fiyatı) ---

    @Test
    fun `ucretsiz deneme teklifi temel plan yerine secilir ve ayni jetonla satin alinir`() = runBlocking {
        val trial = PlayObjects.Offer("annual-base", "trial7", listOf(PlayObjects.Phase(0, "Ücretsiz", "P1W"), recurring))
        annualWith(trial)
        val monaryo = env.create(appUserId = "user_42")
        val pkg = annual(monaryo)
        assertEquals("trial7", pkg.offerId)
        assertEquals("P1W", pkg.freeTrialPeriod)
        assertEquals(trial.token, pkg.offerToken)
        assertEquals("₺599,99", pkg.formattedPrice)
        assertEquals("P1Y", pkg.billingPeriod)
        assertNull(pkg.introductoryPrice)

        env.billing.nextFlowResult = PurchaseFlowResult.Success(listOf(PlayObjects.purchase("premium_annual", "tok")))
        env.http.enqueue(200, Fixtures.subscriber("user_42", activeEntitlement = "premium"))
        monaryo.purchase(fakeActivity(), pkg)
        assertEquals(trial.token, env.billing.launchedOfferToken)
    }

    @Test
    fun `en uzun deneme secilir, yok sayma etiketli teklif secilmez`() = runBlocking {
        val short = PlayObjects.Offer("annual-base", "trial3", listOf(PlayObjects.Phase(0, "Ücretsiz", "P3D"), recurring))
        val long = PlayObjects.Offer("annual-base", "trial14", listOf(PlayObjects.Phase(0, "Ücretsiz", "P2W"), recurring))
        val ignored = PlayObjects.Offer(
            "annual-base", "vip30", listOf(PlayObjects.Phase(0, "Ücretsiz", "P1M"), recurring),
            tags = listOf(ProductMatcher.IGNORE_OFFER_TAG),
        )
        annualWith(short, ignored, long)
        val pkg = annual(env.create(appUserId = "user_42"))
        assertEquals("trial14", pkg.offerId)
        assertEquals("P2W", pkg.freeTrialPeriod)
    }

    @Test
    fun `deneme yoksa giris fiyatli teklif secilir ve faz bilgisi verilir`() = runBlocking {
        val intro = PlayObjects.Offer(
            "annual-base", "intro",
            listOf(PlayObjects.Phase(99_990_000L, "₺99,99", "P1M", recurrenceMode = 2, cycles = 3), recurring),
        )
        annualWith(intro)
        val pkg = annual(env.create(appUserId = "user_42"))
        assertEquals("intro", pkg.offerId)
        assertNull(pkg.freeTrialPeriod)
        assertEquals(IntroductoryPrice("₺99,99", 99_990_000L, "TRY", "P1M", 3), pkg.introductoryPrice)
        assertEquals("₺599,99", pkg.formattedPrice)
    }

    @Test
    fun `uygun teklif yoksa temel plan secilir`() = runBlocking {
        annualWith()
        val pkg = annual(env.create(appUserId = "user_42"))
        assertNull(pkg.offerId)
        assertEquals(basePlan.token, pkg.offerToken)
        assertNull(pkg.freeTrialPeriod)
    }

    // --- Teklifler (sözleşme 3.8) ---

    @Test
    fun `getOffers dogru sorguyu yapar ve yaniti cozer`() = runBlocking {
        val monaryo = env.create(appUserId = "user:42")
        env.http.enqueue(
            200,
            """{ "offers": [ ${offer("promotional", "comeback50", store = "apple", product = "com.acme.premium.annual")},
              ${offer("offer_code", "basin", extra = """, "code": "BASIN2026", "redemptionUrl": "https://play.google.com/redeem?code=BASIN2026" """)},
              ${offer("future_kind", "x")} ] }""",
        )
        val offers = monaryo.getOffers("premium_annual:annual-base")
        assertEquals("https://api.test.monaryo.com/sdk/v1/offers?appUserId=user%3A42&productId=premium_annual", env.http.requests.single().url)
        assertEquals(3, offers.size)
        assertEquals(Store.APPLE, offers[0].store)
        assertEquals(OfferKind.PROMOTIONAL, offers[0].kind)
        assertTrue(offers[0].requiresSignature)
        assertEquals("Ad", offers[0].displayName)
        assertEquals(OfferKind.OFFER_CODE, offers[1].kind)
        assertEquals("BASIN2026", offers[1].code)
        assertEquals("https://play.google.com/redeem?code=BASIN2026", offers[1].redemptionUrl)
        assertTrue(offers[1].isEligible)
        assertEquals(OfferKind.UNKNOWN, offers[2].kind)

        env.http.enqueue(200, """{ "offers": [] }""")
        assertTrue(monaryo.getOffers().isEmpty())
        assertEquals("https://api.test.monaryo.com/sdk/v1/offers?appUserId=user%3A42", env.http.requests.last().url)
    }

    @Test
    fun `developer offer temel plandaki offerId jetonuyla satin alinir`() = runBlocking {
        val winback = PlayObjects.Offer(
            "annual-base", "winback", listOf(PlayObjects.Phase(299_990_000L, "₺299,99", "P1Y", cycles = 1), recurring),
            tags = listOf(ProductMatcher.IGNORE_OFFER_TAG),
        )
        annualWith(winback)
        val monaryo = env.create(appUserId = "user_42")
        val pkg = annual(monaryo)
        assertNull(pkg.offerId)

        env.http.enqueue(200, """{ "offers": [ ${offer("developer_offer")} ] }""")
        val developerOffer = monaryo.getOffers("premium_annual").single()
        env.billing.nextFlowResult = PurchaseFlowResult.Success(listOf(PlayObjects.purchase("premium_annual", "tok-w")))
        env.http.enqueue(200, Fixtures.subscriber("user_42", activeEntitlement = "premium"))
        val result = monaryo.purchase(fakeActivity(), pkg, developerOffer)

        assertEquals(winback.token, env.billing.launchedOfferToken)
        assertTrue(result.customerInfo.isEntitlementActive("premium"))
        assertEquals("tok-w", JSONObject(env.http.requests.last().body!!).getString("purchaseToken"))
    }

    @Test
    fun `android de kullanilamayan teklifler acik hata uretir`() = runBlocking {
        annualWith()
        val monaryo = env.create(appUserId = "user_42")
        val pkg = annual(monaryo)
        val cases = mapOf(
            offer("promotional", store = "apple", product = "com.acme.premium.annual") to MonaryoException.OFFER_NOT_SUPPORTED,
            offer("win_back", store = "apple", product = "com.acme.premium.annual") to MonaryoException.OFFER_NOT_SUPPORTED,
            offer("offer_code") to MonaryoException.OFFER_NOT_SUPPORTED,
            offer("developer_offer", product = "premium_monthly") to MonaryoException.OFFER_NOT_FOUND,
            offer("developer_offer", eligible = false) to MonaryoException.OFFER_NOT_ELIGIBLE,
            // Play teklifi döndürmedi (abone uygun değil).
            offer("developer_offer", id = "unknown") to MonaryoException.OFFER_NOT_ELIGIBLE,
        )
        for ((json, code) in cases) {
            env.http.enqueue(200, """{ "offers": [ $json ] }""")
            val o = monaryo.getOffers().single()
            try {
                monaryo.purchase(fakeActivity(), pkg, o)
                fail("hata bekleniyordu: $json")
            } catch (e: MonaryoException) {
                assertEquals(json, code, e.code)
            }
        }
        assertNull(env.billing.launchedOfferToken)
    }

    @Test
    fun `teklif kodu adresi redemptionUrl ya da koddan uretilir`() {
        fun codeOffer(code: String?, url: String?, store: Store = Store.GOOGLE, kind: OfferKind = OfferKind.OFFER_CODE) =
            StoreOffer(store, kind, "premium_annual", "basin", "Basın", code != null, false, code, url)

        assertEquals(
            "https://play.google.com/redeem?code=BASIN2026",
            Monaryo.offerCodeRedemptionUrl(codeOffer("BASIN2026", "https://play.google.com/redeem?code=BASIN2026")),
        )
        assertEquals("https://play.google.com/redeem?code=A%20B%2B1", Monaryo.offerCodeRedemptionUrl(codeOffer("A B+1", null)))
        val errors = mapOf(
            codeOffer(null, null) to MonaryoException.OFFER_NOT_ELIGIBLE,
            codeOffer("X", null, store = Store.APPLE) to MonaryoException.OFFER_NOT_SUPPORTED,
            codeOffer("X", null, kind = OfferKind.DEVELOPER_OFFER) to MonaryoException.OFFER_NOT_SUPPORTED,
        )
        for ((o, code) in errors) {
            try {
                Monaryo.offerCodeRedemptionUrl(o)
                fail("hata bekleniyordu")
            } catch (e: MonaryoException) {
                assertEquals(code, e.code)
            }
        }
    }

    // --- Test Store (sözleşme 3.9) ---

    @Test
    fun `test store kipinde paketler fiyatsiz doner ve play sorgulanmaz`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42", useTestStore = true, syncOnStart = true)
        env.http.enqueue(200, offeringsJson)
        val offering = monaryo.getOfferings().current!!
        assertTrue(env.billing.productQueries.isEmpty())
        assertTrue(env.events.none { it.startsWith("query:") })
        assertEquals(listOf("\$annual", "\$monthly", "coins", "ios_lifetime"), offering.availablePackages.map { it.identifier })

        val annual = offering.annual!!
        assertTrue(annual.isTestStoreProduct)
        assertEquals("premium_annual", annual.productId)
        assertTrue(annual.isSubscription)
        assertEquals("P1Y", annual.billingPeriod)
        assertEquals("", annual.formattedPrice)
        assertEquals(0L, annual.priceMicros)
        assertNull(annual.storeProductDetails)
        assertNull(annual.offerToken)
        try {
            annual.productDetails
            fail("hata bekleniyordu")
        } catch (_: IllegalStateException) {
        }
        val coins = offering.getPackage("coins")!!
        assertFalse(coins.isSubscription)
        assertNull(coins.billingPeriod)
        assertEquals("com.acme.lifetime", offering.getPackage("ios_lifetime")!!.productId)
    }

    @Test
    fun `test store satin almasi sunucuya gider ve durum guncellenir`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42", useTestStore = true)
        env.http.enqueue(200, offeringsJson)
        val annual = monaryo.getOfferings().current!!.annual!!
        env.http.enqueue(
            200,
            Fixtures.subscriber(
                "user_42",
                activeEntitlement = "premium",
                extra = """, "transaction": { "store": "test", "transactionId": "test_Q2x", "status": "active" }""",
            ),
        )
        val result = monaryo.purchase(fakeActivity(), annual)

        val req = env.http.requests.last()
        assertEquals("POST", req.method)
        assertEquals("https://api.test.monaryo.com/sdk/v1/test-store/purchases", req.url)
        val body = JSONObject(req.body!!)
        assertEquals("user_42", body.getString("appUserId"))
        assertEquals("premium_annual", body.getString("productId"))
        assertEquals("P1Y", body.getString("period"))
        assertEquals("default", body.getString("presentedOfferingId"))
        assertFalse(body.has("priceMicros"))
        assertTrue(env.events.none { it.startsWith("launch:") })

        assertTrue(result.isTestStore)
        assertNull(result.storePurchase)
        assertEquals("test_Q2x", result.transactionId)
        assertTrue(result.customerInfo.isEntitlementActive("premium"))
        assertTrue(monaryo.customerInfoFlow.value!!.isEntitlementActive("premium"))
        try {
            result.purchase
            fail("hata bekleniyordu")
        } catch (_: IllegalStateException) {
        }
    }

    @Test
    fun `test store da tek seferlik urunde donem gonderilmez ve kapali test store hatasi iletilir`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42", useTestStore = true)
        env.http.enqueue(200, offeringsJson)
        val coins = monaryo.getOfferings().current!!.getPackage("coins")!!
        env.http.enqueue(409, """{"status":409,"code":"test_store_disabled","trace_id":"t"}""")
        try {
            monaryo.purchase(fakeActivity(), coins)
            fail("hata bekleniyordu")
        } catch (e: MonaryoException) {
            assertEquals(MonaryoException.TEST_STORE_DISABLED, e.code)
        }
        assertFalse(JSONObject(env.http.requests.last().body!!).has("period"))
    }

    @Test
    fun `test store da geri yukleme sunucudan zorla yeniler ve teklif desteklenmez`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42", useTestStore = true)
        env.http.enqueue(200, Fixtures.subscriber("user_42"))
        monaryo.getCustomerInfo()
        env.http.enqueue(200, Fixtures.subscriber("user_42", activeEntitlement = "premium"))
        val info = monaryo.restorePurchases()
        assertTrue(info.isEntitlementActive("premium"))
        assertEquals(2, env.http.requests.size)
        assertTrue(env.http.requests.all { it.method == "GET" && it.url.contains("/sdk/v1/subscribers/user_42") })
        assertTrue(env.events.none { it.startsWith("query:") })

        env.http.enqueue(200, offeringsJson)
        val annual = monaryo.getOfferings().current!!.annual!!
        val o = StoreOffer(Store.GOOGLE, OfferKind.DEVELOPER_OFFER, "premium_annual", "w", "W", true, false)
        try {
            monaryo.purchase(fakeActivity(), annual, o)
            fail("hata bekleniyordu")
        } catch (e: MonaryoException) {
            assertEquals(MonaryoException.OFFER_NOT_SUPPORTED, e.code)
        }
    }

    @Test
    fun `test store urunu gercek magaza kipinde satin alinamaz`() = runBlocking {
        val testMonaryo = env.create(appUserId = "user_42", useTestStore = true)
        env.http.enqueue(200, offeringsJson)
        val testPackage = testMonaryo.getOfferings().current!!.annual!!
        val monaryo = env.create(appUserId = "user_42")
        try {
            monaryo.purchase(fakeActivity(), testPackage)
            fail("hata bekleniyordu")
        } catch (e: MonaryoException) {
            assertEquals(MonaryoException.PRODUCT_NOT_AVAILABLE, e.code)
        }
    }
}
