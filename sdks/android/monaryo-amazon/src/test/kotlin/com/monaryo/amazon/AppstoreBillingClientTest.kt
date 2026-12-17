@file:OptIn(InternalMonaryoApi::class)

package com.monaryo.amazon

import android.content.Context
import android.content.ContextWrapper
import com.amazon.device.iap.ModifySubscriptionListener
import com.amazon.device.iap.PurchasingListener
import com.amazon.device.iap.internal.model.ModifySubscriptionResponseBuilder
import com.amazon.device.iap.internal.model.ProductBuilder
import com.amazon.device.iap.internal.model.ProductDataResponseBuilder
import com.amazon.device.iap.internal.model.PurchaseResponseBuilder
import com.amazon.device.iap.internal.model.PurchaseUpdatesResponseBuilder
import com.amazon.device.iap.internal.model.ReceiptBuilder
import com.amazon.device.iap.internal.model.UserDataBuilder
import com.amazon.device.iap.internal.model.UserDataResponseBuilder
import com.amazon.device.iap.model.FulfillmentResult
import com.amazon.device.iap.model.ModifySubscriptionResponse
import com.amazon.device.iap.model.Product
import com.amazon.device.iap.model.ProductDataResponse
import com.amazon.device.iap.model.ProductType
import com.amazon.device.iap.model.Promotion
import com.amazon.device.iap.model.PromotionPlan
import com.amazon.device.iap.model.ProrationMode
import com.amazon.device.iap.model.PurchaseResponse
import com.amazon.device.iap.model.PurchaseUpdatesResponse
import com.amazon.device.iap.model.Receipt
import com.amazon.device.iap.model.RequestId
import com.amazon.device.iap.model.UserDataResponse
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Date

/** Amazon SDK'sının gerçek model sınıflarıyla, sahte `PurchasingService` üzerinden sınanır. */
class AppstoreBillingClientTest {
    private val user = UserDataBuilder().setUserId("amzn-user").setMarketplace("US").build()

    private inner class FakeApi : AppstoreApi {
        lateinit var listener: PurchasingListener
        lateinit var modification: ModifySubscriptionListener
        val calls = mutableListOf<String>()
        var answer = true
        val products = mutableMapOf<String, Product>()
        var userStatus = UserDataResponse.RequestStatus.SUCCESSFUL
        var purchaseStatus = PurchaseResponse.RequestStatus.SUCCESSFUL
        var modifyStatus = ModifySubscriptionResponse.RequestStatus.SUCCESSFUL
        val pages = ArrayDeque<List<Receipt>>()
        var lastId: RequestId? = null

        private fun reply(call: String, send: (RequestId) -> Unit): RequestId {
            calls += call
            val id = RequestId().also { lastId = it }
            if (answer) pendingReplies += { send(id) }
            return id
        }

        val pendingReplies = ArrayDeque<() -> Unit>()

        override fun register(context: Context, purchasing: PurchasingListener, modification: ModifySubscriptionListener) {
            listener = purchasing
            this.modification = modification
            calls += "register"
        }

        override fun getUserData() = reply("user") {
            listener.onUserDataResponse(UserDataResponseBuilder().setRequestId(it).setRequestStatus(userStatus).setUserData(user).build())
        }

        override fun getProductData(skus: Set<String>) = reply("products:${skus.size}") {
            listener.onProductDataResponse(
                ProductDataResponseBuilder().setRequestId(it).setRequestStatus(ProductDataResponse.RequestStatus.SUCCESSFUL)
                    .setProductData(products.filterKeys { sku -> sku in skus }).setUnavailableSkus(skus - products.keys).build(),
            )
        }

        override fun getPurchaseUpdates(reset: Boolean) = reply("updates:$reset") {
            val page = pages.removeFirst()
            listener.onPurchaseUpdatesResponse(
                PurchaseUpdatesResponseBuilder().setRequestId(it).setRequestStatus(PurchaseUpdatesResponse.RequestStatus.SUCCESSFUL)
                    .setUserData(user).setReceipts(page).setHasMore(pages.isNotEmpty()).build(),
            )
        }

        override fun purchase(sku: String) = reply("purchase:$sku") { deliverPurchase(it, sku) }

        fun deliverPurchase(id: RequestId, sku: String) = listener.onPurchaseResponse(
            PurchaseResponseBuilder().setRequestId(id).setRequestStatus(purchaseStatus).apply {
                if (purchaseStatus == PurchaseResponse.RequestStatus.SUCCESSFUL) setUserData(user).setReceipt(receipt("r-$sku", sku))
            }.build(),
        )

        override fun modifySubscription(sku: String, mode: ProrationMode) = reply("modify:$sku:$mode") {
            modification.onModifySubscriptionResponse(
                ModifySubscriptionResponseBuilder().setRequestId(it).setRequestStatus(modifyStatus).apply {
                    if (modifyStatus == ModifySubscriptionResponse.RequestStatus.SUCCESSFUL) {
                        setUserData(user).setReceipts(listOf(receipt("old", "a", canceled = true), receipt("new", sku)))
                    }
                }.build(),
            )
        }

        override fun notifyFulfillment(receiptId: String, result: FulfillmentResult) {
            calls += "fulfill:$receiptId:$result"
        }
    }

