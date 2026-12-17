@file:OptIn(InternalMonaryoApi::class)

package com.monaryo

import com.monaryo.amazon.InternalMonaryoApi
import com.monaryo.internal.HttpResponse
import com.monaryo.internal.ProductType
import com.monaryo.internal.PurchaseFlowResult
import com.monaryo.internal.UnreportedPurchase
import com.monaryo.internal.UnreportedPurchaseStore
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException

/** Uygulama öne gelince yeniden tarama ve bildirilemeyen satın almaların kalıcı olarak yeniden denenmesi. */
class BackgroundSyncTest {

    private val env = TestEnv()
    private val minInterval = Monaryo.FOREGROUND_SYNC_MIN_INTERVAL_MILLIS

    private fun ok(user: String = "user_42", entitlement: String? = "premium") =
        HttpResponse(200, Fixtures.subscriber(user, entitlement))

    private fun purchaseBodies(): List<JSONObject> =
        env.http.requests.filter { it.url.endsWith("/sdk/v1/purchases") }.map { JSONObject(it.body!!) }

    private fun tokens(): List<String> = purchaseBodies().map { it.optString("purchaseToken", it.optString("receiptId")) }

    private fun unreported(): List<UnreportedPurchase> = UnreportedPurchaseStore(env.store, { env.now }, NoopLogger).all()

    private fun offline() {
        env.http.fallback = { throw IOException("bağlantı yok") }
    }

    private fun online() {
        env.http.fallback = { ok() }
    }

    // --- Öne gelince yeniden tarama ---

    @Test
    fun `uygulama one gelince Play satin almalari yeniden taranir`() = runBlocking {
        online()
        val monaryo = env.create(appUserId = "user_42")
        assertNotNull(env.onResume)
        assertTrue(env.events.isEmpty())

        // Uygulama arka plandayken bekleyen ödeme tamamlandı.
        env.billing.purchasesByType = mapOf(
            ProductType.SUBS to listOf(PlayObjects.purchase("premium_annual", "tok-yeni"), PlayObjects.purchase("eski", "tok-eski", acknowledged = true)),
            ProductType.INAPP to listOf(PlayObjects.purchase("lifetime", "tok-bekleyen", pending = true)),
        )
        env.onResume!!.invoke()

        assertEquals(listOf("query:subs", "query:inapp", "POST /sdk/v1/purchases"), env.events.toList())
        assertEquals(listOf("tok-yeni"), tokens())
        assertTrue(purchaseBodies().single().getBoolean("isSubscription"))
        assertTrue(monaryo.customerInfoFlow.value!!.isEntitlementActive("premium"))
    }

    @Test
    fun `tarama en kisa araliktan sik yapilmaz ve sonuclanan jeton yeniden gonderilmez`() = runBlocking {
        online()
        env.billing.purchasesByType = mapOf(ProductType.SUBS to listOf(PlayObjects.purchase("premium_annual", "tok")))
        env.create(appUserId = "user_42")
        val resume = env.onResume!!

        resume()
        val afterFirst = env.events.size
        assertEquals(listOf("tok"), tokens())
        // Etkinlik geçişleri de "öne geliş" sayılır; aralık dolmadan Play sorgulanmaz.
        repeat(5) {
            env.now += minInterval / 10
            resume()
        }
        assertEquals(afterFirst, env.events.size)

        env.now += minInterval
        resume()
        assertEquals(listOf("query:subs", "query:inapp"), env.events.drop(afterFirst))
        // Play onayı önbelleğine geç yansıtır; aynı jeton bu oturumda yeniden bildirilmez.
        assertEquals(listOf("tok"), tokens())
    }

    @Test
    fun `acilis taramasi ilk one gelisi karsilar, test store taranmaz`() = runBlocking {
        online()
        env.create(appUserId = "user_42", syncOnStart = true)
        val afterStart = env.events.toList()
        assertEquals(listOf("query:subs", "query:inapp"), afterStart)
        env.onResume!!.invoke()
        assertEquals(afterStart, env.events.toList())
        env.now += minInterval
        env.onResume!!.invoke()
        assertEquals(afterStart + afterStart, env.events.toList())

        val testStore = TestEnv()
        testStore.create(appUserId = "user_42", useTestStore = true)
        assertNull(testStore.onResume)
    }

