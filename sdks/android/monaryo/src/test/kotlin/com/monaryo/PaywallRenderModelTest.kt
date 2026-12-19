package com.monaryo

import androidx.compose.ui.unit.LayoutDirection
import com.monaryo.internal.BillingPeriod
import com.monaryo.internal.JsonParser
import com.monaryo.internal.PaywallRenderModel
import com.monaryo.internal.PaywallSdkStrings
import com.monaryo.internal.PeriodUnit
import com.monaryo.internal.SdkLanguage
import com.monaryo.internal.ProductMatcher
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.math.BigDecimal
import java.text.NumberFormat
import java.util.Currency
import java.util.Locale

class PaywallRenderModelTest {

    private val tr = Locale("tr", "TR")

    private val annualPlan = PlayObjects.BasePlan("annual-base", "₺599,99", 599_990_000L, "P1Y", freeTrialPeriod = "P1W")
    private val monthlyPlan = PlayObjects.BasePlan("monthly-base", "₺59,99", 59_990_000L, "P1M")

    private fun offering(
        document: JSONObject = PaywallFixtures.document(),
        annual: PlayObjects.BasePlan? = annualPlan,
        monthly: PlayObjects.BasePlan? = monthlyPlan,
    ): Offering {
        val subs = listOfNotNull(
            annual?.let { PlayObjects.subscriptionWith("premium_annual", listOf(it), name = "Premium Yıllık") },
            monthly?.let { PlayObjects.subscriptionWith("premium_monthly", listOf(it), name = "Premium Aylık") },
        )
        val raw = JsonParser.parseOfferings(PaywallFixtures.offerings(document))
        return ProductMatcher.build(raw, subs, emptyList(), NoopLogger).current!!
    }

    private fun model(locales: List<Locale> = listOf(tr), offering: Offering = offering()) =
        PaywallRenderModel.create(offering, locales)

    private fun formatCurrency(amount: String, currency: String, locale: Locale): String {
        val format = NumberFormat.getCurrencyInstance(locale)
        format.currency = Currency.getInstance(currency)
        format.minimumFractionDigits = 2
        format.maximumFractionDigits = 2
        return format.format(BigDecimal(amount))
    }

    @Test
    fun `yerel ayar tam etiket, dil ve defaultLocale sirasiyla secilir`() {
        val doc = PaywallFixtures.document { d ->
            d.getJSONObject("strings").put("pt-BR", JSONObject().put("title", "Seja Premium"))
            d.getJSONObject("strings").put("pt", JSONObject().put("title", "Torne-se Premium"))
        }
        val o = offering(doc)
        assertEquals("pt-BR", model(listOf(Locale("pt", "BR")), o).localeTag)
        assertEquals("pt", model(listOf(Locale("pt", "PT")), o).localeTag)
        assertEquals("en", model(listOf(Locale("en", "GB")), o).localeTag)
        assertEquals("tr", model(listOf(Locale("de", "DE")), o).localeTag)
        // İlk tercih eşleşmezse sonraki cihaz dili denenir.
        assertEquals("en", model(listOf(Locale("de", "DE"), Locale("en", "US")), o).localeTag)
        assertEquals("tr", model(emptyList(), o).localeTag)
    }

    @Test
    fun `eksik anahtar defaultLocale metnine duser`() {
        val m = model(listOf(Locale("ar", "EG")))
        assertEquals("ar", m.localeTag)
        assertEquals("انتقل إلى بريميوم", m.rawString("title"))
        // ar tablosunda f1Body ve footnote yok; tr (defaultLocale) metni kullanılır.
        assertEquals("Projelerini sınır olmadan oluştur.", m.rawString("f1Body"))
        assertEquals("Premium özelliklerini gösteren görsel", m.altText("heroAlt"))
        assertEquals("", m.rawString("yok"))
        assertNull(m.altText(null))
    }

