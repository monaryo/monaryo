package com.monaryo

import com.monaryo.internal.BillingErrors
import com.monaryo.internal.HttpResponse
import com.monaryo.internal.InAppMessageResponse
import com.monaryo.internal.PlayBillingGateway
import com.monaryo.internal.ProductType
import com.monaryo.internal.PurchaseFlowResult
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class PendingPurchasesAndInAppMessagesTest {

    private val env = TestEnv()

    private val offerings = """
        { "currentOfferingId": "default", "offerings": [ { "identifier": "default", "packages": [
          { "identifier": "${'$'}monthly", "platformProductIds": { "google": "prepaid:month" } } ] } ] }
    """.trimIndent()

    private fun purchaseBodies(): List<JSONObject> =
        env.http.requests.filter { it.url.endsWith("/sdk/v1/purchases") }.map { JSONObject(it.body!!) }

    // --- Bekleyen satın almalar ---

    @Test
    fun `bekleyen odemeler tek seferlik urunlerde ve on odemeli planlarda etkindir`() {
        val params = PlayBillingGateway.pendingPurchasesParams()
        // Play Billing bu alanları yalnız paket içine açar.
        fun flag(name: String): Boolean =
            params.javaClass.getDeclaredMethod(name).apply { isAccessible = true }.invoke(params) as Boolean
        assertTrue(flag("isEnabledForOneTimeProducts"))
        assertTrue(flag("isEnabledForPrepaidPlans"))
    }

    @Test
    fun `bekleyen on odemeli abonelik odeme tamamlaninca abonelik olarak bildirilir`() = runBlocking {
        env.billing.products = mapOf(
            ProductType.SUBS to listOf(
                PlayObjects.subscriptionWith(
                    "prepaid",
                    listOf(PlayObjects.BasePlan("month", "₺90,00", 90_000_000L, billingPeriod = "P1M", prepaid = true)),
                ),
            ),
        )
        val monaryo = env.create(appUserId = "user_42")
        env.http.enqueue(200, offerings)
        val prepaid = monaryo.getOfferings().current!!.monthly!!
        assertTrue(prepaid.isSubscription)

        env.billing.nextFlowResult = PurchaseFlowResult.Success(listOf(PlayObjects.purchase("prepaid", "tok-on-odeme", pending = true)))
        val pending = assertThrows(MonaryoException.PurchasePending::class.java) {
            runBlocking { monaryo.purchase(fakeActivity(), prepaid) }
        }
        assertEquals("pending", pending.failureReason)
        // Ödeme tamamlanmadan Monaryo'ya bildirilmez; hak verilmez.
        assertTrue(purchaseBodies().isEmpty())

        // Bekleyen abonelik taramada ve geri yüklemede de atlanır.
        env.billing.purchasesByType =
            mapOf(ProductType.SUBS to listOf(PlayObjects.purchase("prepaid", "tok-on-odeme", pending = true)))
        monaryo.syncUnfinishedPurchases()
        env.http.enqueue(200, Fixtures.subscriber("user_42"))
        monaryo.restorePurchases()
        assertTrue(purchaseBodies().isEmpty())

        // Ödeme tamamlandı.
        env.billing.purchasesByType = mapOf(ProductType.SUBS to listOf(PlayObjects.purchase("prepaid", "tok-on-odeme")))
        env.http.enqueue(200, Fixtures.subscriber("user_42", activeEntitlement = "premium"))
        env.billing.updates.emit(listOf(PlayObjects.purchase("prepaid", "tok-on-odeme")))

        val body = purchaseBodies().single()
        assertEquals("prepaid", body.getString("productId"))
        assertEquals("tok-on-odeme", body.getString("purchaseToken"))
        assertTrue(body.getBoolean("isSubscription"))
        assertTrue(monaryo.customerInfoFlow.value!!.isEntitlementActive("premium"))
        assertTrue(env.billing.consumed.isEmpty())
        assertEquals(
            listOf("purchase_pending", "restore_completed", "purchase_completed"),
            env.http.sentEvents().map { it.getString("type") },
        )
    }

    @Test
    fun `hala bekleyen guncelleme bildirilmez`() = runBlocking {
        env.create(appUserId = "user_42")
        env.billing.updates.emit(listOf(PlayObjects.purchase("prepaid", "tok", pending = true)))
        assertTrue(env.http.requests.isEmpty())
        assertTrue(env.http.eventRequests.isEmpty())
    }

    // --- Uygulama içi iletiler ---

    @Test
    fun `ileti abonelik durumunu degistirdiyse abonelik yeniden bildirilir`() = runBlocking {
        env.billing.purchasesByType = mapOf(
            ProductType.SUBS to listOf(
                PlayObjects.purchase("premium_annual", "tok-kurtarilan", acknowledged = true),
                PlayObjects.purchase("extra", "tok-diger", acknowledged = true),
            ),
        )
        env.http.fallback = { HttpResponse(200, Fixtures.subscriber("user_42", "premium")) }
        val monaryo = env.create(appUserId = "user_42")
        env.billing.inAppMessageResponse = InAppMessageResponse(subscriptionStatusUpdated = true, purchaseToken = "tok-kurtarilan")
        monaryo.showInAppMessages(fakeActivity())

        assertEquals(listOf("inAppMessages", "query:subs", "POST /sdk/v1/purchases"), env.events.toList())
        val body = purchaseBodies().single()
        assertEquals("tok-kurtarilan", body.getString("purchaseToken"))
        assertTrue(body.getBoolean("isSubscription"))
        assertTrue(monaryo.customerInfoFlow.value!!.isEntitlementActive("premium"))

        // Play jeton vermezse bütün abonelikler bildirilir; abonelik yoksa durum sunucudan yenilenir.
        env.http.requests.clear()
        env.billing.inAppMessageResponse = InAppMessageResponse(subscriptionStatusUpdated = true)
        monaryo.showInAppMessages(fakeActivity())
        assertEquals(listOf("tok-kurtarilan", "tok-diger"), purchaseBodies().map { it.getString("purchaseToken") })
        env.http.requests.clear()
        env.billing.purchasesByType = emptyMap()
        monaryo.showInAppMessages(fakeActivity())
        assertEquals("GET", env.http.requests.single().method)
    }

    @Test
    fun `ileti yoksa ya da gosterilemezse hicbir sey bildirilmez ve hata firlatilmaz`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        monaryo.showInAppMessages(fakeActivity())
        env.billing.inAppMessageError = BillingErrors.toException(-2, null)
        monaryo.showInAppMessages(fakeActivity())
        assertEquals(listOf("inAppMessages", "inAppMessages"), env.events.toList())
        assertTrue(env.http.requests.isEmpty())
    }

    @Test
    fun `test store ve Amazon kipinde Play cagrilmaz`() {
        val testStore = TestEnv()
        testStore.create(appUserId = "user_42", useTestStore = true).showInAppMessages(fakeActivity())
        assertTrue(testStore.events.isEmpty())
        val amazon = TestEnv()
        amazon.create(appUserId = "u1", billingStore = Store.AMAZON).showInAppMessages(fakeActivity())
        assertTrue(amazon.events.isEmpty())
    }
}