    @Test
    fun `sunucunun reddettigi jeton her taramada yeniden gonderilmez`() = runBlocking {
        env.billing.purchasesByType = mapOf(ProductType.SUBS to listOf(PlayObjects.purchase("premium_annual", "tok-red")))
        env.http.fallback = { HttpResponse(422, """{"status":422,"code":"store_verification_failed"}""") }
        env.create(appUserId = "user_42")
        env.onResume!!.invoke()
        env.now += minInterval
        env.onResume!!.invoke()
        assertEquals(listOf("tok-red"), tokens())
        assertTrue(unreported().isEmpty())
    }

    @Test
    fun `suren satin alma sirasinda tarama yapilmaz`() = runBlocking {
        online()
        env.billing.products = mapOf(
            ProductType.SUBS to listOf(PlayObjects.subscription("premium_annual", Triple("annual-base", "₺599,99", 599_990_000L))),
        )
        val monaryo = env.create(appUserId = "user_42")
        env.http.enqueue(200, Fixtures.OFFERINGS)
        val annual = monaryo.getOfferings().current!!.annual!!
        env.billing.purchasesByType = mapOf(ProductType.SUBS to listOf(PlayObjects.purchase("premium_annual", "tok")))
        // Play ekranı kapanınca etkinlik öne gelir; o sırada satın alma hâlâ sürmektedir.
        env.billing.onLaunch = { env.onResume!!.invoke() }
        env.billing.nextFlowResult = PurchaseFlowResult.Success(listOf(PlayObjects.purchase("premium_annual", "tok")))
        monaryo.purchase(fakeActivity(), annual)

        assertEquals(listOf("tok"), tokens())
        assertTrue(env.events.none { it.startsWith("query:") })
    }

    // --- Bildirilemeyen satın almalar ---

    @Test
    fun `gozlemci kipinde bildirilemeyen satin alma saklanir ve one gelince yeniden gonderilir`() = runBlocking {
        offline()
        val monaryo = env.create(appUserId = "user_42", observerMode = true)
        val error = assertThrows(MonaryoException::class.java) {
            runBlocking { monaryo.recordPurchase("coins_100:paket", "tok-coin", isSubscription = false, presentedOfferingId = "default") }
        }
        assertEquals(MonaryoException.NETWORK_ERROR, error.code)
        val stored = unreported().single()
        assertEquals("google:tok-coin", stored.id)
        assertEquals("user_42", stored.appUserId)

        // Uygulama satın almayı kendisi onaylayıp tüketti: Play artık döndürmüyor.
        env.http.requests.clear()
        online()
        env.onResume!!.invoke()

        val body = purchaseBodies().single()
        assertEquals(
            mapOf(
                "appUserId" to "user_42", "store" to "google", "productId" to "coins_100", "purchaseToken" to "tok-coin",
                "isSubscription" to false, "presentedOfferingId" to "default", "observerMode" to true,
            ),
            body.toMap(),
        )
        assertTrue(unreported().isEmpty())
        assertTrue(monaryo.customerInfoFlow.value!!.isEntitlementActive("premium"))
        assertTrue(env.billing.consumed.isEmpty())
        // Yeniden deneme satın alma olayı üretmez.
        assertTrue(env.http.eventRequests.isEmpty())
    }

