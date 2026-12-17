package com.monaryo

import com.monaryo.internal.JsonParser
import com.monaryo.internal.PaywallParser
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/** Paywall test verileri: sözleşmedeki örnek belge (`contracts/examples/paywall-v1.example.json` kopyası). */
internal object PaywallFixtures {
    val DOCUMENT: String by lazy {
        requireNotNull(PaywallFixtures::class.java.classLoader!!.getResource("paywall-v1.example.json")).readText()
    }

    fun document(edit: (JSONObject) -> Unit = {}): JSONObject = JSONObject(DOCUMENT).also(edit)

    /** Sözleşme 3.4.1 biçiminde, paywall ve isteğe bağlı deney içeren teklif yanıtı. */
    fun offerings(
        document: JSONObject = document(),
        experiment: Boolean = true,
        packages: String = """
            { "identifier": "${'$'}annual", "platformProductIds": { "google": "premium_annual:annual-base" } },
            { "identifier": "${'$'}monthly", "platformProductIds": { "google": "premium_monthly:monthly-base" } }
        """.trimIndent(),
    ): String {
        val paywall = JSONObject().put("id", "default").put("version", 3).put("document", document)
        if (experiment) paywall.put("experimentId", "5f0c").put("variant", "b")
        val root = JSONObject(
            """{ "currentOfferingId": "default", "offerings": [ { "identifier": "default", "description": "Standart teklif",
               "metadata": {}, "packages": [ $packages ] } ] }""",
        )
        root.getJSONArray("offerings").getJSONObject(0).put("paywall", paywall)
        if (experiment) root.put("experiment", JSONObject().put("id", "5f0c").put("variant", "b"))
        return root.toString()
    }
}

class PaywallDocumentTest {

    @Test
    fun `ornek belge tip guvenli modellere cozulur`() {
        val doc = PaywallParser.parseDocument(PaywallFixtures.document())
        assertEquals(1, doc.schemaVersion)
        assertEquals("tr", doc.defaultLocale)
        assertTrue(doc.closeButton)
        assertEquals(setOf("tr", "en", "ar"), doc.strings.keys)
        assertEquals("Premium'a geç", doc.strings.getValue("tr").getValue("title"))
        assertEquals(12, doc.theme.cornerRadius)
        assertEquals(0xFFFFFFFFL, doc.theme.light.background)
        assertEquals(0xFF4268EAL, doc.theme.light.accent)
        assertEquals(0xFF0B1220L, doc.theme.dark.background)

        val types = doc.components.map { it::class.simpleName }
        assertEquals(listOf("Image", "Title", "Subtitle", "Features", "Packages", "Cta", "Legal"), types)

        val image = doc.components[0] as PaywallComponent.Image
        assertEquals("https://cdn.monaryo.com/paywall/hero.png", image.url)
        assertEquals(1.78f, image.aspectRatio, 0.0001f)
        assertEquals(ImageFit.COVER, image.fit)
        assertEquals("heroAlt", image.altKey)

        val features = doc.components[3] as PaywallComponent.Features
        assertEquals(listOf(FeatureIcon.CHECK, FeatureIcon.CLOUD, FeatureIcon.SHIELD), features.items.map { it.icon })
        assertEquals("f1Body", features.items[0].bodyKey)
        assertNull(features.items[1].bodyKey)

        val packages = doc.components[4] as PaywallComponent.Packages
        assertEquals(listOf("\$annual", "\$monthly"), packages.packageIds)
        assertEquals("\$annual", packages.defaultPackageId)
        assertEquals(PackagesStyle.LIST, packages.style)
        assertTrue(packages.showPricePerMonth)
        assertEquals(mapOf("\$annual" to "badgeBestValue"), packages.badges)

        val cta = doc.components[5] as PaywallComponent.Cta
        assertEquals("cta", cta.textKey)
        assertEquals("ctaTrial", cta.trialTextKey)

        val legal = doc.components[6] as PaywallComponent.Legal
        assertEquals("https://monaryo.com/legal/terms", legal.termsUrl)
        assertEquals("https://monaryo.com/legal/privacy", legal.privacyUrl)
        assertEquals("footnote", legal.footnoteKey)
    }