    private fun receipt(id: String, termSku: String, canceled: Boolean = false): Receipt = ReceiptBuilder()
        .setReceiptId(id).setSku("parent").setTermSku(termSku).setProductType(ProductType.SUBSCRIPTION).setPurchaseDate(Date(1_000))
        .apply { if (canceled) setCancelDate(Date(2_000)) }.build()

    private val api = FakeApi()
    private var unclaimed = 0
    private val client = AppstoreBillingClient(ContextWrapper(null), api, Dispatchers.Unconfined, { unclaimed++ }, queryTimeoutMillis = 200)

    /** Yanıtlar, gerçekte olduğu gibi istek döndükten sonra verilir. */
    private fun <T> call(block: suspend () -> T): T = runBlocking {
        val replies = launch {
            while (true) {
                api.pendingReplies.removeFirstOrNull()?.invoke()
                kotlinx.coroutines.delay(1)
            }
        }
        try {
            block()
        } finally {
            replies.cancel()
        }
    }

    @Test
    fun `urunler yuzerli sorgulanir ve donemler ISO bicimine cevrilir`() {
        api.products["annual"] = ProductBuilder().setSku("annual").setProductType(ProductType.SUBSCRIPTION).setTitle("Yıllık")
            .setDescription("A").setPrice("$59.99").setSmallIconUrl("https://example.com/i.png").setSubscriptionPeriod("Annual")
            .setFreeTrialPeriod("BiWeekly")
            .setPromotions(listOf(Promotion("Introductory", listOf(PromotionPlan("Monthly", "$4.99", 2))))).build()
        val products = call { client.getProducts((1..149).map { "sku$it" }.toSet() + "annual") }
        assertEquals(listOf("products:100", "products:50"), api.calls.drop(1))
        val annual = products.single()
        assertEquals(
            AmazonProduct(
                "annual", AmazonProductType.SUBSCRIPTION, "Yıllık", "A", "$59.99", "P1Y", "P2W", AmazonIntroductoryPrice("$4.99", "P1M", 2),
            ),
            annual,
        )
    }

    @Test
    fun `satin alma makbuzu ve kullanici doner`() {
        val outcome = call { client.purchase("annual") } as AmazonPurchaseOutcome.Completed
        assertEquals(AmazonUser("amzn-user", "US"), outcome.purchases.user)
        assertEquals(AmazonReceipt("r-annual", "parent", "annual", AmazonProductType.SUBSCRIPTION, false), outcome.purchases.receipts.single())
        assertTrue("SDK teslimi kendiliğinden bildirmemeli", api.calls.none { it.startsWith("fulfill") })
        client.notifyFulfilled("r-annual")
        assertEquals("fulfill:r-annual:FULFILLED", api.calls.last())
    }