    @Test
    fun `bildirilemeyen satin alma sonraki acilista yeniden denenir`() = runBlocking {
        env.billing.products = mapOf(
            ProductType.SUBS to listOf(PlayObjects.subscription("premium_annual", Triple("annual-base", "₺599,99", 599_990_000L))),
        )
        val monaryo = env.create(appUserId = "user_42")
        env.http.enqueue(200, Fixtures.OFFERINGS)
        val annual = monaryo.getOfferings().current!!.annual!!
        env.billing.nextFlowResult = PurchaseFlowResult.Success(listOf(PlayObjects.purchase("premium_annual", "tok-sub")))
        repeat(3) { env.http.enqueue(503, null) }
        assertThrows(MonaryoException::class.java) { runBlocking { monaryo.purchase(fakeActivity(), annual) } }
        val failed = purchaseBodies().last()
        assertEquals(1, unreported().size)

        // Ağ hâlâ yok: kayıt korunur ve tek istek dizisiyle yetinilir.
        env.http.requests.clear()
        offline()
        env.create(appUserId = "user_42", syncOnStart = true)
        assertEquals(1, unreported().size)
        assertEquals(3, env.http.requests.size)

        env.http.requests.clear()
        online()
        val restarted = env.create(appUserId = "user_42", syncOnStart = true)
        // Gövde ilk denemeyle aynıdır: fiyat ve teklif bilgisi kaybolmaz.
        assertEquals(failed.toMap(), purchaseBodies().single().toMap())
        assertEquals(599_990_000L, purchaseBodies().single().getLong("priceMicros"))
        assertTrue(unreported().isEmpty())
        assertTrue(restarted.customerInfoFlow.value!!.isEntitlementActive("premium"))
        // Deneme `purchase_failed` ile sonuçlanmıştı; ikinci bir sonuç olayı gönderilmez.
        assertEquals(listOf("purchase_failed"), env.http.sentEvents().map { it.getString("type") })
    }

    @Test
    fun `cihazda duran islem taramayla bildirilir ve ikinci kez yeniden denenmez`() = runBlocking {
        offline()
        env.billing.purchasesByType = mapOf(ProductType.INAPP to listOf(PlayObjects.purchase("coins_100", "tok-coin")))
        env.create(appUserId = "user_42", consumables = setOf("coins_100"), syncOnStart = true)
        assertEquals(listOf("google:tok-coin"), unreported().map { it.id })
        // Tarama denedi; aynı turda yeniden deneme ikinci bir istek dizisi başlatmaz.
        assertEquals(3, env.http.requests.size)

        env.http.requests.clear()
        online()
        env.now += minInterval
        env.onResume!!.invoke()
        assertEquals(listOf("tok-coin"), tokens())
        assertEquals(listOf("tok-coin"), env.billing.consumed)
        assertTrue(unreported().isEmpty())
    }

    @Test
    fun `kalici ret kaydi siler, gecici hata korur`() = runBlocking {
        offline()
        val monaryo = env.create(appUserId = "user_42", observerMode = true)
        assertThrows(MonaryoException::class.java) { runBlocking { monaryo.recordPurchase("a", "tok-a") } }
        assertThrows(MonaryoException::class.java) { runBlocking { monaryo.recordPurchase("b", "tok-b") } }
        assertEquals(listOf("google:tok-a", "google:tok-b"), unreported().map { it.id })

        env.http.fallback = { HttpResponse(429, """{"status":429,"code":"rate_limited"}""") }
        env.onResume!!.invoke()
        assertEquals(2, unreported().size)

        env.http.requests.clear()
        env.http.fallback = { request ->
            if ("tok-a" in request.body.orEmpty()) HttpResponse(422, """{"status":422,"code":"store_verification_failed"}""") else ok()
        }
        env.now += minInterval
        env.onResume!!.invoke()
        assertEquals(listOf("tok-a", "tok-b"), tokens())
        assertTrue(unreported().isEmpty())

        // Çağrının kendisi kalıcı olarak reddedilirse kayıt hiç oluşmaz.
        env.http.fallback = { HttpResponse(422, """{"status":422,"code":"store_verification_failed"}""") }
        assertThrows(MonaryoException::class.java) { runBlocking { monaryo.recordPurchase("c", "tok-c") } }
        assertTrue(unreported().isEmpty())
    }

