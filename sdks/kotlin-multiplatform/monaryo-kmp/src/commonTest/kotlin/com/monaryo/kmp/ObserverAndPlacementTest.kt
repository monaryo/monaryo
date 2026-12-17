package com.monaryo.kmp

import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertIs
import kotlin.test.assertNull

class ObserverAndPlacementTest {
    private var bridge = FakeNativeBridge()

    private suspend fun configured(platform: String = "ios", observerMode: Boolean = false) {
        bridge = FakeNativeBridge(platform)
        Monaryo.bridgeOverride = { bridge }
        Monaryo.configure(SAMPLE_PUBLIC_KEY, observerMode = observerMode)
    }

    @AfterTest
    fun tearDown() = Monaryo.resetForTests()

    private fun JsonObject.text(key: String): String? = (this[key] as? JsonPrimitive)?.takeIf { it.isString }?.content

    @Test
    fun changeSubscriptionSendsReplacementModeAndOldProduct() = runTest {
        configured("android")
        val annual = Monaryo.getOfferings().current!!.annual!!
        Monaryo.changeSubscription(annual)
        val defaults = bridge.lastCall("changeSubscription").args
        assertEquals("\$annual", defaults.text("packageIdentifier"))
        assertEquals("automatic", defaults.text("replacementMode"))
        assertNull(defaults["oldProductId"])

        Monaryo.changeSubscription(annual, SubscriptionReplacementMode.DEFERRED, oldProductId = "premium_monthly")
        val args = bridge.lastCall("changeSubscription").args
        assertEquals("deferred", args.text("replacementMode"))
        assertEquals("premium_monthly", args.text("oldProductId"))
    }

    @Test
    fun changeSubscriptionCarriesNativeErrorAndReleasesLock() = runTest {
        configured("android")
        val annual = Monaryo.getOfferings().current!!.annual!!
        bridge.responder = { FakeNativeBridge.failure("no_active_subscription", "Etkin abonelik yok") }
        assertMonaryoError(MonaryoErrorCode.NO_ACTIVE_SUBSCRIPTION) { Monaryo.changeSubscription(annual) }
        bridge.responder = FakeNativeBridge::defaultReply
        Monaryo.purchase(annual)
    }

    @Test
    fun observerModeIsSentAndConflictsWithTestStore() = runTest {
        configured(observerMode = true)
        assertEquals(JsonPrimitive(true), bridge.lastCall("configure").args["observerMode"])
        assertMonaryoError(MonaryoErrorCode.CONFIGURATION_ERROR) {
            Monaryo.configure(SAMPLE_PUBLIC_KEY, useTestStore = true, observerMode = true)
        }
    }

    @Test
    fun recordPurchaseRequiresPlatformIdentifier() = runTest {
        configured("ios", observerMode = true)
        Monaryo.recordPurchase("com.example.premium", transactionId = "2000001")
        assertEquals("2000001", bridge.lastCall("recordPurchase").args.text("transactionId"))
        val missing = assertMonaryoError(MonaryoErrorCode.VALIDATION_FAILED) {
            Monaryo.recordPurchase("com.example.premium", purchaseToken = "token")
        }
        assertEquals(mapOf("transactionId" to "required"), missing.fields)

        configured("android", observerMode = true)
        Monaryo.recordPurchase("premium", purchaseToken = "token", isSubscription = true, presentedOfferingId = "default")
        val args = bridge.lastCall("recordPurchase").args
        assertEquals("token", args.text("purchaseToken"))
        assertEquals(JsonPrimitive(true), args["isSubscription"])
        assertMonaryoError(MonaryoErrorCode.VALIDATION_FAILED) { Monaryo.recordPurchase("premium", transactionId = "1") }
    }

    @Test
    fun amazonStoreIsSentAndObserverPurchaseIsRecorded() = runTest {
        configured("android", observerMode = true)
        assertEquals("google", bridge.lastCall("configure").args.text("androidStore"))
        Monaryo.configure(SAMPLE_PUBLIC_KEY, observerMode = true, androidStore = AndroidStore.AMAZON)
        assertEquals("amazon", bridge.lastCall("configure").args.text("androidStore"))
        Monaryo.recordAmazonPurchase("r1", "amzn-user", priceMicros = 4_990_000, currency = "USD")
        val args = bridge.lastCall("recordAmazonPurchase").args
        assertEquals("r1", args.text("receiptId"))
        assertEquals("amzn-user", args.text("amazonUserId"))
        assertEquals(JsonPrimitive(4_990_000L), args["priceMicros"])
        val invalid = assertMonaryoError(MonaryoErrorCode.VALIDATION_FAILED) {
            Monaryo.recordAmazonPurchase(" ", "amzn-user", priceMicros = 1)
        }
        assertEquals(mapOf("receiptId" to "required", "currency" to "required"), invalid.fields)

        configured("ios", observerMode = true)
        assertMonaryoError(MonaryoErrorCode.UNSUPPORTED_PLATFORM) { Monaryo.recordAmazonPurchase("r1", "amzn-user") }
    }

    @Test
    fun placementIsSentToOfferingsAndPaywall() = runTest {
        configured()
        Monaryo.getOfferings()
        assertNull(bridge.lastCall("getOfferings").args["placement"])
        Monaryo.getOfferings("onboarding")
        assertEquals("onboarding", bridge.lastCall("getOfferings").args.text("placement"))
        assertMonaryoError(MonaryoErrorCode.VALIDATION_FAILED) { Monaryo.getOfferings(" ") }

        bridge.responder = { FakeNativeBridge.failure("observer_mode_enabled", "Gözlemci kipi açık") }
        val result = assertIs<PaywallResult.Error>(Monaryo.presentPaywallForPlacement("onboarding"))
        assertEquals(MonaryoErrorCode.OBSERVER_MODE_ENABLED, result.error.code)
        assertEquals("onboarding", bridge.lastCall("presentPaywall").args.text("placement"))
    }
}
