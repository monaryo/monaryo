package com.monaryo.kmp

import com.monaryo.kmp.internal.Sha256
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertIs
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** 1.4.0: hata nedenleri, günlük düzeyi, geri yükleme seçeneği, uygulama içi iletiler, App Store niyeti ve hesap kimlikleri. */
class StoreFeaturesTest {
    private val bridge = FakeNativeBridge()

    private suspend fun configured(
        target: FakeNativeBridge = bridge,
        purchaseIntentListener: ((StorePurchaseIntent) -> Unit)? = null,
    ) {
        Monaryo.bridgeOverride = { target }
        Monaryo.configure(SAMPLE_PUBLIC_KEY, purchaseIntentListener = purchaseIntentListener)
    }

    @AfterTest
    fun tearDown() = Monaryo.resetForTests()

    // Hata nedenleri (sözleşme 7.5)

    @Test
    fun storeFailureCarriesReasonAndStoreCodeWithoutChangingTheCode() = runTest {
        configured()
        val annual = Monaryo.getOfferings().current!!.annual!!
        bridge.responder = { call ->
            if (call.method == "purchasePackage") {
                FakeNativeBridge.failure("store_problem", "Play hizmeti yanıt vermiyor") {
                    put("failureReason", "store_unavailable")
                    put("storeCode", "SERVICE_UNAVAILABLE(2)")
                }
            } else {
                FakeNativeBridge.defaultReply(call)
            }
        }
        val error = assertMonaryoError(MonaryoErrorCode.STORE_ERROR) { Monaryo.purchase(annual) }
        assertEquals(PurchaseFailureReason.STORE_UNAVAILABLE, error.failureReason)
        assertEquals("SERVICE_UNAVAILABLE(2)", error.storeCode)
        // Var olan kod eşlemesi ve ham kod değişmez.
        assertEquals("store_problem", error.nativeCode)
        assertFalse(error.userCancelled)
    }

    @Test
    fun cancelledAndStoreKitFailuresKeepTheirReasons() = runTest {
        configured()
        bridge.responder = { FakeNativeBridge.failure("purchase_cancelled", "İptal") { put("failureReason", "cancelled") } }
        val cancelled = assertMonaryoError(MonaryoErrorCode.PURCHASE_CANCELLED) { Monaryo.restorePurchases(syncWithAppStore = true) }
        assertTrue(cancelled.userCancelled)
        assertEquals(PurchaseFailureReason.CANCELLED, cancelled.failureReason)
        assertNull(cancelled.storeCode)

        bridge.responder = {
            FakeNativeBridge.failure("store_error", "Mağazaya ulaşılamadı") {
                put("failureReason", "network_error")
                put("storeCode", "StoreKitError.networkError")
            }
        }
        val store = assertMonaryoError(MonaryoErrorCode.STORE_ERROR) { Monaryo.restorePurchases() }
        assertEquals(PurchaseFailureReason.NETWORK_ERROR, store.failureReason)
        assertEquals("StoreKitError.networkError", store.storeCode)
    }

    @Test
    fun nonStoreFailuresHaveNoReason() = runTest {
        configured()
        bridge.responder = {
            FakeNativeBridge.failure("rate_limited", "Yavaşlayın") {
                put("status", 429)
                // Metin olmayan ya da boş değerler yok sayılır.
                put("failureReason", 3)
                put("storeCode", "")
            }
        }
        val error = assertMonaryoError(MonaryoErrorCode.RATE_LIMITED) { Monaryo.getCustomerInfo() }
        assertNull(error.failureReason)
        assertNull(error.storeCode)
    }

    @Test
    fun paywallErrorResultKeepsTheReason() = runTest {
        configured()
        bridge.responder = { call ->
            if (call.method == "presentPaywall") {
                FakeNativeBridge.failure("billing_unavailable", "Ödeme kapalı") {
                    put("failureReason", "billing_unavailable")
                    put("storeCode", "BILLING_UNAVAILABLE(3)")
                }
            } else {
                FakeNativeBridge.defaultReply(call)
            }
        }
        val result = assertIs<PaywallResult.Error>(Monaryo.presentPaywall())
        assertEquals(MonaryoErrorCode.STORE_NOT_AVAILABLE, result.error.code)
        assertEquals(PurchaseFailureReason.BILLING_UNAVAILABLE, result.error.failureReason)
        assertEquals("BILLING_UNAVAILABLE(3)", result.error.storeCode)
    }

