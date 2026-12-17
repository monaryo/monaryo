package com.monaryo.kmp

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertIs
import kotlin.test.assertNull
import kotlin.test.assertTrue

class PurchaseAndPresentationTest {
    private var bridge = FakeNativeBridge()

    private suspend fun configured(platform: String = "ios") {
        bridge = FakeNativeBridge(platform)
        Monaryo.bridgeOverride = { bridge }
        Monaryo.configure(SAMPLE_PUBLIC_KEY)
    }

    @AfterTest
    fun tearDown() = Monaryo.resetForTests()

    private fun JsonObject.text(key: String): String? = (this[key] as? JsonPrimitive)?.takeIf { it.isString }?.content

    @Test
    fun purchaseSendsPackageIdentifiers() = runTest {
        configured()
        val annual = Monaryo.getOfferings().current!!.annual!!
        val result = Monaryo.purchase(annual)
        assertEquals("2000001", result.transactionIdentifier)
        val args = bridge.lastCall("purchasePackage").args
        assertEquals("default", args.text("offeringIdentifier"))
        assertEquals("\$annual", args.text("packageIdentifier"))
        assertNull(args["offer"])
        assertEquals(0, bridge.count("purchasePackageWithOffer"))
    }

    @Test
    fun purchaseWithOfferSendsContractOfferObject() = runTest {
        configured()
        val annual = Monaryo.getOfferings().current!!.annual!!
        val offers = Monaryo.getOffers(productId = "  com.example.premium.annual ")
        assertEquals("com.example.premium.annual", bridge.lastCall("getOffers").args.text("productId"))
        Monaryo.getOffers()
        assertNull(bridge.lastCall("getOffers").args["productId"])

        Monaryo.purchase(annual, offer = offers.first())
        val offer = bridge.lastCall("purchasePackageWithOffer").args["offer"]!!.jsonObject
        assertEquals("apple", offer.text("store"))
        assertEquals("promotional", offer.text("kind"))
        assertEquals("promo50", offer.text("offerIdentifier"))
        assertEquals(JsonPrimitive(true), offer["eligible"])
        assertEquals(JsonPrimitive(true), offer["requiresSignature"])
        assertEquals(JsonNull, offer["code"])
    }

    @Test
    fun secondPurchaseWhileOneIsInFlightIsRejected() = runTest {
        configured()
        val annual = Monaryo.getOfferings().current!!.annual!!
        val started = CompletableDeferred<Int>()
        bridge.responder = { call ->
            if (call.method == "purchasePackage") {
                started.complete(call.requestId)
                Reply.Pending
            } else {
                FakeNativeBridge.defaultReply(call)
            }
        }
        // Hata üst kapsamı iptal etmesin diye sonuç değer olarak taşınır.
        val first = async { runCatching { Monaryo.purchase(annual) } }
        val requestId = started.await()
        assertMonaryoError(MonaryoErrorCode.PURCHASE_IN_PROGRESS) { Monaryo.purchase(annual) }
        bridge.complete(requestId, FakeNativeBridge.failure("purchase_cancelled", "Kullanıcı iptal etti"))
        val cancelled = assertMonaryoError(MonaryoErrorCode.PURCHASE_CANCELLED) { first.await().getOrThrow() }
        assertTrue(cancelled.userCancelled)
        // Kilit serbest kaldı: yeni satın alma başlayabilir.
        bridge.responder = FakeNativeBridge::defaultReply
        assertEquals("com.example.premium.annual", Monaryo.purchase(annual).productIdentifier)
    }

    @Test
    fun offerCodeRedemptionForwardsTheOffer() = runTest {
        configured()
        Monaryo.presentOfferCodeRedemption()
        assertNull(bridge.lastCall("presentOfferCodeRedemption").args["offer"])
        val code = Monaryo.getOffers()[1]
        Monaryo.presentOfferCodeRedemption(code)
        assertEquals("ABC123", bridge.lastCall("presentOfferCodeRedemption").args["offer"]!!.jsonObject.text("code"))
    }