    @Test
    fun `bildirim satin almanin yapildigi kimlige yazilir`() = runBlocking {
        offline()
        val monaryo = env.create(appUserId = "user_a", observerMode = true)
        assertThrows(MonaryoException::class.java) { runBlocking { monaryo.recordPurchase("coins", "tok-a") } }

        env.http.fallback = { request ->
            when {
                request.url.endsWith("/identify") -> ok("user_b", entitlement = null)
                "tok-a" in request.body.orEmpty() -> ok("user_a", "coins")
                else -> ok("user_b", entitlement = null)
            }
        }
        monaryo.logIn("user_b")
        env.now += minInterval
        env.onResume!!.invoke()

        assertEquals("user_a", purchaseBodies().last().getString("appUserId"))
        assertTrue(unreported().isEmpty())
        // Başka abonenin yanıtı geçerli kullanıcının durumuna uygulanmaz.
        assertEquals("user_b", monaryo.customerInfoFlow.value!!.appUserId)
        assertFalse(monaryo.customerInfoFlow.value!!.isEntitlementActive("coins"))
        assertEquals("user_b", monaryo.getCustomerInfo().appUserId)
    }

    @Test
    fun `anonim kimlik baglaninca bekleyen bildirim yeni kimlikle gider`() = runBlocking {
        offline()
        val monaryo = env.create(observerMode = true)
        val anonymous = monaryo.appUserId
        assertThrows(MonaryoException::class.java) { runBlocking { monaryo.recordPurchase("coins", "tok-anon") } }
        assertEquals(anonymous, unreported().single().appUserId)

        env.http.fallback = { ok("user_b") }
        monaryo.logIn("user_b")
        assertEquals("user_b", unreported().single().appUserId)
        env.onResume!!.invoke()
        assertEquals("user_b", purchaseBodies().last().getString("appUserId"))
        assertTrue(unreported().isEmpty())
    }

    @Test
    fun `Amazon makbuzu da saklanir ve yeniden gonderilir`() = runBlocking {
        offline()
        val sdk = env.create(appUserId = "u1", billingStore = Store.AMAZON, observerMode = true)
        assertThrows(MonaryoException::class.java) {
            runBlocking { sdk.recordAmazonPurchase("r1", "amzn-user", priceMicros = 9_990_000L, currency = "USD", presentedOfferingId = "default") }
        }
        assertEquals("amazon:r1", unreported().single().id)

        env.http.requests.clear()
        env.http.fallback = { ok("u1") }
        env.onResume!!.invoke()
        assertEquals(
            mapOf(
                "appUserId" to "u1", "store" to "amazon", "receiptId" to "r1", "amazonUserId" to "amzn-user",
                "presentedOfferingId" to "default", "priceMicros" to 9_990_000, "currency" to "USD",
            ),
            purchaseBodies().single().toMap(),
        )
        assertTrue(unreported().isEmpty())
    }

    @Test
    fun `liste ust sinira ve yaslanmaya uyar, ilk kayit zamani korunur`() {
        val store = UnreportedPurchaseStore(env.store, { env.now }, NoopLogger)
        fun entry(token: String) = UnreportedPurchase("google", "user_42", token, productId = "p", createdAtMillis = env.now)

        repeat(UnreportedPurchaseStore.MAX_SIZE + 5) { store.add(entry("tok-$it")) }
        assertEquals(UnreportedPurchaseStore.MAX_SIZE, store.all().size)
        assertEquals("tok-5", store.all().first().token)

        // Yeniden başarısız olan kayıt yaşını sıfırlamaz.
        val firstSeen = env.now
        env.now += UnreportedPurchaseStore.MAX_AGE_MILLIS - 1
        store.add(entry("tok-5"))
        assertEquals(firstSeen, store.all().single { it.token == "tok-5" }.createdAtMillis)
        assertEquals(UnreportedPurchaseStore.MAX_SIZE, store.all().size)
        env.now += 1
        assertTrue(store.all().isEmpty())
        assertNull(env.store.getString("monaryo.purchases.unreported"))

        // Bozuk kayıt listeyi kullanılmaz bırakmaz.
        env.store.putString("monaryo.purchases.unreported", "{bozuk")
        assertTrue(store.all().isEmpty())
        store.add(entry("tok-yeni"))
        assertEquals(listOf("tok-yeni"), store.all().map { it.token })
    }
}
