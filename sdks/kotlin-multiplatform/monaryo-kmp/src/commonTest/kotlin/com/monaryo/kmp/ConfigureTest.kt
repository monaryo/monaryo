package com.monaryo.kmp

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonPrimitive
import kotlin.io.encoding.Base64
import kotlin.io.encoding.ExperimentalEncodingApi
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertSame
import kotlin.test.assertTrue

class ConfigureTest {
    private val bridge = FakeNativeBridge()
    private var bridgesCreated = 0

    private fun install() {
        Monaryo.bridgeOverride = {
            bridgesCreated += 1
            bridge
        }
    }

    @AfterTest
    fun tearDown() = Monaryo.resetForTests()

    @Test
    fun quickStartSnippetConfiguresWithDefaults() = runTest {
        install()
        assertFalse(Monaryo.isConfigured)
        setupMonaryo(SAMPLE_PUBLIC_KEY)
        assertTrue(Monaryo.isConfigured)
        val args = bridge.lastCall("configure").args
        assertEquals(SAMPLE_PUBLIC_KEY, args["apiKey"]?.jsonPrimitive?.content)
        assertEquals("informational", args["entitlementVerification"]?.jsonPrimitive?.content)
        assertEquals(JsonPrimitive(false), args["useTestStore"])
        assertNull(args["appUserId"])
        assertNull(args["baseUrl"])
        assertEquals(0, args["signingPublicKeys"]?.jsonArray?.size)
        assertEquals(0, args["consumableProductIds"]?.jsonArray?.size)
    }

    @OptIn(ExperimentalEncodingApi::class)
    @Test
    fun configurePassesEveryOptionToTheBridge() = runTest {
        install()
        val key = Base64.Default.encode(ByteArray(32) { it.toByte() })
        Monaryo.configure(
            apiKey = SAMPLE_PUBLIC_KEY,
            appUserId = "user_42",
            baseUrl = " http://localhost:8080/ ",
            entitlementVerification = EntitlementVerificationMode.ENFORCED,
            signingPublicKeys = listOf(" $key ", key),
            useTestStore = true,
            androidConsumableProductIds = setOf("coins_100"),
        )
        val args = bridge.lastCall("configure").args
        assertEquals("user_42", args["appUserId"]?.jsonPrimitive?.content)
        assertEquals("http://localhost:8080", args["baseUrl"]?.jsonPrimitive?.content)
        assertEquals("enforced", args["entitlementVerification"]?.jsonPrimitive?.content)
        assertEquals(listOf(key), args["signingPublicKeys"]?.jsonArray?.map { it.jsonPrimitive.content })
        assertEquals(listOf("coins_100"), args["consumableProductIds"]?.jsonArray?.map { it.jsonPrimitive.content })
        assertEquals(JsonPrimitive(true), args["useTestStore"])
    }

    @Test
    fun secretKeyIsRejectedBeforeReachingTheBridge() = runTest {
        install()
        // Örnek değer: yalnız `msk_` önekinin reddedildiğini sınar.
        val error = assertMonaryoError(MonaryoErrorCode.SECRET_KEY_NOT_ALLOWED) { Monaryo.configure(apiKey = "msk_ornek_anahtar") }
        assertTrue(error.message!!.contains("msk_"))
        assertMonaryoError(MonaryoErrorCode.SECRET_KEY_NOT_ALLOWED) { Monaryo.configure(apiKey = "  msk_ornek_anahtar") }
        assertEquals(0, bridgesCreated, "Gizli anahtar için köprü oluşturulmamalı.")
        assertTrue(bridge.calls.isEmpty())
        assertFalse(Monaryo.isConfigured)
    }