    @Test
    fun paywallResultsAreMapped() = runTest {
        configured()
        assertEquals(PaywallResult.Cancelled, Monaryo.presentPaywall())
        assertNull(bridge.lastCall("presentPaywall").args["offeringIdentifier"])

        bridge.responder = { FakeNativeBridge.text("""{"type":"purchased","customerInfo":${Fixtures.CUSTOMER_INFO}}""") }
        val purchased = assertIs<PaywallResult.Purchased>(Monaryo.presentPaywall(offeringId = " winback "))
        assertEquals("winback", bridge.lastCall("presentPaywall").args.text("offeringIdentifier"))
        assertTrue(purchased.customerInfo.isEntitlementActive("premium"))
        // Satın alma sonucu önbelleğe ve akışa yansır.
        assertEquals(purchased.customerInfo, Monaryo.cachedCustomerInfo)

        bridge.responder = { FakeNativeBridge.text("""{"type":"restored","customerInfo":${Fixtures.CUSTOMER_INFO_EXPIRED}}""") }
        val restored = assertIs<PaywallResult.Restored>(Monaryo.presentPaywall())
        assertEquals(restored.customerInfo, Monaryo.cachedCustomerInfo)
    }

    @Test
    fun paywallPresentationErrorsAreResultsNotExceptions() = runTest {
        configured()
        // Android köprüsü hatayı sonuç yükünde taşır.
        bridge.responder = {
            FakeNativeBridge.text("""{"type":"error","error":{"code":"paywall_no_packages","message":"Paket yok"}}""")
        }
        val inPayload = assertIs<PaywallResult.Error>(Monaryo.presentPaywall())
        assertEquals(MonaryoErrorCode.PAYWALL_NO_PACKAGES, inPayload.error.code)
        assertEquals("Paket yok", inPayload.error.message)

        // iOS köprüsü hatayı reddederek bildirir; kod tek tipe çevrilir.
        bridge.responder = { FakeNativeBridge.failure("paywall_unavailable", "Geçerli (current) teklif yok.") }
        val rejected = assertIs<PaywallResult.Error>(Monaryo.presentPaywall())
        assertEquals(MonaryoErrorCode.PAYWALL_NOT_AVAILABLE, rejected.error.code)
        assertEquals("paywall_unavailable", rejected.error.nativeCode)

        bridge.responder = { FakeNativeBridge.failure("presentation_unavailable", "Etkin pencere yok") }
        assertEquals(MonaryoErrorCode.PRESENTATION_UNAVAILABLE, assertIs<PaywallResult.Error>(Monaryo.presentPaywall()).error.code)

        bridge.responder = { FakeNativeBridge.text("""{"type":"baska"}""") }
        assertEquals(MonaryoErrorCode.UNEXPECTED_RESPONSE, assertIs<PaywallResult.Error>(Monaryo.presentPaywall()).error.code)
    }

    @Test
    fun customerCenterResultsAndOptionsAreMapped() = runTest {
        configured()
        assertEquals(CustomerCenterResult.Dismissed, Monaryo.presentCustomerCenter())
        val defaults = bridge.lastCall("presentCustomerCenter").args["options"]!!.jsonObject
        assertEquals(buildJsonObject { put("strings", JsonObject(emptyMap())) }, defaults)

        bridge.responder = { FakeNativeBridge.text("""{"type":"restored","customerInfo":${Fixtures.CUSTOMER_INFO}}""") }
        val restored = assertIs<CustomerCenterResult.Restored>(
            Monaryo.presentCustomerCenter(
                CustomerCenterOptions(
                    supportEmail = " destek@example.com ",
                    supportUrl = " ",
                    locale = "tr-TR",
                    strings = mapOf("title" to "Aboneliğim"),
                ),
            ),
        )
        assertEquals(restored.customerInfo, Monaryo.cachedCustomerInfo)
        val options = bridge.lastCall("presentCustomerCenter").args["options"]!!.jsonObject
        assertEquals("destek@example.com", options.text("supportEmail"))
        assertNull(options["supportUrl"])
        assertEquals("tr-TR", options.text("localeOverride"))
        assertEquals("Aboneliğim", options["strings"]!!.jsonObject["title"]!!.jsonPrimitive.content)

        bridge.responder = { FakeNativeBridge.failure("presentation_unavailable", "Etkin Activity yok") }
        val error = assertIs<CustomerCenterResult.Error>(Monaryo.presentCustomerCenter())
        assertEquals(MonaryoErrorCode.PRESENTATION_UNAVAILABLE, error.error.code)

        // Paywall'a özgü `cancelled` Customer Center'da geçerli bir sonuç değildir.
        bridge.responder = { FakeNativeBridge.text("""{"type":"cancelled"}""") }
        assertEquals(MonaryoErrorCode.UNEXPECTED_RESPONSE, assertIs<CustomerCenterResult.Error>(Monaryo.presentCustomerCenter()).error.code)
    }