    @Test
    fun `her basarisiz durum bir nedene cevrilir`() {
        for (status in PurchaseResponse.RequestStatus.entries - PurchaseResponse.RequestStatus.SUCCESSFUL) {
            api.purchaseStatus = status
            assertEquals(status.name, (call { client.purchase("a") } as AmazonPurchaseOutcome.Failed).reason.name)
        }
        for (status in ModifySubscriptionResponse.RequestStatus.entries - ModifySubscriptionResponse.RequestStatus.SUCCESSFUL) {
            api.modifyStatus = status
            assertEquals(status.name, (call { client.modifySubscription("a", true) } as AmazonPurchaseOutcome.Failed).reason.name)
        }
    }

    @Test
    fun `plan degisimi kapanan ve yeni makbuzu dondurur`() {
        val outcome = call { client.modifySubscription("b", immediate = true) } as AmazonPurchaseOutcome.Completed
        assertEquals(listOf("old" to true, "new" to false), outcome.purchases.receipts.map { it.receiptId to it.isCanceled })
        call { client.modifySubscription("b", immediate = false) }
        assertEquals(listOf("modify:b:IMMEDIATE", "modify:b:DEFERRED"), api.calls.drop(1))
    }

    @Test
    fun `makbuz sayfalari ayni kapsamla sonuna dek okunur`() {
        api.pages += listOf(receipt("1", "a"), receipt("2", "b"))
        api.pages += listOf(receipt("2", "b"), receipt("3", "c"))
        assertEquals(listOf("1", "2", "3"), call { client.getPurchases(all = true) }.receipts.map { it.receiptId })
        assertEquals(listOf("updates:true", "updates:true"), api.calls.drop(1))
    }

    @Test
    fun `sorgu hatasi ve yanitsizlik acik hatadir`() {
        api.userStatus = UserDataResponse.RequestStatus.NOT_SUPPORTED
        assertTrue(assertThrows(AmazonBillingException::class.java) { call { client.getUser() } }.notSupported)
        api.userStatus = UserDataResponse.RequestStatus.FAILED
        assertFalse(assertThrows(AmazonBillingException::class.java) { call { client.getUser() } }.notSupported)
        api.answer = false
        assertThrows(AmazonBillingException::class.java) { call { client.getUser() } }
    }

    @Test
    fun `sorgu hatasi Amazon un ham durumunu tasir, yanitsizlik tasimaz`() {
        api.userStatus = UserDataResponse.RequestStatus.NOT_SUPPORTED
        assertEquals("NOT_SUPPORTED", assertThrows(AmazonBillingException::class.java) { call { client.getUser() } }.storeCode)
        api.userStatus = UserDataResponse.RequestStatus.FAILED
        val failed = assertThrows(AmazonBillingException::class.java) { call { client.getUser() } }
        assertEquals("FAILED", failed.storeCode)
        // Ham kod yalnız durum adıdır; kullanıcı kimliği ya da makbuz içermez.
        assertFalse(failed.storeCode!!.contains("amzn-user"))
        api.answer = false
        assertNull(assertThrows(AmazonBillingException::class.java) { call { client.getUser() } }.storeCode)
    }

    @Test
    fun `beklemesi iptal edilen satin almanin yaniti sahipsiz bildirilir`() = runBlocking {
        api.answer = false
        val job = launch(Dispatchers.Unconfined) { client.purchase("a") }
        job.cancel()
        job.join()
        api.deliverPurchase(api.lastId!!, "a")
        assertEquals(1, unclaimed)
        api.purchaseStatus = PurchaseResponse.RequestStatus.FAILED
        api.deliverPurchase(RequestId(), "a")
        assertEquals(1, unclaimed)
    }

    @Test
    fun `taninmayan donem null olur`() {
        assertNull(AmazonPeriod.toIso("Fortnightly"))
        assertEquals("P6M", AmazonPeriod.toIso("SemiAnnual"))
    }

    @Test
    fun `cekirdek SDK fabrikayi adiyla bulur`() {
        assertEquals(AmazonBillingClientFactory.IMPLEMENTATION, AppstoreBillingClientFactory::class.java.name)
        assertTrue(Class.forName(AmazonBillingClientFactory.IMPLEMENTATION).getDeclaredConstructor().newInstance() is AmazonBillingClientFactory)
    }
}
