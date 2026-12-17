package com.monaryo.kmp

import com.monaryo.kmp.internal.IsoDate
import com.monaryo.kmp.internal.ModelParser
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertSame
import kotlin.test.assertTrue

class ModelParserTest {
    @Test
    fun webPaymentStoresAreRecognized() {
        val stores = listOf("stripe", "paddle", "iyzico", "mollie", "apple", "amazon", null).map(Store::fromValue)
        assertEquals(listOf(Store.STRIPE, Store.PADDLE, Store.IYZICO, Store.UNKNOWN, Store.APPLE, Store.AMAZON, Store.UNKNOWN), stores)
        assertEquals(listOf(true, true, true, false, false, false, false), stores.map { it.isWeb })
    }

    @Test
    fun isoDatesBecomeEpochMillis() {
        assertEquals(0L, IsoDate.parseMillis("1970-01-01T00:00:00Z"))
        assertEquals(1_797_067_800_000L, IsoDate.parseMillis("2026-12-12T09:30:00Z"))
        assertEquals(1_797_067_800_250L, IsoDate.parseMillis("2026-12-12T09:30:00.25Z"))
        assertEquals(1_797_067_800_123L, IsoDate.parseMillis("2026-12-12T09:30:00.123456Z"))
        assertEquals(1_797_067_800_000L, IsoDate.parseMillis("2026-12-12T12:30:00+03:00"))
        assertEquals(1_797_067_800_000L, IsoDate.parseMillis("2026-12-12T04:30:00-0500"))
        assertEquals(951_782_400_000L, IsoDate.parseMillis("2000-02-29T00:00:00Z"))
        assertEquals(-86_400_000L, IsoDate.parseMillis("1969-12-31T00:00:00Z"))
        assertNull(IsoDate.parseMillis("2026-02-30T00:00:00Z"))
        assertNull(IsoDate.parseMillis("2026-12-12"))
        assertNull(IsoDate.parseMillis("dün"))
    }

    @Test
    fun customerInfoIsParsed() {
        val info = ModelParser.parseCustomerInfo(Fixtures.CUSTOMER_INFO)
        assertEquals("user_42", info.appUserId)
        assertEquals("\$anon:6f1c2b9e-1d3a-4f6b-8c2d-0a1b2c3d4e5f", info.originalAppUserId)
        assertEquals(IsoDate.parseMillis("2026-11-01T08:00:00Z"), info.firstSeenAtMillis)
        assertEquals(1_797_067_800_000L, info.requestedAtMillis)
        assertEquals("https://apps.apple.com/account/subscriptions", info.managementUrl)
        assertEquals(VerificationResult.VERIFIED, info.verification)

        val premium = assertNotNull(info.entitlements["premium"])
        assertTrue(premium.isActive)
        assertEquals("com.example.premium.annual", premium.productId)
        assertEquals(Store.APPLE, premium.store)
        assertEquals(PeriodType.TRIAL, premium.periodType)
        assertEquals(IsoDate.parseMillis("2027-12-01T10:00:00Z")!! + 500, premium.expiresAtMillis)
        assertTrue(premium.willRenew)
        assertNull(premium.billingIssueDetectedAtMillis)

        // Sözleşmeye sonradan eklenen değerler hata değil UNKNOWN olur.
        val legacy = assertNotNull(info.entitlements["legacy"])
        assertEquals(Store.UNKNOWN, legacy.store)
        assertEquals(PeriodType.UNKNOWN, legacy.periodType)
        assertNull(legacy.purchasedAtMillis)

        assertEquals(setOf("premium"), info.activeEntitlements.keys)
        assertTrue(info.isEntitlementActive("premium"))
        assertFalse(info.isEntitlementActive("legacy"))
        assertFalse(info.isEntitlementActive("yok"))

        val subscription = info.subscriptions.single()
        assertEquals(SubscriptionStatus.IN_GRACE_PERIOD, subscription.status)
        assertEquals(PeriodType.NORMAL, subscription.periodType)
        assertEquals(IsoDate.parseMillis("2025-12-01T10:00:00Z"), subscription.originalPurchasedAtMillis)
        assertEquals(599_990_000L, subscription.priceMicros)
        assertEquals("TRY", subscription.currency)

        val purchase = info.nonSubscriptions.single()
        assertEquals(Store.GOOGLE, purchase.store)
        assertEquals("GPA.1", purchase.transactionId)
        assertTrue(purchase.isSandbox)
    }

