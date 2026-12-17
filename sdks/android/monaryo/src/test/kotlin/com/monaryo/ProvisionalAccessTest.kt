package com.monaryo

import com.android.billingclient.api.Purchase
import com.monaryo.internal.HttpRequest
import com.monaryo.internal.HttpResponse
import com.monaryo.internal.ProductType
import com.monaryo.internal.PurchaseFlowResult
import com.monaryo.internal.ResponseSignature
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.IOException
import java.net.URI
import java.util.Date

/** Sunucuya ulaşılamazken yapılan satın almanın geçici hakkı (sözleşme 7.7). */
class ProvisionalAccessTest {

    private val user = "user_42"
    private val start = 1_800_000_000_000L
    private val day = 86_400_000L

    /** Yanıtlarını imzalayan, satın alma ucu kapatılabilen sahte sunucu. */
    private inner class Server(map: String? = map(), debuggable: Boolean = false) {
        val env = TestEnv(now = start).apply { isDebuggable = debuggable }
        val signer = TestSigner()
        var down = false
        var signed = true
        var map: String? = map

        /** `null` ise satın alma ucuna ulaşılamaz. */
        var purchaseStatus: Int? = null

        init {
            env.http.fallback = ::handle
            env.billing.products = mapOf(
                ProductType.SUBS to listOf(PlayObjects.subscription("premium_annual", Triple("annual-base", "₺599,99", 599_990_000L))),
            )
            buys(purchase())
        }

        fun purchase(
            token: String = "tok-1",
            pending: Boolean = false,
            acknowledged: Boolean = false,
            time: Long = env.now,
            account: String? = Monaryo.obfuscate(user),
        ) = PlayObjects.purchase("premium_annual", token, pending, acknowledged, time, account)

        fun buys(purchase: Purchase) {
            env.billing.nextFlowResult = PurchaseFlowResult.Success(listOf(purchase))
            env.billing.purchasesByType = mapOf(ProductType.SUBS to listOf(purchase))
        }

        fun create(
            appUserId: String? = user,
            mode: EntitlementVerificationMode = EntitlementVerificationMode.INFORMATIONAL,
            offline: Boolean? = null,
            consumables: Set<String> = emptySet(),
            observer: Boolean = false,
        ) = env.create(
            appUserId = appUserId, verification = mode, signingKeys = listOf(signer.publicKeyBase64),
            offlinePurchaseAccess = offline, consumables = consumables, observerMode = observer,
        )

        private fun handle(request: HttpRequest): HttpResponse {
            if (down) throw IOException("bağlantı yok")
            val uri = URI(request.url)
            var status = 200
            var body = Fixtures.subscriber(user)
            when {
                uri.path == "/sdk/v1/offerings" -> {
                    body = JSONObject(Fixtures.OFFERINGS).apply { map?.let { put("productEntitlements", JSONObject(it)) } }.toString()
                    if (!signed) return HttpResponse(200, body, emptyMap())
                }
                uri.path == "/sdk/v1/purchases" -> {
                    status = purchaseStatus ?: throw IOException("bağlantı yok")
                    body = if (status == 200) Fixtures.subscriber(user, "premium") else """{ "status": $status, "code": "x", "title": "x" }"""
                }
                uri.path.endsWith("/identify") -> body = Fixtures.subscriber(user, extra = ""","created": true""")
            }
            val path = uri.rawPath + (uri.rawQuery?.let { "?$it" } ?: "")
            return HttpResponse(status, body, signer.sign(request.headers[ResponseSignature.HEADER_NONCE], request.method, path, status, body, env.now))
        }

        private var pkg: Package? = null

        /** Teklifleri (ve imzalı eşlemeyi) alıp paketi sonraki satın almalar için saklar. */
        suspend fun load(monaryo: Monaryo) {
            pkg = monaryo.getOfferings().current!!.availablePackages.first()
        }

        suspend fun buy(monaryo: Monaryo): PurchaseResult = monaryo.purchase(fakeActivity(), pkg!!)

        suspend fun failure(monaryo: Monaryo): String? = try {
            buy(monaryo)
            null
        } catch (e: MonaryoException) {
            e.code
        }

        fun purchaseBodies() = env.http.requests.filter { it.url.endsWith("/sdk/v1/purchases") }.map { JSONObject(it.body!!).toString() }

        fun sentEvents() = env.http.sentEvents().map { it.getString("type") }
    }

    private fun map(environment: String = "production", product: String = "premium_annual", store: String = "google", max: Long = 259_200, extra: String = "") =
        """{ "environment": "$environment", "maxAccessSeconds": $max, "products": [{ "store": "$store", "productId": "$product", "entitlements": ["premium"]$extra }] }"""