    @Test
    fun failureReasonConstantsMatchTheContract() {
        assertEquals(
            listOf(
                "cancelled", "pending", "network_error", "store_unavailable", "billing_unavailable", "insufficient_funds",
                "feature_not_supported", "product_not_available", "product_already_owned", "product_not_owned", "offer_not_eligible", "offer_invalid",
                "not_entitled", "developer_error", "store_problem",
            ),
            listOf(
                PurchaseFailureReason.CANCELLED, PurchaseFailureReason.PENDING, PurchaseFailureReason.NETWORK_ERROR,
                PurchaseFailureReason.STORE_UNAVAILABLE, PurchaseFailureReason.BILLING_UNAVAILABLE,
                PurchaseFailureReason.INSUFFICIENT_FUNDS,
                PurchaseFailureReason.FEATURE_NOT_SUPPORTED, PurchaseFailureReason.PRODUCT_NOT_AVAILABLE,
                PurchaseFailureReason.PRODUCT_ALREADY_OWNED, PurchaseFailureReason.PRODUCT_NOT_OWNED,
                PurchaseFailureReason.OFFER_NOT_ELIGIBLE, PurchaseFailureReason.OFFER_INVALID, PurchaseFailureReason.NOT_ENTITLED,
                PurchaseFailureReason.DEVELOPER_ERROR, PurchaseFailureReason.STORE_PROBLEM,
            ),
        )
    }

    // Günlük düzeyi

    @Test
    fun logLevelDefaultsToWarnAndTravelsWithConfigure() = runTest {
        assertEquals(LogLevel.WARN, Monaryo.logLevel)
        configured()
        assertEquals("warn", bridge.lastCall("configure").args["logLevel"]?.jsonPrimitive?.content)
        assertEquals(0, bridge.count("setLogLevel"))
    }

    @Test
    fun logLevelSetBeforeConfigureIsAppliedByConfigure() = runTest {
        // Yapılandırmadan önce köprü yoktur: değer saklanır ve yapılandırma argümanıyla gider.
        Monaryo.logLevel = LogLevel.DEBUG
        assertEquals(LogLevel.DEBUG, Monaryo.logLevel)
        configured()
        assertEquals("debug", bridge.lastCall("configure").args["logLevel"]?.jsonPrimitive?.content)
        assertEquals(0, bridge.count("setLogLevel"))
    }

    @Test
    fun logLevelSetAfterConfigureIsForwardedWithoutWaiting() = runTest {
        configured()
        Monaryo.logLevel = LogLevel.NONE
        val call = bridge.lastCall("setLogLevel")
        assertEquals("none", call.args["level"]?.jsonPrimitive?.content)
        // Sonuç beklenmez: çağrı bekleyenlerle çakışmayan kimlikle gider.
        assertEquals(0, call.requestId)
        assertEquals(LogLevel.NONE, Monaryo.logLevel)
        // Köprü hata verse ya da çağrılamasa da atama hata fırlatmaz ve değer korunur.
        bridge.responder = { FakeNativeBridge.failure("validation_failed") }
        Monaryo.logLevel = LogLevel.ERROR
        bridge.responder = { Reply.Throw(IllegalStateException("simge yok")) }
        Monaryo.logLevel = LogLevel.INFO
        assertEquals(LogLevel.INFO, Monaryo.logLevel)
        assertEquals(3, bridge.count("setLogLevel"))
        // Sonraki yapılandırma son değeri taşır.
        bridge.responder = FakeNativeBridge::defaultReply
        configured()
        assertEquals("info", bridge.lastCall("configure").args["logLevel"]?.jsonPrimitive?.content)
    }

    @Test
    fun logLevelValuesMatchTheBridgeNames() {
        assertEquals(listOf("none", "error", "warn", "info", "debug"), LogLevel.entries.map { it.value })
        assertEquals(LogLevel.DEBUG, LogLevel.fromValue(" Debug "))
        assertEquals(LogLevel.NONE, LogLevel.fromValue("none"))
        assertNull(LogLevel.fromValue("verbose"))
        assertNull(LogLevel.fromValue(null))
    }

    // Geri yükleme seçeneği

