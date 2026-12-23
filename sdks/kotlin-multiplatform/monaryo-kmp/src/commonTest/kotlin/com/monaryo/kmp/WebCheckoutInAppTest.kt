package com.monaryo.kmp

import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

/** Uygulamadan web ödemesi (sözleşme 3.11.7) ve kupon kodu (3.11.2, 1.5.0). */
class WebCheckoutInAppTest {
    private val bridge = FakeNativeBridge()

    private suspend fun configured(): Package {
        Monaryo.bridgeOverride = { bridge }
        Monaryo.configure(SAMPLE_PUBLIC_KEY)
        return Monaryo.getOfferings().current!!.annual!!
    }

    @AfterTest
    fun tearDown() = Monaryo.resetForTests()

    @Test
    fun sendsThePackageAndUpdatesCustomerInfo() = runTest {
        val annual = configured()
        val info = Monaryo.purchaseOnWeb(annual)
        val call = bridge.lastCall("purchaseOnWeb")
        assertEquals(annual.offeringIdentifier, call.args.getValue("offeringIdentifier").jsonPrimitive.content)
        assertEquals(annual.identifier, call.args.getValue("packageIdentifier").jsonPrimitive.content)
        assertEquals(info, Monaryo.cachedCustomerInfo)
    }

    @Test
    fun sendsTheTrimmedCouponCodeOnlyWhenGiven() = runTest {
        val annual = configured()
        Monaryo.purchaseOnWeb(annual, couponCode = "  YAZ25 ")
        assertEquals("YAZ25", bridge.lastCall("purchaseOnWeb").args.getValue("couponCode").jsonPrimitive.content)
        Monaryo.purchaseOnWeb(annual, couponCode = "   ")
        assertFalse("couponCode" in bridge.lastCall("purchaseOnWeb").args)
        Monaryo.purchaseOnWeb(annual)
        assertFalse("couponCode" in bridge.lastCall("purchaseOnWeb").args)
    }

    @Test
    fun keepsServerCouponCodes() = runTest {
        val annual = configured()
        bridge.responder = { call ->
            if (call.method == "purchaseOnWeb") FakeNativeBridge.failure("coupon_provider_unsupported", "Ret") {} else FakeNativeBridge.defaultReply(call)
        }
        assertMonaryoError(MonaryoErrorCode.COUPON_PROVIDER_UNSUPPORTED) { Monaryo.purchaseOnWeb(annual, couponCode = "YAZ25") }
    }

    @Test
    fun readsAvailabilityFromTheNativeSdk() = runTest {
        val annual = configured()
        assertTrue(Monaryo.isWebPurchaseAvailable(annual))
        assertEquals(annual.identifier, bridge.lastCall("isWebPurchaseAvailable").args.getValue("packageIdentifier").jsonPrimitive.content)
    }

    @Test
    fun keepsServerRuleCodes() = runTest {
        val annual = configured()
        for (code in listOf(
            MonaryoErrorCode.WEB_CHECKOUT_NOT_ALLOWED,
            MonaryoErrorCode.WEB_CHECKOUT_COUNTRY_NOT_ALLOWED,
            MonaryoErrorCode.CHECKOUT_FAILED,
            MonaryoErrorCode.PURCHASE_CANCELLED,
        )) {
            bridge.responder = { call ->
                if (call.method == "purchaseOnWeb") FakeNativeBridge.failure(code, "Ret") {} else FakeNativeBridge.defaultReply(call)
            }
            assertMonaryoError(code) { Monaryo.purchaseOnWeb(annual) }
        }
    }
}