    @Test
    fun `ag yokken satin alma gecici hak acar ve sonuc olayi ertelenir`() = runBlocking {
        val server = Server()
        val monaryo = server.create()
        server.load(monaryo)
        server.down = true

        val info = server.buy(monaryo).customerInfo
        val premium = info.entitlements.getValue("premium")
        assertTrue(premium.isActive && premium.isProvisional && !premium.willRenew && !premium.isSandbox)
        assertEquals(Store.GOOGLE, premium.store)
        assertEquals(Date(start + 3 * day), premium.expiresAt)
        assertTrue(info.hasProvisionalEntitlements)
        assertEquals(VerificationResult.NOT_REQUESTED, info.verification)
        assertEquals(info, monaryo.customerInfoFlow.value)
        assertTrue(monaryo.getCustomerInfo().isEntitlementActive("premium"))
        assertEquals(emptyList<String>(), server.sentEvents())
        assertTrue(monaryo.pendingEvents().isEmpty())
    }

    @Test
    fun `sunucu donunce ayni govde gonderilir ve sunucunun yaniti gecer`() = runBlocking {
        val server = Server()
        val monaryo = server.create()
        server.load(monaryo)
        server.buy(monaryo)
        server.purchaseStatus = 200

        val info = monaryo.getCustomerInfo(forceRefresh = true)
        // GET yanıtında hak yok: geçici hak bittiği için sunucunun yanıtı olduğu gibi döner.
        assertFalse(info.isEntitlementActive("premium"))
        val bodies = server.purchaseBodies()
        assertTrue(bodies.size >= 2)
        assertEquals(1, bodies.toSet().size)
        assertEquals("default", JSONObject(bodies.last()).getString("presentedOfferingId"))
        assertEquals(listOf("purchase_completed"), server.sentEvents())
        assertEquals("default", server.env.http.sentEvents().single().getString("offeringId"))
    }

    @Test
    fun `one gelince yapilan tarama da ilk govdeyi gonderir ve olayi bir kez yazar`() = runBlocking {
        val server = Server()
        val monaryo = server.create()
        server.load(monaryo)
        server.buy(monaryo)
        server.purchaseStatus = 200
        server.env.onResume!!.invoke()
        assertEquals(1, server.purchaseBodies().toSet().size)
        assertEquals(listOf("purchase_completed"), server.sentEvents())
        val info = monaryo.customerInfoFlow.value!!
        assertTrue(info.isEntitlementActive("premium"))
        assertFalse(info.hasProvisionalEntitlements)
    }

    @Test
    fun `sunucu sonradan reddederse hak kapanir ve ayni jeton bir daha hak acmaz`() = runBlocking {
        val server = Server()
        val monaryo = server.create()
        server.load(monaryo)
        server.buy(monaryo)
        server.purchaseStatus = 422
        assertFalse(monaryo.getCustomerInfo(forceRefresh = true).isEntitlementActive("premium"))
        assertEquals(listOf("purchase_failed"), server.sentEvents())
        server.purchaseStatus = null
        assertEquals("network_error", server.failure(monaryo))
        assertFalse(monaryo.getCustomerInfo().hasProvisionalEntitlements)
    }

    @Test
    fun `yalniz 5xx hak acar`() = runBlocking {
        for ((status, grants) in mapOf(500 to true, 503 to true, 400 to false, 401 to false, 409 to false, 422 to false, 429 to false)) {
            val server = Server()
            val monaryo = server.create()
            server.load(monaryo)
            server.purchaseStatus = status
            assertEquals("$status", grants, server.failure(monaryo) == null)
            assertEquals("$status", grants, monaryo.getCustomerInfo().hasProvisionalEntitlements)
        }
    }

    @Test
    fun `bekleyen, onaylanmis, tuketilebilir, baska hesaba ait ya da suresi gecmis satin alma hak acmaz`() = runBlocking {
        val server = Server()
        val cases = listOf(
            server.purchase(pending = true),
            server.purchase(acknowledged = true),
            server.purchase(account = null),
            server.purchase(account = Monaryo.obfuscate("user_43")),
            server.purchase(time = start - 3 * day),
        )
        val monaryo = server.create()
        server.load(monaryo)
        for (purchase in cases) {
            server.buys(purchase)
            assertTrue(server.failure(monaryo) != null)
            assertFalse(monaryo.getCustomerInfo().hasProvisionalEntitlements)
        }
        val consumable = Server()
        val other = consumable.create(consumables = setOf("premium_annual"))
        consumable.load(other)
        assertEquals("network_error", consumable.failure(other))
    }