    @Test
    fun invalidConfigurationIsRejected() = runTest {
        install()
        assertMonaryoError(MonaryoErrorCode.CONFIGURATION_ERROR) { Monaryo.configure(apiKey = "  ") }
        assertMonaryoError(MonaryoErrorCode.INVALID_API_KEY) { Monaryo.configure(apiKey = "abc") }
        assertMonaryoError(MonaryoErrorCode.INVALID_API_KEY) { Monaryo.configure(apiKey = "mpk_") }
        assertMonaryoError(MonaryoErrorCode.INVALID_API_KEY) { Monaryo.configure(apiKey = "$SAMPLE_PUBLIC_KEY ") }
        assertMonaryoError(MonaryoErrorCode.INVALID_APP_USER_ID) { Monaryo.configure(SAMPLE_PUBLIC_KEY, appUserId = "kötü kimlik") }
        assertMonaryoError(MonaryoErrorCode.INVALID_APP_USER_ID) { Monaryo.configure(SAMPLE_PUBLIC_KEY, appUserId = "\$anon:abc") }
        assertMonaryoError(MonaryoErrorCode.INVALID_APP_USER_ID) { Monaryo.configure(SAMPLE_PUBLIC_KEY, appUserId = "a".repeat(129)) }
        assertMonaryoError(MonaryoErrorCode.CONFIGURATION_ERROR) { Monaryo.configure(SAMPLE_PUBLIC_KEY, baseUrl = "ftp://example.com") }
        assertMonaryoError(MonaryoErrorCode.CONFIGURATION_ERROR) { Monaryo.configure(SAMPLE_PUBLIC_KEY, baseUrl = "https://") }
        assertMonaryoError(MonaryoErrorCode.CONFIGURATION_ERROR) { Monaryo.configure(SAMPLE_PUBLIC_KEY, signingPublicKeys = listOf("kisa")) }
        assertMonaryoError(MonaryoErrorCode.CONFIGURATION_ERROR) { Monaryo.configure(SAMPLE_PUBLIC_KEY, signingPublicKeys = listOf("AAAA")) }
        assertMonaryoError(MonaryoErrorCode.CONFIGURATION_ERROR) {
            Monaryo.configure(SAMPLE_PUBLIC_KEY, androidConsumableProductIds = setOf(" "))
        }
        assertTrue(bridge.calls.isEmpty())
    }

    @Test
    fun callsBeforeConfigureFailWithNotConfigured() = runTest {
        assertMonaryoError(MonaryoErrorCode.NOT_CONFIGURED) { Monaryo.getCustomerInfo() }
        assertMonaryoError(MonaryoErrorCode.NOT_CONFIGURED) { Monaryo.presentPaywall() }
        assertMonaryoError(MonaryoErrorCode.NOT_CONFIGURED) { Monaryo.presentFlow("onboarding") }
        assertNull(Monaryo.cachedCustomerInfo)
    }

    @Test
    fun nativeConfigureFailureIsNormalizedAndSticks() = runTest {
        install()
        bridge.responder = { call ->
            if (call.method == "configure") FakeNativeBridge.failure("invalid_configuration", "baseUrl geçerli bir adres değil.")
            else FakeNativeBridge.defaultReply(call)
        }
        val error = assertMonaryoError(MonaryoErrorCode.CONFIGURATION_ERROR) { Monaryo.configure(SAMPLE_PUBLIC_KEY) }
        assertEquals("invalid_configuration", error.nativeCode)
        // Sonraki çağrılar yerel katmana gitmeden aynı yapılandırma hatasını görür.
        val later = assertMonaryoError(MonaryoErrorCode.CONFIGURATION_ERROR) { Monaryo.getOfferings() }
        assertSame(error, later)
        assertEquals(0, bridge.count("getOfferings"))
    }

    @Test
    fun failedValidationKeepsThePreviousConfiguration() = runTest {
        install()
        Monaryo.configure(SAMPLE_PUBLIC_KEY)
        Monaryo.getCustomerInfo()
        assertMonaryoError(MonaryoErrorCode.INVALID_API_KEY) { Monaryo.configure(apiKey = "abc") }
        assertTrue(Monaryo.isConfigured)
        assertEquals("user_42", Monaryo.cachedCustomerInfo?.appUserId)
        assertEquals(1, bridgesCreated)
    }

    @Test
    fun callsMadeWhileConfiguringWaitForIt() = runTest {
        install()
        val configureSeen = CompletableDeferred<Int>()
        bridge.responder = { call ->
            if (call.method == "configure") {
                configureSeen.complete(call.requestId)
                Reply.Pending
            } else {
                FakeNativeBridge.defaultReply(call)
            }
        }
        val configuring = async { Monaryo.configure(SAMPLE_PUBLIC_KEY) }
        val requestId = configureSeen.await()
        val userId = async { Monaryo.getAppUserId() }
        testScheduler.runCurrent()
        assertEquals(0, bridge.count("getAppUserId"), "Yapılandırma bitmeden yerel çağrı yapılmamalı.")
        bridge.complete(requestId, Reply.Value(JsonNull))
        configuring.await()
        assertEquals("user_42", userId.await())
    }

    @Test
    fun identityCallsReturnBridgeValues() = runTest {
        install()
        Monaryo.configure(SAMPLE_PUBLIC_KEY)
        assertEquals("user_42", Monaryo.getAppUserId())
        assertFalse(Monaryo.isAnonymous())
        bridge.responder = { Reply.Value(JsonPrimitive("evet")) }
        assertMonaryoError(MonaryoErrorCode.UNEXPECTED_RESPONSE) { Monaryo.isAnonymous() }
        bridge.responder = { Reply.Value(JsonNull) }
        assertMonaryoError(MonaryoErrorCode.UNEXPECTED_RESPONSE) { Monaryo.getAppUserId() }
    }
}