    @Test
    fun `rtl dilleri sagdan sola duzen uretir`() {
        assertEquals(LayoutDirection.Rtl, model(listOf(Locale("ar"))).layoutDirection)
        assertEquals(LayoutDirection.Ltr, model(listOf(tr)).layoutDirection)
        for (lang in listOf("ar", "fa", "he", "ur", "ps", "sd", "yi", "dv", "ug")) {
            assertEquals(lang, LayoutDirection.Rtl, PaywallRenderModel.layoutDirectionFor(lang))
        }
        assertEquals(LayoutDirection.Rtl, PaywallRenderModel.layoutDirectionFor("fa-IR"))
        assertEquals(LayoutDirection.Ltr, PaywallRenderModel.layoutDirectionFor("en-GB"))

        // Eski İbranice kodu (iw) he etiketine eşlenir.
        val doc = PaywallFixtures.document { it.getJSONObject("strings").put("he", JSONObject().put("title", "פרימיום")) }
        val hebrew = model(listOf(Locale("iw", "IL")), offering(doc))
        assertEquals("he", hebrew.localeTag)
        assertEquals(LayoutDirection.Rtl, hebrew.layoutDirection)
    }

    @Test
    fun `acik ve koyu palet cihaz temasina gore secilir`() {
        val m = model()
        assertEquals(0xFFFFFFFFL, m.palette(isDark = false).background)
        assertEquals(0xFF0B1220L, m.palette(isDark = true).background)
        assertEquals(0xFF6B8BFFL, m.palette(isDark = true).accent)
    }

    @Test
    fun `yer tutucular magaza urununden yerellestirilmis doldurulur`() {
        val m = model()
        val annual = m.packages.first { it.identifier == "\$annual" }
        val monthly = m.packages.first { it.identifier == "\$monthly" }

        val p = m.placeholders(annual)
        assertEquals("₺599,99", p.price)
        assertEquals("yıl", p.period)
        assertEquals(formatCurrency("50.00", "TRY", tr), p.pricePerMonth)
        assertEquals("7", p.trialDays)
        assertEquals("Premium Yıllık", p.productName)

        val pm = m.placeholders(monthly)
        assertEquals("ay", pm.period)
        assertEquals("", pm.trialDays)
        assertEquals(formatCurrency("59.99", "TRY", tr), pm.pricePerMonth)

        assertEquals("₺599,99 / yıl ile devam et", m.text("cta", annual))
        assertEquals("Premium Yıllık: ₺599,99 {{bilinmeyen}}", PaywallRenderModel.fill("{{productName}}: {{price}} {{bilinmeyen}}", p.asMap()))
        assertEquals("₺599,99 / yıl", m.priceLine(annual))
        assertEquals("${formatCurrency("50.00", "TRY", tr)} / ay", m.pricePerMonthLine(annual))
        assertNull(m.pricePerMonthLine(monthly))
        assertEquals("En avantajlı", m.badge(annual))
        assertNull(m.badge(monthly))
    }

    @Test
    fun `cta denemeli pakette trialTextKey, denemesizde textKey kullanir`() {
        val m = model()
        val annual = m.packages.first { it.identifier == "\$annual" }
        val monthly = m.packages.first { it.identifier == "\$monthly" }
        assertTrue(m.hasFreeTrial(annual))
        assertFalse(m.hasFreeTrial(monthly))
        assertEquals("7 gün ücretsiz dene", m.ctaText(annual))
        assertEquals("₺59,99 / ay ile devam et", m.ctaText(monthly))

        val en = model(listOf(Locale.US))
        assertEquals("Start 7-day free trial", en.ctaText(en.packages.first()))
        val withoutTrialKey = model(offering = offering(PaywallFixtures.document { d -> d.getJSONArray("components").getJSONObject(5).remove("trialTextKey") }))
        assertEquals("₺599,99 / yıl ile devam et", withoutTrialKey.ctaText(withoutTrialKey.defaultPackage))
    }