    @Test
    fun `esleme yoksa, imzasizsa, urunu icermiyorsa ya da debug derlemede canli ortamsa hak acilmaz`() = runBlocking {
        val maps = listOf(null, map("production", product = "baska"), map("production", store = "apple"), map("xcode"), """{ "products": "bozuk" }""")
        for (value in maps) {
            val server = Server()
            val monaryo = server.create()
            server.load(monaryo)
            // İkinci imzalı yanıt öncekinin yerine geçer.
            server.map = value
            server.load(monaryo)
            assertEquals("$value", "network_error", server.failure(monaryo))
        }
        val unsigned = Server().apply { signed = false }
        val monaryo = unsigned.create()
        unsigned.load(monaryo)
        assertEquals("network_error", unsigned.failure(monaryo))

        val debug = Server(debuggable = true)
        val debugMonaryo = debug.create()
        debug.load(debugMonaryo)
        assertEquals("network_error", debug.failure(debugMonaryo))

        val sandbox = Server(map = map("sandbox"), debuggable = true)
        val sandboxMonaryo = sandbox.create()
        sandbox.load(sandboxMonaryo)
        assertTrue(sandbox.buy(sandboxMonaryo).customerInfo.entitlements.getValue("premium").isSandbox)
    }

    @Test
    fun `varsayilan yalniz informational kipinde aciktir`() = runBlocking {
        val cases = listOf(
            Triple(EntitlementVerificationMode.INFORMATIONAL, null, true),
            Triple(EntitlementVerificationMode.INFORMATIONAL, false, false),
            Triple(EntitlementVerificationMode.ENFORCED, null, false),
            Triple(EntitlementVerificationMode.ENFORCED, true, true),
            Triple(EntitlementVerificationMode.DISABLED, true, false),
        )
        for ((mode, offline, expected) in cases) {
            val server = Server()
            val monaryo = server.create(mode = mode, offline = offline)
            server.load(monaryo)
            assertEquals("$mode $offline", expected, server.failure(monaryo) == null)
        }
        val server = Server()
        val monaryo = server.create(offline = true, observer = true)
        server.load(monaryo)
        try {
            monaryo.recordPurchase(server.purchase())
            fail("hata beklenirdi")
        } catch (e: MonaryoException) {
            assertEquals("network_error", e.code)
        }
        assertFalse(monaryo.getCustomerInfo().hasProvisionalEntitlements)
    }

    @Test
    fun `sure satin alma anindan sayilir ve saat geri alininca yeniden baslamaz`() = runBlocking {
        val server = Server()
        val monaryo = server.create()
        server.load(monaryo)
        server.down = true
        server.buy(monaryo)
        server.env.now += 2 * day
        assertTrue(monaryo.getCustomerInfo().isEntitlementActive("premium"))
        server.env.now += day
        assertEquals("network_error", failureOf { monaryo.getCustomerInfo() })
        server.env.now -= 2 * day
        assertEquals("network_error", failureOf { monaryo.getCustomerInfo() })
    }

    @Test
    fun `urundeki kisa sure ve uc gunluk ust sinir uygulanir`() = runBlocking {
        for ((value, expected) in listOf(map("production", extra = ""","accessSeconds": 86400""") to day, map("production", max = 30 * 86_400) to 3 * day)) {
            val server = Server(map = value)
            val monaryo = server.create()
            server.load(monaryo)
            assertEquals(Date(start + expected), server.buy(monaryo).customerInfo.entitlements.getValue("premium").expiresAt)
        }
    }

    @Test
    fun `sunucuda etkin hak degismez ve Play'in geri aldigi satin alma hakki kapatir`() = runBlocking {
        val server = Server()
        val monaryo = server.create()
        server.load(monaryo)
        server.purchaseStatus = 200
        server.buy(monaryo)
        server.purchaseStatus = null
        server.buys(server.purchase("tok-2"))
        assertFalse(server.buy(monaryo).customerInfo.entitlements.getValue("premium").isProvisional)

        val refunded = Server()
        val other = refunded.create()
        refunded.load(other)
        refunded.down = true
        refunded.buy(other)
        refunded.env.billing.purchasesByType = emptyMap()
        refunded.env.onResume!!.invoke()
        assertNull(other.customerInfoFlow.value)
    }

    @Test
    fun `geri yukleme gecici hak acmaz`() = runBlocking {
        val server = Server()
        val monaryo = server.create()
        server.load(monaryo)
        assertEquals("network_error", failureOf { monaryo.restorePurchases() })
        assertFalse(monaryo.getCustomerInfo().hasProvisionalEntitlements)
    }

    @Test
    fun `hak yeniden acilista surer, cikista silinir ve anonim kullanicinin girisiyle tasinir`() = runBlocking {
        val server = Server()
        val monaryo = server.create()
        server.load(monaryo)
        server.down = true
        server.buy(monaryo)
        val reopened = server.create()
        assertTrue(reopened.customerInfoFlow.value!!.hasProvisionalEntitlements)
        server.down = false
        assertFalse(reopened.logOut().hasProvisionalEntitlements)

        val other = Server()
        val anonymous = other.create(appUserId = null)
        other.load(anonymous)
        other.buys(other.purchase(account = Monaryo.obfuscate(anonymous.appUserId)))
        other.buy(anonymous)
        assertTrue(anonymous.logIn(user).customerInfo.hasProvisionalEntitlements)
    }

    private suspend fun failureOf(block: suspend () -> Unit): String? = try {
        block()
        null
    } catch (e: MonaryoException) {
        e.code
    }
}
