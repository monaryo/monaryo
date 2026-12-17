package com.monaryo

import com.monaryo.internal.Iso8601
import com.monaryo.internal.JsonParser
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class JsonParsingTest {

    @Test
    fun `sozlesmedeki abone ornegi cozulur`() {
        val (info, created) = JsonParser.parseSubscriberResponse(Fixtures.SUBSCRIBER)
        assertNull(created)
        assertEquals("user_42", info.appUserId)
        assertEquals("\$anon:3f1c", info.originalAppUserId)
        assertEquals(Iso8601.parse("2026-12-01T10:00:00Z"), info.firstSeenAt)
        assertEquals("https://apps.apple.com/account/subscriptions", info.managementUrl)

        val premium = info.entitlements.getValue("premium")
        assertTrue(premium.isActive)
        assertTrue(info.isEntitlementActive("premium"))
        assertEquals("com.acme.premium.annual", premium.productId)
        assertEquals(Store.APPLE, premium.store)
        assertEquals(PeriodType.NORMAL, premium.periodType)
        assertTrue(premium.willRenew)
        assertFalse(premium.isSandbox)
        assertNull(premium.billingIssueDetectedAt)
        assertNull(premium.unsubscribeDetectedAt)
        assertEquals(Iso8601.parse("2027-12-01T10:05:00Z"), premium.expiresAt)

        val sub = info.subscriptions.single()
        assertEquals(SubscriptionStatus.ACTIVE, sub.status)
        assertEquals(59_990_000L, sub.priceMicros)
        assertEquals("USD", sub.currency)

        val nonSub = info.nonSubscriptions.single()
        assertEquals(Store.GOOGLE, nonSub.store)
        assertEquals("GPA.1234-5678", nonSub.transactionId)
        assertNull(info.transferred)
    }

    @Test
    fun `identify yaniti created ve satin alma yaniti transferred alanini tasir`() {
        val (_, created) = JsonParser.parseSubscriberResponse(Fixtures.subscriber("u1", extra = ""","created": true"""))
        assertEquals(true, created)
        val (info, _) = JsonParser.parseSubscriberResponse(Fixtures.subscriber("u1", extra = ""","transferred": false"""))
        assertEquals(false, info.transferred)
    }

    @Test
    fun `etkin olmayan hak ve bilinmeyen enum degerleri guvenle cozulur`() {
        val body = """{ "subscriber": { "appUserId": "u", "entitlements": { "pro": { "identifier": "pro", "isActive": false,
            "productId": "x", "store": "galaxy", "periodType": "weird", "purchasedAt": "2026-12-01T10:05:00.123Z" } },
            "subscriptions": [ { "productId": "x", "store": "google", "status": "on_hold", "periodType": "trial" } ] } }"""
        val (info, _) = JsonParser.parseSubscriberResponse(body)
        val pro = info.entitlements.getValue("pro")
        assertFalse(pro.isActive)
        assertTrue(info.activeEntitlements.isEmpty())
        assertEquals(Store.UNKNOWN, pro.store)
        assertEquals(PeriodType.UNKNOWN, pro.periodType)
        assertEquals(SubscriptionStatus.UNKNOWN, info.subscriptions.single().status)
        assertEquals(PeriodType.TRIAL, info.subscriptions.single().periodType)
        assertNull(info.subscriptions.single().priceMicros)
        assertEquals(Iso8601.parse("2026-12-01T10:05:00Z")!!.time + 123, pro.purchasedAt!!.time)
    }

    @Test
    fun `sozlesmedeki teklif ornegi cozulur`() {
        val raw = JsonParser.parseOfferings(Fixtures.OFFERINGS)
        assertEquals("default", raw.currentOfferingId)
        val offering = raw.offerings.single()
        assertEquals("Standart teklif", offering.description)
        assertTrue(offering.metadata.isEmpty())
        assertEquals(listOf("\$annual", "\$monthly"), offering.packages.map { it.identifier })
        assertEquals("premium_annual:annual-base", offering.packages[0].googleProductId)
    }

    private fun monthlyWith(products: String) = JsonParser.parseOfferings(
        Fixtures.OFFERINGS.replace("\"identifier\": \"\$monthly\",", "\"identifier\": \"\$monthly\", \"products\": $products,"),
    ).offerings.single().packages

    @Test
    fun `web urunu cozulur, bozuk web alani teklifleri bozmaz`() {
        val web = """{ "web": { "productId": "premium_monthly", "provider": "mollie", "priceMicros": 9990000, "currency": "USD", "period": "P1M", "trialPeriod": null } }"""
        val packages = monthlyWith(web)
        assertNull(packages[0].webProduct)
        assertEquals(WebProduct("premium_monthly", "mollie", 9_990_000, "USD", "P1M", null), packages[1].webProduct)
        for (broken in listOf(
            "null", "7", "[]", "{}", """{ "web": null }""", """{ "web": "x" }""", """{ "web": { "productId": "p" } }""",
            """{ "web": { "productId": "p", "provider": "stripe", "priceMicros": "9", "currency": "USD" } }""",
            """{ "web": { "productId": "p", "provider": "stripe", "priceMicros": -1, "currency": "USD" } }""",
        )) {
            val parsed = monthlyWith(broken)
            assertEquals(broken, 2, parsed.size)
            assertNull(broken, parsed[1].webProduct)
        }
    }

    @Test
    fun `web magazalari cozulur, taninmayan magaza UNKNOWN olur`() {
        assertEquals(
            listOf(Store.STRIPE, Store.PADDLE, Store.IYZICO, Store.UNKNOWN),
            listOf("stripe", "paddle", "iyzico", "mollie").map(Store::fromValue),
        )
        assertEquals(listOf(Store.STRIPE, Store.PADDLE, Store.IYZICO), Store.entries.filter { it.isWeb })
    }

    @Test
    fun `hata govdesi tip guvenli hataya cevrilir`() {
        val e = JsonParser.parseError(422, Fixtures.ERROR_422)
        assertEquals("validation_failed", e.code)
        assertEquals(422, e.status)
        assertEquals("6a94abc", e.traceId)
        assertEquals(mapOf("appUserId" to "required"), e.fields)
        assertEquals("Unprocessable Entity", e.message)
        assertFalse(e.isTransient)
    }

    @Test
    fun `cozulemeyen hata govdesi genel koda duser`() {
        val e = JsonParser.parseError(502, "<html>bad gateway</html>")
        assertEquals(MonaryoException.UNKNOWN_ERROR, e.code)
        assertEquals(502, e.status)
        assertNull(e.traceId)
        assertTrue(e.isTransient)
        assertEquals(MonaryoException.INVALID_API_KEY, JsonParser.parseError(401, null).code)
    }

    @Test
    fun `bozuk basarili yanit invalid_response uretir`() {
        try {
            JsonParser.parseSubscriberResponse("{\"oops\":1}")
            fail("hata bekleniyordu")
        } catch (e: MonaryoException) {
            assertEquals(MonaryoException.INVALID_RESPONSE, e.code)
        }
    }

    @Test
    fun `iso8601 saat dilimi ofsetleri dogru ayrisir`() {
        val utc = Iso8601.parse("2026-12-12T09:30:00Z")!!
        assertEquals(utc, Iso8601.parse("2026-12-12T12:30:00+03:00"))
        assertEquals(utc, Iso8601.parse("2026-12-12T04:30:00-0500"))
        assertNull(Iso8601.parse("12/12/2026"))
    }
}
