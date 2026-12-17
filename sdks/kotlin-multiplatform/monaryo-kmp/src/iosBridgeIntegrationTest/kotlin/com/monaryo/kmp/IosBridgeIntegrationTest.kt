package com.monaryo.kmp

import com.monaryo.kmp.internal.IosNativeBridge
import com.monaryo.kmp.internal.MonaryoClient
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

/**
 * Uçtan uca köprü testi: Kotlin (cinterop) → C arayüzü → MonaryoKMPBridge (Swift) → MonaryoSwift zincirini gerçek
 * Swift nesne dosyalarıyla bağlayıp simülatörde çalıştırır. Yalnız `-PmonaryoKmpBridgeProducts=…` verildiğinde
 * derlenir (bkz. build.gradle.kts); ağa çıkmaz.
 */
class IosBridgeIntegrationTest {
    private fun client(): MonaryoClient = MonaryoClient(IosNativeBridge) { }

    @Test
    fun callsBeforeNativeConfigureAreRejectedBySwift() = runBlocking {
        val results = mutableListOf<Triple<Int, Boolean, String>>()
        IosNativeBridge.setHandlers({ id, success, json -> results += Triple(id, success, json) }, {})
        IosNativeBridge.invoke(41, "getAppUserId", "{}")
        IosNativeBridge.invoke(42, "noSuchMethod", "{}")
        assertEquals(listOf(41, 42), results.map { it.first })
        assertFalse(results[0].second)
        assertTrue(results[0].third.contains("not_configured"), results[0].third)
        assertTrue(results[1].third.contains("unknown_error"), results[1].third)
    }

    @Test
    fun configureAndIdentityRoundTripThroughSwift() = runBlocking {
        val client = client()
        withTimeout(30_000) {
            // Örnek anahtar ve yerel adres: gerçek sunucuya istek gitmez.
            client.configure(
                MonaryoClient.configureArgs(
                    apiKey = SAMPLE_PUBLIC_KEY,
                    appUserId = "kmp_link_test",
                    baseUrl = "http://127.0.0.1:9",
                    entitlementVerification = EntitlementVerificationMode.DISABLED,
                    signingPublicKeys = emptyList(),
                    useTestStore = true,
                    androidConsumableProductIds = emptySet(),
                ),
            )
            assertEquals("kmp_link_test", client.getAppUserId())
            assertFalse(client.isAnonymous())
            // Ulaşılamayan adres: Swift tarafındaki ağ hatası ortak kodda tek tip koda çevrilir.
            val error = try {
                client.getCustomerInfo(forceRefresh = true)
                null
            } catch (e: MonaryoException) {
                e
            }
            assertEquals(MonaryoErrorCode.NETWORK_ERROR, error?.code, error.toString())
        }
        assertEquals(0, client.pendingCallCount)
    }

    @Test
    fun swiftValidationErrorsAreNormalized() = runBlocking {
        val results = mutableListOf<Pair<Boolean, String>>()
        IosNativeBridge.setHandlers({ _, success, json -> results += success to json }, {})
        // Ortak doğrulama atlanarak Swift tarafının gizli anahtarı kendi başına da reddettiği sınanır (örnek değer).
        IosNativeBridge.invoke(51, "configure", """{"apiKey":"msk_ornek_anahtar"}""")
        assertEquals(1, results.size)
        assertFalse(results[0].first)
    }

    @Test
    fun storeFeaturesRoundTripThroughSwift() = runBlocking {
        // Günlük düzeyi yapılandırmadan bağımsızdır; Swift tarafı geçersiz adı reddeder.
        val results = mutableListOf<Pair<Boolean, String>>()
        IosNativeBridge.setHandlers({ _, success, json -> results += success to json }, {})
        IosNativeBridge.invoke(61, "setLogLevel", """{"level":"error"}""")
        IosNativeBridge.invoke(62, "setLogLevel", """{"level":"verbose"}""")
        IosNativeBridge.invoke(63, "showInAppMessages", "{}")
        assertEquals(listOf(true, false, true), results.map { it.first })
        assertTrue(results[1].second.contains("validation_failed"), results[1].second)

        val client = client()
        withTimeout(30_000) {
            client.configure(
                MonaryoClient.configureArgs(
                    apiKey = SAMPLE_PUBLIC_KEY,
                    appUserId = "kmp_link_test",
                    baseUrl = "http://127.0.0.1:9",
                    entitlementVerification = EntitlementVerificationMode.DISABLED,
                    signingPublicKeys = emptyList(),
                    useTestStore = true,
                    androidConsumableProductIds = emptySet(),
                    logLevel = LogLevel.DEBUG,
                    handlesPurchaseIntents = true,
                ),
            ) { }
            // Sonuç beklenmeyen çağrılar bekleyen kayıt bırakmaz.
            client.setLogLevel(LogLevel.WARN)
            client.showInAppMessages()
            // Saklı App Store niyeti yok: Swift köprüsü açık bir hatayla döner.
            val missing = try {
                client.purchase(StorePurchaseIntent("com.example.yok"))
                null
            } catch (e: MonaryoException) {
                e
            }
            assertEquals(MonaryoErrorCode.PRODUCT_NOT_AVAILABLE, missing?.code, missing.toString())
            // Geri yükleme seçeneği Swift'e ulaşır; Test Store'da bilgi sunucudan okunur ve ulaşılamayan adres ağ hatası verir.
            val restore = try {
                client.restorePurchases(syncWithAppStore = true)
                null
            } catch (e: MonaryoException) {
                e
            }
            assertEquals(MonaryoErrorCode.NETWORK_ERROR, restore?.code, restore.toString())
        }
        assertEquals(0, client.pendingCallCount)
        IosNativeBridge.setPurchaseIntentHandler(null)
    }
}
