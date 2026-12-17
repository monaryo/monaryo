package com.monaryo.kmp

import com.monaryo.kmp.internal.ModelParser
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

/** Geçici hak (sözleşme 7.7) ve Apple Ads kaynağının (sözleşme 3.15) ortak katmanı. */
class ProvisionalAccessTest {
    private lateinit var bridge: FakeNativeBridge

    private suspend fun configured(platform: String = "ios", offlinePurchaseAccess: Boolean? = null) {
        bridge = FakeNativeBridge(platform)
        Monaryo.bridgeOverride = { bridge }
        Monaryo.configure(SAMPLE_PUBLIC_KEY, offlinePurchaseAccess = offlinePurchaseAccess)
    }

    @AfterTest
    fun tearDown() = Monaryo.resetForTests()

    private fun info(provisional: String) = ModelParser.parseCustomerInfo(
        """{"appUserId":"user_42","entitlements":{"premium":{"identifier":"premium","isActive":true,"productId":"p","store":"apple"$provisional}}}""",
    )

    @Test
    fun provisionalFlagIsParsedAndDefaultsToFalse() {
        assertTrue(info(""","isProvisional":true""").entitlements.getValue("premium").isProvisional)
        assertTrue(info(""","isProvisional":true""").hasProvisionalEntitlements)
        assertFalse(info("").entitlements.getValue("premium").isProvisional)
        assertFalse(info("").hasProvisionalEntitlements)
    }

    @Test
    fun optionIsSentOnlyWhenGiven() = runTest {
        configured()
        assertFalse("offlinePurchaseAccess" in bridge.lastCall("configure").args)
        for (value in listOf(true, false)) {
            configured(offlinePurchaseAccess = value)
            assertEquals(JsonPrimitive(value), bridge.lastCall("configure").args["offlinePurchaseAccess"])
        }
    }

    @Test
    fun appleAdsTokenIsCollectedOnlyOnDemand() = runTest {
        configured()
        assertEquals(0, bridge.count("collectAppleAdsAttribution"))
        assertEquals(AppleAdsAttributionStatus.PENDING, Monaryo.collectAppleAdsAttribution())
        assertEquals(1, bridge.count("collectAppleAdsAttribution"))
        assertEquals(AppleAdsAttributionStatus.UNKNOWN, AppleAdsAttributionStatus.fromValue("later"))
    }

    @Test
    fun appleAdsFailuresKeepTheirCodes() = runTest {
        configured()
        bridge.responder = { call ->
            if (call.method == "collectAppleAdsAttribution") {
                Reply.Failure(buildJsonObject { put("code", "apple_ads_unavailable"); put("message", "Jeton alınamadı.") })
            } else {
                FakeNativeBridge.defaultReply(call)
            }
        }
        assertMonaryoError(MonaryoErrorCode.APPLE_ADS_UNAVAILABLE) { Monaryo.collectAppleAdsAttribution() }
        configured("android")
        assertMonaryoError(MonaryoErrorCode.UNSUPPORTED_PLATFORM) { Monaryo.collectAppleAdsAttribution() }
        assertEquals(0, bridge.count("collectAppleAdsAttribution"))
    }
}
