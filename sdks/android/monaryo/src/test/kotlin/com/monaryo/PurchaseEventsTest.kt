@file:OptIn(InternalMonaryoApi::class)

package com.monaryo

import com.monaryo.amazon.AmazonPurchaseFailure
import com.monaryo.amazon.AmazonPurchaseOutcome
import com.monaryo.amazon.AmazonPurchases
import com.monaryo.amazon.InternalMonaryoApi
import com.monaryo.internal.HttpResponse
import com.monaryo.internal.Iso8601
import com.monaryo.internal.ProductType
import com.monaryo.internal.PurchaseEvent
import com.monaryo.internal.PurchaseFlowResult
import com.monaryo.internal.QueuedEvent
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException

/** Sözleşme 3.6.1: satın alma ve geri yükleme sonuçlarını SDK kendisi bildirir. */
class PurchaseEventsTest {

    private val env = TestEnv(now = Iso8601.parse("2026-12-14T10:00:00Z")!!.time)

    private val recurring = PlayObjects.Phase(599_990_000L, "₺599,99", "P1Y", recurrenceMode = 1, cycles = 0)
    private val winback = PlayObjects.Offer("annual-base", "winback", listOf(PlayObjects.Phase(299_990_000L, "₺299,99", "P1Y"), recurring))

    private fun stockProducts() {
        env.billing.products = mapOf(
            ProductType.SUBS to listOf(
                PlayObjects.subscriptionWithOffers(
                    "premium_annual",
                    listOf(PlayObjects.Offer("annual-base", null, listOf(recurring)), winback),
                ),
                PlayObjects.subscription("premium_monthly", Triple("monthly-base", "₺59,99", 59_990_000L)),
            ),
        )
    }

    private val placementOfferings = JSONObject(PaywallFixtures.offerings()).apply {
        getJSONArray("offerings").getJSONObject(0).getJSONObject("paywall").put("placement", "onboarding")
    }.toString()

    private suspend fun annual(monaryo: Monaryo): Package {
        stockProducts()
        env.http.enqueue(200, Fixtures.OFFERINGS)
        return monaryo.getOfferings().current!!.annual!!
    }

    private fun bought(token: String = "tok", pending: Boolean = false, product: String = "premium_annual") {
        env.billing.nextFlowResult = PurchaseFlowResult.Success(listOf(PlayObjects.purchase(product, token, pending = pending)))
    }

    private fun verified(user: String = "user_42") = env.http.enqueue(200, Fixtures.subscriber(user, activeEntitlement = "premium"))

    private fun events(): List<JSONObject> = env.http.sentEvents()

    private fun failure(block: suspend () -> Unit): MonaryoException =
        assertThrows(MonaryoException::class.java) { runBlocking { block() } }

    @Test
    fun `basarili satin alma purchase_completed olayini paket bilgisiyle gonderir`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        val pkg = annual(monaryo)
        bought()
        verified()
        monaryo.purchase(fakeActivity(), pkg)