    @Test
    fun `varsayilanlar uygulanir ve spacer ile alfa kanalli renk cozulur`() {
        val doc = PaywallParser.parseDocument(
            PaywallFixtures.document {
                it.remove("closeButton")
                it.getJSONObject("theme").remove("cornerRadius")
                it.getJSONObject("theme").getJSONObject("light").put("accent", "#4268EA80")
                it.getJSONArray("components").put(JSONObject().put("type", "spacer").put("size", 16))
                it.getJSONArray("components").getJSONObject(4).put("style", "cards").put("showPricePerMonth", false)
            },
        )
        assertTrue(doc.closeButton)
        assertEquals(12, doc.theme.cornerRadius)
        assertEquals(0x804268EAL, doc.theme.light.accent)
        assertEquals(16, (doc.components.last() as PaywallComponent.Spacer).size)
        val packages = doc.components.filterIsInstance<PaywallComponent.Packages>().single()
        assertEquals(PackagesStyle.CARDS, packages.style)
        assertFalse(packages.showPricePerMonth)
    }

    @Test
    fun `desteklenmeyen sema surumu tipli hata uretir`() {
        try {
            PaywallParser.parseDocument(PaywallFixtures.document { it.put("schemaVersion", 2) })
            fail("hata bekleniyordu")
        } catch (e: MonaryoException.UnsupportedPaywallSchema) {
            assertEquals(MonaryoException.UNSUPPORTED_PAYWALL_SCHEMA, e.code)
            assertEquals(2, e.schemaVersion)
            assertNull(e.status)
        }
    }

    @Test
    fun `zorunlu bilesen ya da alan eksikse invalid_paywall uretir`() {
        val cases = listOf<(JSONObject) -> Unit>(
            { doc -> doc.getJSONArray("components").remove(4) },
            { doc -> doc.remove("theme") },
            { doc -> doc.getJSONObject("theme").getJSONObject("dark").put("text", "kirmizi") },
            { doc -> doc.put("defaultLocale", "de") },
        )
        for (edit in cases) {
            try {
                PaywallParser.parseDocument(PaywallFixtures.document(edit))
                fail("hata bekleniyordu")
            } catch (e: MonaryoException) {
                assertEquals(MonaryoException.INVALID_PAYWALL, e.code)
            }
        }
    }

    @Test
    fun `paywall ve deney alanli teklif yaniti cozulur`() {
        val raw = JsonParser.parseOfferings(PaywallFixtures.offerings())
        val paywall = raw.offerings.single().paywall!!
        assertEquals("default", paywall.id)
        assertEquals(3, paywall.version)
        assertEquals("5f0c", paywall.experimentId)
        assertEquals("b", paywall.variant)
        assertNull(paywall.documentError)
        assertEquals("tr", paywall.requireDocument().defaultLocale)
        assertEquals("5f0c", raw.experiment!!.id)
        assertEquals("b", raw.experiment!!.variant)
    }

    @Test
    fun `paywall alani olmayan eski yanit aynen cozulur`() {
        val raw = JsonParser.parseOfferings(Fixtures.OFFERINGS)
        assertNull(raw.offerings.single().paywall)
        assertNull(raw.experiment)
        assertEquals(2, raw.offerings.single().packages.size)
    }

    @Test
    fun `deneysiz paywall ve desteklenmeyen sema teklifleri bozmaz`() {
        val raw = JsonParser.parseOfferings(
            PaywallFixtures.offerings(document = PaywallFixtures.document { it.put("schemaVersion", 7) }, experiment = false),
        )
        val offering = raw.offerings.single()
        val paywall = offering.paywall!!
        assertNull(paywall.experimentId)
        assertNull(paywall.variant)
        assertNull(paywall.document)
        assertTrue(paywall.documentError is MonaryoException.UnsupportedPaywallSchema)
        assertNull(raw.experiment)
        assertEquals(2, offering.packages.size)
        try {
            paywall.requireDocument()
            fail("hata bekleniyordu")
        } catch (e: MonaryoException) {
            assertEquals(MonaryoException.UNSUPPORTED_PAYWALL_SCHEMA, e.code)
        }
    }
}