    @Test
    fun `donem etiketleri dile gore uretilir`() {
        val ar = model(listOf(Locale("ar")))
        assertEquals("سنة", ar.placeholders(ar.defaultPackage).period)
        val en = model(listOf(Locale.US))
        assertEquals("year", en.placeholders(en.defaultPackage).period)
        assertEquals(BillingPeriod(3, PeriodUnit.MONTH), BillingPeriod.parse("P3M"))
        assertEquals(BillingPeriod(14, PeriodUnit.MONTH), BillingPeriod.parse("P1Y2M"))
        assertEquals(BillingPeriod(1, PeriodUnit.WEEK), BillingPeriod.parse("P1W"))
        assertEquals(7, BillingPeriod.parse("P7D")!!.days)
        assertNull(BillingPeriod.parse("bozuk"))
        val de = PaywallSdkStrings.forLanguage("de")
        assertEquals("3 Monate", de.period(BillingPeriod(3, PeriodUnit.MONTH)))
        assertEquals("3 أشهر", PaywallSdkStrings.forLanguage("ar").period(BillingPeriod(3, PeriodUnit.MONTH)))
        assertEquals("6 months", PaywallSdkStrings.forLanguage("xx").period(BillingPeriod(6, PeriodUnit.MONTH)))
    }

    @Test
    fun `butun dillerde SDK metinleri dolu ve cogullar dile uygundur`() {
        for (language in SdkLanguage.SUPPORTED) {
            val strings = PaywallSdkStrings.forLanguage(language)
            val texts = listOf(strings.purchaseFailed, strings.restoreFailed, strings.processing, strings.playVideo, strings.pauseVideo)
            assertTrue(language, texts.all { it.isNotBlank() })
            assertTrue(language, language == "en" || strings.purchaseFailed != PaywallSdkStrings.forLanguage("en").purchaseFailed)
            for (unit in PeriodUnit.entries) {
                for (count in listOf(1, 2, 3, 5, 12, 21, 30)) {
                    val text = strings.period(BillingPeriod(count, unit))
                    assertTrue("$language $count $unit: $text", text.isNotBlank() && '{' !in text && '%' !in text)
                }
            }
        }
        fun months(language: String, count: Int) = PaywallSdkStrings.forLanguage(language).period(BillingPeriod(count, PeriodUnit.MONTH))
        assertEquals(listOf("3 місяці", "6 місяців", "12 місяців", "21 місяць"), listOf(3, 6, 12, 21).map { months("uk", it) })
        assertEquals(listOf("3 miesiące", "6 miesięcy", "12 miesięcy"), listOf(3, 6, 12).map { months("pl", it) })
        assertEquals(listOf("3 měsíce", "6 měsíců"), listOf(3, 6).map { months("cs", it) })
        assertEquals(listOf("3 luni", "24 de luni"), listOf(3, 24).map { months("ro", it) })
        assertEquals(listOf("חודשיים", "3 חודשים"), listOf(2, 3).map { months("he", it) })
        assertEquals("1 dzień", PaywallSdkStrings.forLanguage("pl").days(1))
        assertEquals("1 день", PaywallSdkStrings.forLanguage("uk").days(1))
        assertEquals(months("nb", 3), months("no", 3))
    }

    @Test
    fun `magazada olmayan paket atlanir ve varsayilan ilk pakete duser`() {
        val m = model(offering = offering(annual = null))
        assertEquals(listOf("\$monthly"), m.packages.map { it.identifier })
        assertEquals("\$monthly", m.defaultPackage.identifier)
    }

    @Test
    fun `hic paket kalmazsa paywall_no_packages hatasi uretir`() {
        try {
            model(offering = offering(annual = null, monthly = null))
            fail("hata bekleniyordu")
        } catch (e: MonaryoException) {
            assertEquals(MonaryoException.PAYWALL_NO_PACKAGES, e.code)
        }
    }

    @Test
    fun `paywall olmayan ve desteklenmeyen semali teklif cizilmez`() {
        val plain = ProductMatcher.build(JsonParser.parseOfferings(Fixtures.OFFERINGS), emptyList(), emptyList(), NoopLogger).current!!
        try {
            PaywallRenderModel.create(plain, listOf(tr))
            fail("hata bekleniyordu")
        } catch (e: MonaryoException) {
            assertEquals(MonaryoException.PAYWALL_NOT_AVAILABLE, e.code)
        }
        try {
            model(offering = offering(PaywallFixtures.document { it.put("schemaVersion", 2) }))
            fail("hata bekleniyordu")
        } catch (e: MonaryoException.UnsupportedPaywallSchema) {
            assertEquals(2, e.schemaVersion)
        }
    }