        val event = events().single()
        assertEquals(
            setOf("id", "type", "appUserId", "occurredAt", "store", "productId", "offeringId", "packageId"),
            event.keySet(),
        )
        assertTrue(Regex("^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$").matches(event.getString("id")))
        assertEquals("purchase_completed", event.getString("type"))
        assertEquals("user_42", event.getString("appUserId"))
        assertEquals("2026-12-14T10:00:00Z", event.getString("occurredAt"))
        assertEquals("google", event.getString("store"))
        assertEquals("premium_annual", event.getString("productId"))
        assertEquals("default", event.getString("offeringId"))
        assertEquals("\$annual", event.getString("packageId"))
        assertTrue(monaryo.pendingEvents().isEmpty())
        // Olay, satın alma Monaryo'da doğrulandıktan sonra gönderilir.
        assertEquals("POST /sdk/v1/purchases", env.events.last())
    }

    @Test
    fun `hazir paywall satin almasi sozlesmedeki purchase_failed govdesini uretir`() = runBlocking {
        stockProducts()
        val monaryo = env.create(appUserId = "user_42")
        env.http.enqueue(200, placementOfferings)
        val offering = monaryo.getOfferings("onboarding").current!!
        env.billing.nextFlowResult = PurchaseFlowResult.Failed(2, "Kullanıcıya özel ayrıntı")

        val error = failure { monaryo.purchaseFromPaywall(fakeActivity(), offering.annual!!, offering, "tr-TR") }
        assertEquals(MonaryoException.STORE_PROBLEM, error.code)

        val event = events().single()
        assertEquals(
            mapOf(
                "type" to "purchase_failed", "appUserId" to "user_42", "occurredAt" to "2026-12-14T10:00:00Z",
                "store" to "google", "productId" to "premium_annual", "errorCode" to "store_unavailable",
                "storeCode" to "SERVICE_UNAVAILABLE(2)", "offeringId" to "default", "packageId" to "\$annual",
                "paywallId" to "default", "paywallVersion" to 3, "experimentId" to "5f0c", "variant" to "b",
                "placement" to "onboarding", "locale" to "tr-TR",
            ),
            event.toMap() - "id",
        )
        assertFalse("Kullanıcıya özel" in event.toString())
    }

    @Test
    fun `iptal ve bekleme kendi olaylarini hata kodu olmadan gonderir`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        val pkg = annual(monaryo)
        env.billing.nextFlowResult = PurchaseFlowResult.Cancelled
        assertThrows(MonaryoException.PurchaseCancelled::class.java) { runBlocking { monaryo.purchase(fakeActivity(), pkg) } }
        bought(pending = true)
        assertThrows(MonaryoException.PurchasePending::class.java) { runBlocking { monaryo.purchase(fakeActivity(), pkg) } }

        assertEquals(listOf("purchase_cancelled", "purchase_pending"), events().map { it.getString("type") })
        assertTrue(events().none { it.has("errorCode") || it.has("storeCode") })
        assertTrue(events().all { it.getString("productId") == "premium_annual" })
    }

    @Test
    fun `Monaryo nun reddi sunucu koduyla, ulasilamamasi network_error ile bildirilir`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        val pkg = annual(monaryo)
        bought("tok-red")
        env.http.enqueue(422, """{"status":422,"code":"store_verification_failed","trace_id":"tr"}""")
        assertEquals(MonaryoException.STORE_VERIFICATION_FAILED, failure { monaryo.purchase(fakeActivity(), pkg) }.code)
        bought("tok-ag")
        repeat(3) { env.http.enqueueIOException() }
        assertEquals(MonaryoException.NETWORK_ERROR, failure { monaryo.purchase(fakeActivity(), pkg) }.code)

        assertEquals(listOf("purchase_failed", "purchase_failed"), events().map { it.getString("type") })
        assertEquals(listOf("store_verification_failed", "network_error"), events().map { it.getString("errorCode") })
        assertTrue(events().none { it.has("storeCode") })
    }

    @Test
    fun `teklifli satin alma ve plan degisimi de olay gonderir`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        val pkg = annual(monaryo)
        env.http.enqueue(
            200,
            """{ "offers": [ { "store": "google", "kind": "developer_offer", "productId": "premium_annual",
                "offerIdentifier": "winback", "displayName": "Ad", "eligible": true, "requiresSignature": false },
              { "store": "google", "kind": "developer_offer", "productId": "premium_annual",
                "offerIdentifier": "yok", "displayName": "Ad", "eligible": true, "requiresSignature": false } ] }""",
        )
        val (offer, missing) = monaryo.getOffers("premium_annual")
        bought("tok-teklif")
        verified()
        monaryo.purchase(fakeActivity(), pkg, offer)
        assertEquals(winback.token, env.billing.launchedOfferToken)

        val notEligible = failure { monaryo.purchase(fakeActivity(), pkg, missing) }
        assertEquals(MonaryoException.OFFER_NOT_ELIGIBLE, notEligible.code)
        assertEquals("offer_not_eligible", notEligible.failureReason)

        env.http.enqueue(200, Fixtures.OFFERINGS)
        val monthly = monaryo.getOfferings().current!!.monthly!!
        env.billing.purchasesByType =
            mapOf(ProductType.SUBS to listOf(PlayObjects.purchase("premium_annual", "tok-teklif", acknowledged = true)))
        bought("tok-degisim", product = "premium_monthly")
        verified()
        monaryo.changeSubscription(fakeActivity(), monthly)
        // Değiştirilecek abonelik yoksa deneme mağazaya gitmeden başarısız olur.
        env.billing.purchasesByType = emptyMap()
        assertEquals(MonaryoException.NO_ACTIVE_SUBSCRIPTION, failure { monaryo.changeSubscription(fakeActivity(), monthly) }.code)

        assertEquals(
            listOf(
                "purchase_completed:premium_annual:", "purchase_failed:premium_annual:offer_not_eligible",
                "purchase_completed:premium_monthly:", "purchase_failed:premium_monthly:no_active_subscription",
            ),
            events().map { "${it.getString("type")}:${it.getString("productId")}:${it.optString("errorCode")}" },
        )
    }

    @Test
    fun `geri yukleme sonucu urun kimligi olmadan bildirilir`() = runBlocking {
        env.billing.purchasesByType =
            mapOf(ProductType.SUBS to listOf(PlayObjects.purchase("premium_annual", "tok", acknowledged = true)))
        val monaryo = env.create(appUserId = "user_42")
        verified()
        monaryo.restorePurchases()
        // Geri yüklenecek işlem olmasa da tamamlandı sayılır.
        env.billing.purchasesByType = emptyMap()
        verified()
        monaryo.restorePurchases()
        env.billing.queryError = com.monaryo.internal.BillingErrors.toException(3, null)
        assertEquals(MonaryoException.BILLING_UNAVAILABLE, failure { monaryo.restorePurchases() }.code)
        env.billing.queryError = null
        env.billing.purchasesByType =
            mapOf(ProductType.SUBS to listOf(PlayObjects.purchase("premium_annual", "tok", acknowledged = true)))
        env.http.enqueue(422, """{"status":422,"code":"store_verification_failed"}""")
        failure { monaryo.restorePurchases() }

        val sent = events()
        assertEquals(listOf("restore_completed", "restore_completed", "restore_failed", "restore_failed"), sent.map { it.getString("type") })
        assertEquals(setOf("id", "type", "appUserId", "occurredAt", "store"), sent[0].keySet())
        assertEquals("billing_unavailable", sent[2].getString("errorCode"))
        assertEquals("BILLING_UNAVAILABLE(3)", sent[2].getString("storeCode"))
        assertEquals("store_verification_failed", sent[3].getString("errorCode"))
        assertTrue(sent.none { it.has("productId") })
    }

    @Test
    fun `test store ve Amazon kendi magaza degeriyle bildirir`() = runBlocking {
        val testStore = env.create(appUserId = "user_42", useTestStore = true)
        env.http.enqueue(200, Fixtures.OFFERINGS)
        val testPackage = testStore.getOfferings().current!!.annual!!
        verified()
        testStore.purchase(fakeActivity(), testPackage)
        env.http.enqueue(409, """{"status":409,"code":"test_store_disabled"}""")
        failure { testStore.purchase(fakeActivity(), testPackage) }
        verified()
        testStore.restorePurchases()

        val amazonEnv = TestEnv(now = env.now)
        amazonEnv.amazon.products = listOf(FakeAmazonClient.subscription("gold_monthly", "$9.99"))
        val amazon = amazonEnv.create(appUserId = "u1", billingStore = Store.AMAZON)
        amazonEnv.http.enqueue(
            200,
            """{ "currentOfferingId": "default", "offerings": [ { "identifier": "default", "packages": [
                { "identifier": "${'$'}monthly", "platformProductIds": { "amazon": "gold_monthly" } } ] } ] }""",
        )
        val monthly = amazon.getOfferings().current!!.monthly!!
        amazonEnv.amazon.outcome = AmazonPurchaseOutcome.Completed(
            AmazonPurchases(amazonEnv.amazon.user, listOf(FakeAmazonClient.receipt("r1", "gold_monthly"))),
        )
        amazonEnv.http.enqueue(200, Fixtures.subscriber("u1", "premium"))
        amazon.purchase(fakeActivity(), monthly)
        amazonEnv.amazon.outcome = AmazonPurchaseOutcome.Failed(AmazonPurchaseFailure.INVALID_SKU)
        failure { amazon.purchase(fakeActivity(), monthly) }
        amazonEnv.amazon.outcome = AmazonPurchaseOutcome.Failed(AmazonPurchaseFailure.FAILED)
        failure { amazon.purchase(fakeActivity(), monthly) }

        assertEquals(
            listOf("purchase_completed:test:", "purchase_failed:test:test_store_disabled", "restore_completed:test:"),
            events().map { "${it.getString("type")}:${it.getString("store")}:${it.optString("errorCode")}" },
        )
        val amazonEvents = amazonEnv.http.sentEvents()
        assertEquals(
            listOf("purchase_completed", "purchase_failed", "purchase_cancelled"),
            amazonEvents.map { it.getString("type") },
        )
        assertTrue(amazonEvents.all { it.getString("store") == "amazon" && it.getString("productId") == "gold_monthly" })
        assertEquals("product_not_available", amazonEvents[1].getString("errorCode"))
        assertEquals("INVALID_SKU", amazonEvents[1].getString("storeCode"))
    }

    @Test
    fun `gozlemci kipinde olay gonderilmez`() = runBlocking {
        env.billing.purchasesByType = mapOf(ProductType.SUBS to listOf(PlayObjects.purchase("premium", "abonelik")))
        env.http.fallback = { HttpResponse(200, Fixtures.subscriber("user_42", "premium")) }
        val monaryo = env.create(appUserId = "user_42", observerMode = true)
        monaryo.recordPurchase(PlayObjects.purchase("premium", "abonelik"))
        monaryo.syncPurchases()
        monaryo.restorePurchases()
        env.billing.updates.emit(listOf(PlayObjects.purchase("premium", "disaridan")))
        failure { monaryo.purchase(fakeActivity(), annualForObserver()) }

        assertTrue(env.http.eventRequests.isEmpty())
        assertTrue(monaryo.pendingEvents().isEmpty())
    }

    private suspend fun annualForObserver(): Package {
        val other = TestEnv()
        other.billing.products = mapOf(
            ProductType.SUBS to listOf(PlayObjects.subscription("premium_annual", Triple("annual-base", "₺599,99", 599_990_000L))),
        )
        other.http.enqueue(200, Fixtures.OFFERINGS)
        return other.create(appUserId = "user_42").getOfferings().current!!.annual!!
    }

    @Test
    fun `bekleyen odeme sonradan tamamlaninca purchase_completed ayni baglamla gonderilir`() = runBlocking {
        stockProducts()
        val monaryo = env.create(appUserId = "user_42")
        env.http.enqueue(200, placementOfferings)
        val offering = monaryo.getOfferings("onboarding").current!!
        bought("tok-bekleyen", pending = true)
        assertThrows(MonaryoException.PurchasePending::class.java) {
            runBlocking { monaryo.purchaseFromPaywall(fakeActivity(), offering.annual!!, offering, "tr-TR") }
        }
        // Jeton cihazda açık biçimde saklanmaz.
        assertTrue(env.store.values.values.none { "tok-bekleyen" in it.toString() })

        // Ödeme onaylandı: Play `onPurchasesUpdated` ile bildirir.
        env.billing.purchasesByType = mapOf(ProductType.SUBS to listOf(PlayObjects.purchase("premium_annual", "tok-bekleyen")))
        verified()
        env.billing.updates.emit(listOf(PlayObjects.purchase("premium_annual", "tok-bekleyen")))

        val sent = events()
        assertEquals(listOf("purchase_pending", "purchase_completed"), sent.map { it.getString("type") })
        assertEquals(sent[0].toMap() - "id" - "type", sent[1].toMap() - "id" - "type")
        assertEquals("onboarding", sent[1].getString("placement"))
        assertEquals("\$annual", sent[1].getString("packageId"))
        assertTrue(sent[0].getString("id") != sent[1].getString("id"))

        // Aynı işlem yeniden taranınca ikinci bir sonuç olayı üretilmez.
        monaryo.syncUnfinishedPurchases()
        env.billing.updates.emit(listOf(PlayObjects.purchase("premium_annual", "tok-bekleyen")))
        assertEquals(2, events().size)
    }

    @Test
    fun `uygulama kapaliyken tamamlanan bekleyen odeme sonraki acilista bildirilir`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        val pkg = annual(monaryo)
        bought("tok-nakit", pending = true)
        assertThrows(MonaryoException.PurchasePending::class.java) { runBlocking { monaryo.purchase(fakeActivity(), pkg) } }

        // Yeni süreç: Play satın almayı tamamlanmış ama onaylanmamış olarak döndürür.
        env.billing.purchasesByType = mapOf(ProductType.SUBS to listOf(PlayObjects.purchase("premium_annual", "tok-nakit")))
        verified()
        env.create(appUserId = "user_42", syncOnStart = true)

        assertEquals(listOf("purchase_pending", "purchase_completed"), events().map { it.getString("type") })
        assertEquals("default", events().last().getString("offeringId"))
    }

    @Test
    fun `akis disinda gelen satin alma bildirimi basarisizsa olay sonraki basarida gonderilir`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        env.billing.purchasesByType = mapOf(ProductType.SUBS to listOf(PlayObjects.purchase("premium_annual", "tok-kod")))
        repeat(3) { env.http.enqueueIOException() }
        env.billing.updates.emit(listOf(PlayObjects.purchase("premium_annual", "tok-kod")))
        assertTrue(events().isEmpty())

        verified()
        monaryo.syncUnfinishedPurchases()
        val event = events().single()
        assertEquals("purchase_completed", event.getString("type"))
        assertEquals("premium_annual", event.getString("productId"))
        assertFalse(event.has("offeringId"))
    }

    @Test
    fun `bekleyen Amazon satin almasi onaylaninca purchase_completed gonderilir`() = runBlocking {
        env.amazon.products = listOf(FakeAmazonClient.subscription("gold_monthly", "$9.99"))
        val sdk = env.create(appUserId = "u1", billingStore = Store.AMAZON)
        env.http.enqueue(
            200,
            """{ "currentOfferingId": "default", "offerings": [ { "identifier": "default", "packages": [
                { "identifier": "${'$'}monthly", "platformProductIds": { "amazon": "gold_monthly" } } ] } ] }""",
        )
        val monthly = sdk.getOfferings().current!!.monthly!!
        env.amazon.outcome = AmazonPurchaseOutcome.Failed(AmazonPurchaseFailure.PENDING)
        assertThrows(MonaryoException.PurchasePending::class.java) { runBlocking { sdk.purchase(fakeActivity(), monthly) } }

        // Ebeveyn onayladı: makbuz Amazon'un teslim bekleyen listesinde görünür.
        env.amazon.unfulfilled = listOf(FakeAmazonClient.receipt("r1", "gold_monthly"), FakeAmazonClient.receipt("r2", "baska"))
        env.http.fallback = { HttpResponse(200, Fixtures.subscriber("u1", "premium")) }
        env.onResume!!.invoke()

        assertEquals(listOf("purchase_pending", "purchase_completed"), events().map { it.getString("type") })
        assertEquals("gold_monthly", events().last().getString("productId"))
        assertEquals("\$monthly", events().last().getString("packageId"))
        env.onResume!!.invoke()
        assertEquals(2, events().size)
    }

    @Test
    fun `olay gonderilemese de satin alma sonucu degismez ve olay kuyrukta kalir`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        val pkg = annual(monaryo)
        env.http.eventsResponder = { throw IOException("bağlantı yok") }
        bought()
        verified()
        val result = monaryo.purchase(fakeActivity(), pkg)
        assertTrue(result.customerInfo.isEntitlementActive("premium"))
        val queued = monaryo.pendingEvents().single() as PurchaseEvent
        assertEquals("purchase_completed", queued.type.value)

        // Yeniden açılışta aynı kimlikle gönderilir.
        env.http.eventRequests.clear()
        env.http.eventsResponder = { HttpResponse(200, """{ "accepted": 1, "duplicates": 0 }""") }
        val restarted = env.create(appUserId = "user_42")
        assertEquals(queued.id, events().single().getString("id"))
        assertTrue(restarted.pendingEvents().isEmpty())
    }

    @Test
    fun `olay kuyrukta saklanir, cozulur ve sinirlara uyar`() {
        val event = PurchaseEvent(
            id = "0b7f4d1e-6a3c-4e1b-9d2a-1f0c8e5b7a21",
            type = com.monaryo.internal.PurchaseEventType.PURCHASE_FAILED,
            appUserId = "user_42",
            occurredAtMillis = env.now,
            store = "google",
            productId = "premium_annual",
            errorCode = "store_unavailable",
            storeCode = "SERVICE_UNAVAILABLE(2)",
            context = com.monaryo.internal.PurchaseContext(offeringId = "default", packageId = "\$annual", experimentId = "yalniz"),
        )
        // Varyantsız deney kimliği gönderilmez (sözleşme 3.6).
        assertFalse(event.toJson().has("experimentId"))
        assertEquals(event.copy(context = event.context.copy(experimentId = null)), QueuedEvent.fromJson(event.toJson()))

        assertEquals("unknown_error", PurchaseEvent.errorCode(MonaryoException("Geçersiz Kod!", "x")))
        assertEquals("store_unavailable", PurchaseEvent.errorCode(com.monaryo.internal.BillingErrors.toException(2, null)))
        assertEquals("FAILED", PurchaseEvent.storeCode(" FAILED\nçğ "))
        assertEquals(80, PurchaseEvent.storeCode("x".repeat(200))!!.length)
        assertEquals(255, PurchaseEvent.productId("p".repeat(300))!!.length)
    }
}