    @Test
    fun restoreForwardsTheAppStoreSyncOption() = runTest {
        configured()
        Monaryo.restorePurchases()
        assertEquals(JsonPrimitive(false), bridge.lastCall("restorePurchases").args["syncWithAppStore"])
        val info = Monaryo.restorePurchases(syncWithAppStore = true)
        assertEquals(JsonPrimitive(true), bridge.lastCall("restorePurchases").args["syncWithAppStore"])
        assertEquals(info, Monaryo.cachedCustomerInfo)
        // Sessiz eşitleme App Store eşitlemesi istemez.
        Monaryo.syncPurchases()
        assertNull(bridge.lastCall("syncPurchases").args["syncWithAppStore"])
    }

    // Uygulama içi iletiler

    @Test
    fun inAppMessagesAreForwardedOnBothPlatforms() = runTest {
        // Yapılandırmadan önce bir şey yapmaz, hata da fırlatmaz.
        Monaryo.showInAppMessages()

        val android = FakeNativeBridge("android")
        configured(android)
        Monaryo.showInAppMessages()
        assertEquals(0, android.lastCall("showInAppMessages").requestId)
        // Yerel köprü reddetse ya da çağrılamasa da hata fırlatılmaz.
        android.responder = { FakeNativeBridge.failure("presentation_unavailable") }
        Monaryo.showInAppMessages()
        android.responder = { Reply.Throw(IllegalStateException("köprü yok")) }
        Monaryo.showInAppMessages()
        assertEquals(3, android.count("showInAppMessages"))

        // Android'de App Store ertelemesinin karşılığı yoktur; köprüye gönderilmez.
        Monaryo.deferStoreMessages()
        assertEquals(0, android.count("deferStoreMessages"))

        // iOS: erteleme köprüye gider, gösterme bekletilen App Store iletilerini açar.
        configured()
        Monaryo.deferStoreMessages()
        Monaryo.showInAppMessages()
        assertEquals(1, bridge.count("deferStoreMessages"))
        assertEquals(1, bridge.count("showInAppMessages"))
        bridge.responder = { FakeNativeBridge.failure("presentation_unavailable") }
        Monaryo.showInAppMessages()
        assertEquals(2, bridge.count("showInAppMessages"))
    }

    // Paywall özel değişkenleri

    @Test
    fun paywallVariablesAreForwardedToTheNativeSdk() = runTest {
        configured()
        Monaryo.setPaywallVariables(mapOf("firstName" to "Ada", "plan" to "pro"))
        assertEquals("""{"firstName":"Ada","plan":"pro"}""", bridge.lastCall("setPaywallVariables").args["variables"].toString())
        Monaryo.setPaywallVariables(emptyMap())
        assertEquals("{}", bridge.lastCall("setPaywallVariables").args["variables"].toString())
    }

    // App Store'dan başlatılan satın alma

    @Test
    fun withoutListenerNativeDefaultIsKept() = runTest {
        configured()
        assertEquals(JsonPrimitive(false), bridge.lastCall("configure").args["handlesPurchaseIntents"])
        assertFalse(bridge.handlesPurchaseIntents)
    }

    @Test
    fun deferredPurchaseIntentIsDeliveredAndCompleted() = runTest {
        val received = mutableListOf<StorePurchaseIntent>()
        configured { received += it }
        assertEquals(JsonPrimitive(true), bridge.lastCall("configure").args["handlesPurchaseIntents"])
        assertTrue(bridge.handlesPurchaseIntents)

        bridge.emitPurchaseIntent("""{"productIdentifier":"com.example.premium.annual","winBackOfferIdentifier":"winback50"}""")
        bridge.emitPurchaseIntent("""{"productIdentifier":"coins_100"}""")
        // Bozuk bildirim yok sayılır.
        bridge.emitPurchaseIntent("bozuk {")
        bridge.emitPurchaseIntent("""{"winBackOfferIdentifier":"x"}""")
        assertEquals(
            listOf(StorePurchaseIntent("com.example.premium.annual", "winback50"), StorePurchaseIntent("coins_100")),
            received,
        )

        val result = Monaryo.purchase(received.first())
        assertEquals("com.example.premium.annual", bridge.lastCall("purchaseIntent").args["productIdentifier"]?.jsonPrimitive?.content)
        assertEquals("2000001", result.transactionIdentifier)
        assertEquals(result.customerInfo, Monaryo.cachedCustomerInfo)
    }