    @Test
    fun customerInfoAcceptsServerWrapperAndMissingOptionalFields() {
        val info = ModelParser.parseCustomerInfo("""{"subscriber":{"appUserId":"u1","managementUrl":""}}""")
        assertEquals("u1", info.appUserId)
        assertEquals("u1", info.originalAppUserId)
        assertNull(info.managementUrl)
        assertTrue(info.entitlements.isEmpty())
        assertTrue(info.subscriptions.isEmpty())
        assertEquals(VerificationResult.NOT_REQUESTED, info.verification)
    }

    @Test
    fun malformedPayloadsBecomeUnexpectedResponse() {
        fun expect(json: String): MonaryoException {
            val error = assertFailsWith<MonaryoException> { ModelParser.parseCustomerInfo(json) }
            assertEquals(MonaryoErrorCode.UNEXPECTED_RESPONSE, error.code)
            return error
        }
        expect("bozuk {")
        expect("[]")
        assertTrue(expect("""{"entitlements":{}}""").message!!.contains("customerInfo.appUserId"))
        assertTrue(expect("""{"appUserId":"u","requestedAt":"dün"}""").message!!.contains("ISO 8601"))
        assertTrue(expect("""{"appUserId":"u","entitlements":{"p":{"identifier":"p","productId":"x"}}}""").message!!.contains("isActive"))
        assertTrue(expect("""{"appUserId":"u","subscriptions":{}}""").message!!.contains("dizi"))
        assertTrue(expect("""{"appUserId":"u","subscriptions":[{"productId":"p","priceMicros":"çok"}]}""").message!!.contains("priceMicros"))
        assertEquals(
            MonaryoErrorCode.UNEXPECTED_RESPONSE,
            assertFailsWith<MonaryoException> { ModelParser.parseOfferings("""{"offerings":[{"identifier":"d","availablePackages":[{"identifier":"p"}]}]}""") }.code,
        )
    }

    @Test
    fun offeringsAreParsed() {
        val offerings = ModelParser.parseOfferings(Fixtures.OFFERINGS)
        assertEquals(listOf("default", "winback"), offerings.all.keys.toList())
        val current = assertNotNull(offerings.current)
        assertSame(offerings["default"], current)
        assertNull(offerings["yok"])
        assertEquals("Varsayılan teklif", current.description)
        assertEquals(
            mapOf("badge" to "En popüler", "discount" to 20L, "ratio" to 0.5, "flags" to listOf(true, null), "nested" to mapOf("k" to "v")),
            current.metadata,
        )

        val annual = assertNotNull(current.annual)
        assertSame(annual, current.getPackage("\$annual"))
        assertEquals(PackageType.ANNUAL, annual.packageType)
        assertEquals("default", annual.offeringIdentifier)
        assertEquals("com.example.premium.annual", annual.product.identifier)
        assertEquals("Yıllık", annual.product.title)
        assertEquals(599.99, annual.product.price)
        assertEquals("₺599,99", annual.product.priceString)
        assertEquals(599_990_000L, annual.product.priceMicros)
        assertEquals("TRY", annual.product.currencyCode)
        assertEquals("P1Y", annual.product.subscriptionPeriod)
        assertEquals("annual-base", annual.product.basePlanId)
        assertTrue(annual.product.hasPrice)
        assertNull(current.monthly)

        val coins = assertNotNull(current.getPackage("coins"))
        assertEquals(PackageType.CUSTOM, coins.packageType)
        assertTrue(coins.product.isTestStoreProduct)
        assertFalse(coins.product.hasPrice)
        assertEquals("", coins.product.title)
        assertNull(coins.product.subscriptionPeriod)

        val winback = assertNotNull(offerings["winback"])
        assertNull(winback.description)
        assertTrue(winback.availablePackages.isEmpty())
    }