    @Test
    fun attributesAreValidatedAndSerialized() = runTest {
        configured()
        val result = Monaryo.setAttributes(mapOf("plan" to "pro", "\$email" to "a@example.com", "eski" to null))
        assertEquals(SetAttributesResult(1, 0, emptyList()), result)
        val json = bridge.lastCall("setAttributes").args.text("attributesJson")
        assertEquals("""{"plan":"pro","${'$'}email":"a@example.com","eski":null}""", json)

        assertEquals(mapOf("attributes" to "required"), assertMonaryoError(MonaryoErrorCode.VALIDATION_FAILED) { Monaryo.setAttributes(emptyMap()) }.fields)
        val tooMany = (1..51).associate { "k$it" to "v" }
        assertEquals(mapOf("attributes" to "too_many"), assertMonaryoError(MonaryoErrorCode.VALIDATION_FAILED) { Monaryo.setAttributes(tooMany) }.fields)
        val invalid = assertMonaryoError(MonaryoErrorCode.VALIDATION_FAILED) {
            Monaryo.setAttributes(mapOf("\$ip" to "1.2.3.4", "1kötü" to "x", "uzun" to "a".repeat(501), "emoji" to "😀".repeat(500)))
        }
        assertEquals(mapOf("\$ip" to "unknown_reserved_key", "1kötü" to "invalid_key", "uzun" to "too_long"), invalid.fields)
        assertEquals(1, bridge.count("setAttributes"))
    }

    @Test
    fun attributeShortcutsUsePlatformKeys() = runTest {
        suspend fun lastKeys(): Set<String> =
            Json.parseToJsonElement(bridge.lastCall("setAttributes").args.text("attributesJson")!!).jsonObject.keys

        configured("ios")
        Monaryo.setEmail("a@example.com")
        assertEquals(setOf("\$email"), lastKeys())
        Monaryo.setDisplayName("Ada")
        assertEquals(setOf("\$displayName"), lastKeys())
        Monaryo.setPhoneNumber(null)
        assertEquals(setOf("\$phoneNumber"), lastKeys())
        Monaryo.setPushToken("jeton")
        assertEquals(setOf("\$apnsTokens"), lastKeys())
        Monaryo.setAdvertisingId("idfa")
        assertEquals(setOf("\$idfa"), lastKeys())
        Monaryo.setAttConsentStatus(AttConsentStatus.AUTHORIZED)
        assertEquals("""{"${'$'}attConsentStatus":"authorized"}""", bridge.lastCall("setAttributes").args.text("attributesJson"))

        configured("android")
        Monaryo.setPushToken("jeton")
        assertEquals(setOf("\$fcmTokens"), lastKeys())
        Monaryo.setAdvertisingId("gaid")
        assertEquals(setOf("\$gpsAdId"), lastKeys())
        assertMonaryoError(MonaryoErrorCode.UNSUPPORTED_PLATFORM) { Monaryo.setAttConsentStatus(AttConsentStatus.DENIED) }
        assertEquals(2, bridge.count("setAttributes"))
    }
}