    @Test
    fun `varsayilan paket belgedeki defaultPackageId olur`() {
        val m = model()
        assertSame(m.packages.first { it.identifier == "\$annual" }, m.defaultPackage)
        assertEquals(listOf("\$annual", "\$monthly"), m.packages.map { it.identifier })
    }

    @Test
    fun `deneme suresi temel plan yerine teklif fazindan okunur`() {
        val recurring = PlayObjects.Phase(599_990_000L, "₺599,99", "P1Y", recurrenceMode = 1, cycles = 0)
        val annual = PlayObjects.subscriptionWithOffers(
            "premium_annual",
            listOf(
                PlayObjects.Offer("annual-base", null, listOf(recurring)),
                PlayObjects.Offer("annual-base", "trial14", listOf(PlayObjects.Phase(0, "Ücretsiz", "P2W"), recurring)),
            ),
            name = "Premium Yıllık",
        )
        val monthly = PlayObjects.subscriptionWith("premium_monthly", listOf(monthlyPlan), name = "Premium Aylık")
        val raw = JsonParser.parseOfferings(PaywallFixtures.offerings(PaywallFixtures.document()))
        val o = ProductMatcher.build(raw, listOf(annual, monthly), emptyList(), NoopLogger).current!!
        val m = model(offering = o)
        val pkg = m.packages.first { it.productId == "premium_annual" }
        assertEquals("trial14", pkg.offerId)
        assertEquals("token-annual-base-trial14", pkg.offerToken)
        assertTrue(m.hasFreeTrial(pkg))
        assertEquals("14", m.placeholders(pkg).trialDays)
        assertEquals("14 gün ücretsiz dene", m.ctaText(pkg))
        assertEquals("₺599,99 / yıl", m.priceLine(pkg))
    }

    @Test
    fun `test store paketinde fiyat yerine donem ve urun kimligi gosterilir`() {
        val raw = JsonParser.parseOfferings(PaywallFixtures.offerings(PaywallFixtures.document()))
        val o = ProductMatcher.buildTestStore(raw).current!!
        val m = model(offering = o)
        val pkg = m.packages.first { it.productId == "premium_annual" }
        assertTrue(pkg.isTestStoreProduct)
        assertEquals("yıl", m.priceLine(pkg))
        assertEquals("premium_annual", m.packageTitle(pkg))
        assertNull(m.pricePerMonthLine(pkg))
        assertFalse(m.hasFreeTrial(pkg))
    }

    @Test
    fun `degeri bos yer tutucu ayraciyla birlikte kaldirilir`() {
        val fiyatsiz = mapOf("price" to "", "period" to "yıl", "pricePerMonth" to "", "trialDays" to "", "productName" to "Pro")
        assertEquals("yıl ile devam et", PaywallRenderModel.fill("{{price}} / {{period}} ile devam et", fiyatsiz))
        assertEquals("Continue for yıl", PaywallRenderModel.fill("Continue for {{price}} / {{period}}", fiyatsiz))
        assertEquals("Sadece Pro", PaywallRenderModel.fill("Sadece {{productName}} ({{pricePerMonth}})", fiyatsiz))
        val bos = mapOf("price" to "", "period" to "", "pricePerMonth" to "", "trialDays" to "", "productName" to "")
        assertEquals("ile devam et", PaywallRenderModel.fill("{{price}} / {{period}} ile devam et", bos))
        val orta = mapOf("price" to "A", "period" to "B", "pricePerMonth" to "", "trialDays" to "", "productName" to "")
        assertEquals("A · B", PaywallRenderModel.fill("{{price}} · {{pricePerMonth}} · {{period}}", orta))
        assertEquals("A / B {{bilinmeyen}}", PaywallRenderModel.fill("{{price}} / {{period}} {{bilinmeyen}}", orta))
    }
}