    @Test
    fun offeringsWithoutCurrentOrWithUnknownCurrentHaveNoCurrent() {
        assertNull(ModelParser.parseOfferings("""{"offerings":[]}""").current)
        assertNull(ModelParser.parseOfferings("""{"currentOfferingId":"yok","offerings":[]}""").current)
    }

    @Test
    fun offersAreParsed() {
        val offers = ModelParser.parseOffers(Fixtures.OFFERS)
        assertEquals(3, offers.size)

        val promotional = offers[0]
        assertEquals(Store.APPLE, promotional.store)
        assertEquals(StoreOfferKind.PROMOTIONAL, promotional.kind)
        assertEquals("promo50", promotional.offerIdentifier)
        assertEquals("%50 indirim", promotional.displayName)
        assertTrue(promotional.isEligible)
        assertTrue(promotional.requiresSignature)
        assertNull(promotional.code)
        assertNull(promotional.redemptionUrl)

        val code = offers[1]
        assertEquals(Store.GOOGLE, code.store)
        assertEquals(StoreOfferKind.OFFER_CODE, code.kind)
        assertEquals("ABC123", code.code)
        assertEquals("https://play.google.com/redeem?code=ABC123", code.redemptionUrl)

        // Bilinmeyen tür UNKNOWN olur, ham değer korunur; eksik alanlar varsayılan alır.
        val future = offers[2]
        assertEquals(StoreOfferKind.UNKNOWN, future.kind)
        assertEquals("future_kind", future.rawKind)
        assertEquals("", future.displayName)
        assertFalse(future.isEligible)

        assertTrue(ModelParser.parseOffers("""{"offers":[]}""").isEmpty())
        assertEquals(
            MonaryoErrorCode.UNEXPECTED_RESPONSE,
            assertFailsWith<MonaryoException> { ModelParser.parseOffers("""{"offers":[{"store":"apple","kind":"promotional"}]}""") }.code,
        )
    }

    @Test
    fun offerRoundTripsThroughContractJson() {
        val original = ModelParser.parseOffers(Fixtures.OFFERS)
        val encoded = """{"offers":[${original.joinToString(",") { ModelParser.offerToJson(it).toString() }}]}"""
        assertEquals(original, ModelParser.parseOffers(encoded))
    }

    @Test
    fun purchaseLogInAndAttributeResultsAreParsed() {
        val purchase = ModelParser.parsePurchaseResult(Fixtures.PURCHASE)
        assertEquals("com.example.premium.annual", purchase.productIdentifier)
        assertEquals("2000001", purchase.transactionIdentifier)
        assertTrue(purchase.customerInfo.isEntitlementActive("premium"))
        val pending = ModelParser.parsePurchaseResult(
            """{"customerInfo":${Fixtures.CUSTOMER_INFO},"productIdentifier":"p","transactionIdentifier":null}""",
        )
        assertEquals("", pending.transactionIdentifier)

        val logIn = ModelParser.parseLogInResult("""{"customerInfo":${Fixtures.CUSTOMER_INFO},"created":true}""")
        assertTrue(logIn.created)
        assertEquals("user_42", logIn.customerInfo.appUserId)
        // Sunucunun `/identify` biçimi de kabul edilir.
        val server = ModelParser.parseLogInResult("""{"subscriber":{"appUserId":"u9"}}""")
        assertFalse(server.created)
        assertEquals("u9", server.customerInfo.appUserId)

        val attributes = ModelParser.parseSetAttributesResult("""{"updated":2,"deleted":1.0,"ignored":["${'$'}ip"]}""")
        assertEquals(SetAttributesResult(updated = 2, deleted = 1, ignored = listOf("\$ip")), attributes)
    }
}