    @Test
    fun listenerFailureDoesNotReachTheNativeThread() = runTest {
        configured { throw IllegalStateException("uygulama hatası") }
        bridge.emitPurchaseIntent("""{"productIdentifier":"coins_100"}""")
    }

    @Test
    fun reconfigureWithoutListenerRemovesTheHandler() = runTest {
        configured { }
        assertTrue(bridge.handlesPurchaseIntents)
        configured()
        assertFalse(bridge.handlesPurchaseIntents)
        assertEquals(JsonPrimitive(false), bridge.lastCall("configure").args["handlesPurchaseIntents"])
    }

    @Test
    fun purchaseIntentFailuresAndLockBehaveLikePurchase() = runTest {
        configured { }
        val intent = StorePurchaseIntent("coins_100")
        bridge.responder = { FakeNativeBridge.failure("product_not_available", "Bekleyen satın alma yok") }
        assertMonaryoError(MonaryoErrorCode.PRODUCT_NOT_AVAILABLE) { Monaryo.purchase(intent) }

        // Satın alma kilidi paket satın almasıyla ortaktır.
        val started = CompletableDeferred<Int>()
        bridge.responder = { call ->
            if (call.method == "purchaseIntent") {
                started.complete(call.requestId)
                Reply.Pending
            } else {
                FakeNativeBridge.defaultReply(call)
            }
        }
        val first = async { runCatching { Monaryo.purchase(intent) } }
        val requestId = started.await()
        assertMonaryoError(MonaryoErrorCode.PURCHASE_IN_PROGRESS) { Monaryo.purchase(intent) }
        bridge.complete(requestId, FakeNativeBridge.text(Fixtures.PURCHASE))
        assertEquals("com.example.premium.annual", first.await().getOrThrow().productIdentifier)
    }

    @Test
    fun purchaseIntentIsUnsupportedOnAndroid() = runTest {
        val android = FakeNativeBridge("android")
        configured(android) { }
        assertMonaryoError(MonaryoErrorCode.UNSUPPORTED_PLATFORM) { Monaryo.purchase(StorePurchaseIntent("coins_100")) }
        assertEquals(0, android.count("purchaseIntent"))
    }

    // Hesap kimlikleri (sözleşme 7.6)

    @Test
    fun accountIdentifiersMatchTheContractVectors() {
        assertEquals("573baabb-5ca4-5a23-b3a1-18d027eadd8d", Monaryo.appAccountToken("user_42"))
        assertEquals(
            "573baabb5ca42a23f3a118d027eadd8dc9bed70e40708a1b1ed9410b00feed0e",
            Monaryo.obfuscatedAccountId("user_42"),
        )
        // Saf işlevler: yapılandırma gerektirmez, aynı girdi aynı çıktıyı verir, farklı kimlik farklı değer üretir.
        assertFalse(Monaryo.isConfigured)
        assertEquals(Monaryo.appAccountToken("user_42"), Monaryo.appAccountToken("user_42"))
        assertFalse(Monaryo.appAccountToken("user_43") == Monaryo.appAccountToken("user_42"))
        val anonymous = Monaryo.appAccountToken("\$anon:6f1c2b9e-1d3a-4f6b-8c2d-0a1b2c3d4e5f")
        assertTrue(Regex("^[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$").matches(anonymous))
        // UTF-8: ASCII dışı kimlik de 64 küçük harf onaltılık karakter üretir.
        assertTrue(Regex("^[0-9a-f]{64}$").matches(Monaryo.obfuscatedAccountId("kullanıcı_ş")))
    }

    @Test
    fun sha256MatchesKnownVectors() {
        fun hex(text: String): String = Sha256.digest(text.encodeToByteArray()).joinToString("") { byte ->
            (byte.toInt() and 0xff).toString(16).padStart(2, '0')
        }
        assertEquals("e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", hex(""))
        assertEquals("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", hex("abc"))
        // İki bloğa taşan ileti (56 bayt): dolgu sınırı.
        assertEquals(
            "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1",
            hex("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"),
        )
        // 55 ve 64 baytlık iletiler: tek blok sınırının iki yanı.
        assertEquals("9f4390f8d30c2dd92ec9f095b65e2b9ae9b0a925a5258e241c9f1e910f734318", hex("a".repeat(55)))
        assertEquals("ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb", hex("a".repeat(64)))
    }
}
