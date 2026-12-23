package com.monaryo

import androidx.compose.ui.unit.LayoutDirection
import com.monaryo.internal.CountdownState
import com.monaryo.internal.Iso8601
import com.monaryo.internal.JsonParser
import com.monaryo.internal.PaywallEvent
import com.monaryo.internal.PaywallInputs
import com.monaryo.internal.PaywallParser
import com.monaryo.internal.PaywallRenderModel
import com.monaryo.internal.PaywallSdkStrings
import com.monaryo.internal.PaywallStateStore
import com.monaryo.internal.PaywallSurveyModel
import com.monaryo.internal.PaywallVariables
import com.monaryo.internal.ProductMatcher
import com.monaryo.internal.countdown
import com.monaryo.internal.formatCountdown
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Locale

/** Geri sayım, video, karusel, sekmeler, koşullu görünürlük, özel değişkenler, çıkış teklifi ve anketi (contracts/paywall-v1.json). */
class PaywallBlocksTest {

    private val env = TestEnv(now = Iso8601.parse("2026-06-01T12:00:00Z")!!.time)
    private val tr = Locale("tr", "TR")
    private val subscriptions = listOf(
        PlayObjects.subscriptionWith(
            "premium_annual",
            listOf(PlayObjects.BasePlan("base", "₺399,99", 399_990_000L, "P1Y", freeTrialPeriod = "P1W")),
            name = "Yıllık",
        ),
        PlayObjects.subscriptionWith("premium_monthly", listOf(PlayObjects.BasePlan("base", "₺49,99", 49_990_000L, "P1M")), name = "Aylık"),
    )

    private fun blocks(edit: (JSONObject) -> Unit = {}): JSONObject = JSONObject(
        requireNotNull(javaClass.classLoader!!.getResource("paywall-v1.blocks.example.json")).readText(),
    ).also(edit)

    private fun component(document: JSONObject, type: String): JSONObject =
        document.getJSONArray("components").let { c -> (0 until c.length()).map(c::getJSONObject).first { it.getString("type") == type } }

    /** `promo` paywall'ı taşır; `standard` geri sayımın, `winback` çıkış teklifinin hedefidir. */
    private fun response(
        document: JSONObject = blocks(),
        paywall: JSONObject.() -> Unit = {},
        standard: List<Pair<String, String>> = listOf("\$annual" to "premium_annual", "\$monthly" to "premium_monthly"),
    ): String {
        fun offering(id: String, packages: List<Pair<String, String>>) = JSONObject().put("identifier", id).put("description", "").put(
            "packages",
            JSONArray(
                packages.map { (pkg, product) ->
                    JSONObject().put("identifier", pkg).put("platformProductIds", JSONObject().put("google", "$product:base"))
                },
            ),
        )
        val promo = offering("promo", listOf("\$annual" to "premium_annual", "\$monthly" to "premium_monthly"))
            .put("paywall", JSONObject().put("id", "p1").put("version", 4).put("document", document).apply(paywall))
        val offerings = listOf(promo, offering("standard", standard), offering("winback", listOf("\$monthly" to "premium_monthly")))
        return JSONObject().put("currentOfferingId", "promo").put("offerings", JSONArray(offerings)).toString()
    }

    private fun offering(body: String = response()): Offering =
        ProductMatcher.build(JsonParser.parseOfferings(body), subscriptions, emptyList(), NoopLogger).current!!

    private fun model(offering: Offering = offering(), locale: Locale = tr, inputs: PaywallInputs = PaywallInputs()) =
        PaywallRenderModel.create(offering, listOf(locale), inputs.copy(languageTag = locale.toLanguageTag()))

    private fun exit(offeringId: String, frequency: JSONObject) = JSONObject().put("offeringId", offeringId).put("frequency", frequency)

    private val sevenDays = JSONObject().put("type", "days").put("days", 7)

    // --- çözümleme ---

    @Test
    fun `sozlesme ornegini cozer ve teklifleri baglar`() {
        val paywall = offering(response(paywall = { put("exitOffer", exit("winback", sevenDays)) })).paywall!!
        assertNull(paywall.documentError)
        val document = paywall.requireDocument()
        assertEquals(13, document.components.size)
        assertEquals(mapOf("firstName" to "nameDefault", "plan" to "nameDefault"), document.variables)

        val video = document.components[0] as PaywallComponent.Video
        assertEquals("https://cdn.example.com/paywall/intro.jpg", video.posterUrl)
        assertTrue(video.muted && video.loop)
        val carousel = document.components[3] as PaywallComponent.Carousel
        assertEquals(5, carousel.autoAdvanceSeconds)
        assertEquals(listOf(null, "https://cdn.example.com/paywall/backup.png", null), carousel.pages.map { it.url })
        val countdown = document.countdown()!!
        assertEquals(7200, (countdown.schedule as CountdownSchedule.Duration).seconds)
        assertEquals("standard", (countdown.onEnd as CountdownEnd.SwitchOffering).offeringId)

        assertEquals(setOf("standard"), paywall.linkedOfferings.keys)
        assertNull(paywall.linkedOfferings.getValue("standard").paywall)
        val exitOffer = paywall.exitOffer!!
        assertEquals("winback", exitOffer.offering.identifier)
        assertEquals("p1", exitOffer.offering.paywall!!.id)
        assertNull(exitOffer.offering.paywall!!.exitOffer)
        assertEquals(7, (exitOffer.frequency as PaywallExitOfferFrequency.Days).days)
    }

    @Test
    fun `olmayan teklife ya da taninmayan sikliga bagli cikis teklifi yok sayilir`() {
        val session = JSONObject().put("type", "session")
        val invalid = listOf(
            exit("yok", session),
            exit("winback", JSONObject().put("type", "always")),
            exit("winback", JSONObject().put("type", "days").put("days", 0)),
            exit("winback", session).put("paywall", JSONObject().put("id", "x").put("version", 1).put("document", JSONObject())),
        )
        for (exitOffer in invalid) {
            val paywall = offering(response(paywall = { put("exitOffer", exitOffer) })).paywall!!
            assertNull("$exitOffer", paywall.exitOffer)
            assertNotNull(paywall.document)
        }
        // Paketleri mağazada bulunmayan teklif de bağlanmaz.
        assertTrue(offering(response(standard = listOf("\$annual" to "yok"))).paywall!!.linkedOfferings.isEmpty())
    }

    @Test
    fun `taninmayan ve bozuk yeni bilesen atlanir, taninmayan kosul saglanmaz`() {
        val document = blocks { d ->
            d.getJSONArray("components").put(JSONObject().put("type", "hologram").put("depth", 3))
            component(d, "video").put("url", "http://cdn.example.com/a.mp4")
            component(d, "countdown").put("durationSeconds", 5)
            component(d, "text").put("visibleWhen", JSONObject("""{"conditions":[{"field":"mood","operator":"not_in","values":["x"]}]}"""))
        }
        val parsed = PaywallParser.parseDocument(document)
        assertEquals(11, parsed.components.size)
        assertTrue(parsed.components.none { it is PaywallComponent.Video || it is PaywallComponent.Countdown })
        val m = model(offering(response(document)))
        assertFalse(visibleTexts(m).any { it.startsWith("Deneme") })

        val broken = blocks { d -> component(d, "title").put("visibleWhen", JSONObject()) }
        val title = PaywallParser.parseDocument(broken).components.first { it is PaywallComponent.Title }
        assertFalse(model().isVisible(title, model().defaultPackage))
    }

    // --- özel değişkenler ---

    @Test
    fun `degiskende uygulamanin degeri, yoksa varsayilan metin yazilir`() {
        fun title(vararg variables: Pair<String, String>): String {
            val m = model(locale = Locale.US, inputs = PaywallInputs(variables = PaywallVariables.sanitize(mapOf(*variables))))
            return m.title(m.defaultPackage)
        }
        assertEquals("Hello, go Premium", title())
        assertEquals("Ada, go Premium", title("firstName" to "Ada"))
        assertEquals("Hello, go Premium", title("firstName" to "   "))
        // Değerin içindeki yer tutucu yeniden açılmaz; yön ve denetim karakterleri ayıklanır.
        assertEquals("{{price}} x, go Premium", title("firstName" to "{{price}}${Char(0x202e)}x\n"))
        assertEquals("$1, go Premium", title("firstName" to "$1"))
    }

    @Test
    fun `gecersiz ad atilir, uzun deger kod noktasina gore kisaltilir`() {
        val rocket = String(Character.toChars(0x1F680))
        val clean = PaywallVariables.sanitize(mapOf("First" to "a", "a-b" to "a", "ok_1" to rocket.repeat(201)))
        assertEquals(setOf("ok_1"), clean.keys)
        assertEquals(rocket.repeat(200), clean.getValue("ok_1"))
        assertEquals("{{custom.toString}}", PaywallRenderModel.fill("{{custom.toString}}", emptyMap()))
    }

    @Test
    fun `setPaywallVariables bellekte tutulur ve cikista silinir`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        monaryo.setPaywallVariables(mapOf("firstName" to " Ada ", "Bad" to "x"))
        assertEquals(mapOf("firstName" to "Ada"), monaryo.paywallVariables)
        assertTrue(env.store.values.values.none { "$it".contains("Ada") })
        env.http.enqueue(200, Fixtures.subscriber("x"))
        monaryo.logOut()
        assertTrue(monaryo.paywallVariables.isEmpty())
    }

    // --- koşullu görünürlük ---

    private fun visibleTexts(m: PaywallRenderModel): List<String> = m.document.components
        .filter { it is PaywallComponent.Text && m.isVisible(it, m.defaultPackage) }
        .map { m.text((it as PaywallComponent.Text).textKey, m.defaultPackage) }

    @Test
    fun `deneme, sekme, ulke, dil, degisken ve sayaca gore bilesen gosterilir`() {
        fun notes(locale: Locale, inputs: PaywallInputs = PaywallInputs()) =
            visibleTexts(model(locale = locale, inputs = inputs)).map { it.substringBefore(' ') }
        assertEquals(listOf("Cancel", "The"), notes(Locale.US))
        assertEquals(listOf("Prepared"), notes(Locale.US, PaywallInputs(country = "TR", selectedTabId = "monthly")))
        assertEquals(listOf("For"), notes(Locale.US, PaywallInputs(variables = mapOf("plan" to "pro"), selectedTabId = "monthly")))
        assertEquals(listOf("Türkiye'deki"), notes(tr, PaywallInputs(selectedTabId = "monthly")))
        assertEquals(listOf("Cancel"), notes(Locale.ENGLISH, PaywallInputs(countdownEnded = true)))
    }

    @Test
    fun `platform android olarak karsilastirilir ve bilinmeyen deger yalniz not_in ile saglanir`() {
        fun visible(condition: String): Boolean {
            val document = blocks { component(it, "title").put("visibleWhen", JSONObject("""{"conditions":[$condition]}""")) }
            val m = model(offering(response(document)))
            return m.isVisible(m.document.components.first { it is PaywallComponent.Title }, m.defaultPackage)
        }
        assertTrue(visible("""{"field":"platform","operator":"in","values":["ios","Android"]}"""))
        assertFalse(visible("""{"field":"country","operator":"in","values":["TR"]}"""))
        assertTrue(visible("""{"field":"country","operator":"not_in","values":["TR"]}"""))
        assertFalse(visible("""{"field":"country","operator":"like","values":["TR"]}"""))
        assertTrue(visible("""{"field":"package","operator":"in","values":["${'$'}annual"]}"""))
    }

    // --- sekmeler ---

    @Test
    fun `paketler secili sekmeye gore suzulur ve sekmenin varsayilani secilir`() {
        val yearly = model()
        assertEquals(listOf("monthly", "yearly"), yearly.tabs.map { it.id })
        assertEquals("yearly", yearly.selectedTab!!.id)
        assertEquals(listOf("\$annual"), yearly.packages.map { it.identifier })
        val monthly = model(inputs = PaywallInputs(selectedTabId = "monthly"))
        assertEquals(listOf("\$monthly"), monthly.packages.map { it.identifier })
        assertEquals("\$monthly", monthly.defaultPackage.identifier)
    }

    @Test
    fun `tek sekme kalirsa anahtar gizlenir ve butun paketler listelenir`() {
        val document = blocks { component(it, "tabs").getJSONArray("tabs").getJSONObject(0).put("packageIds", JSONArray(listOf("yok"))) }
        val m = model(offering(response(document)))
        assertNull(m.selectedTab)
        assertFalse(m.isVisible(m.document.components.first { it is PaywallComponent.Tabs }, m.defaultPackage))
        assertEquals(listOf("\$annual", "\$monthly"), m.packages.map { it.identifier })
    }

    // --- geri sayım ---

    private fun clock(state: CountdownState, language: String = "tr"): String =
        formatCountdown(state.remainingSeconds, PaywallSdkStrings.forLanguage(language)).filter { it.code < 0x2000 }

    @Test
    fun `sureli sayac yeniden acilinca sifirlanmaz, bitince bir daha baslamaz`() {
        val component = offering().paywall!!.requireDocument().countdown()!!
        val start = env.now
        // Her okuma yeni bir örnekle: uygulama yeniden açılmış gibi yalnız saklanan değere dayanır.
        fun read(at: Long): CountdownState {
            env.now = at
            return PaywallStateStore(env.store, { env.now }).readCountdown(component, "p1")
        }
        assertEquals("02:00:00", clock(read(start)))
        assertEquals("01:59:00", clock(read(start + 60_000)))
        assertEquals("01:00:00", clock(read(start + 3_600_000)))
        // Saat geri alınırsa tam süreden uzun görünmez.
        assertEquals("02:00:00", clock(read(start - 3_600_000)))
        val last = read(start + 7_200_000 - 300)
        assertEquals(1L, last.remainingSeconds)
        assertEquals(300L, last.millisToNextTick)
        assertTrue(read(start + 7_200_000).ended)
        assertEquals("ended", env.store.getString("monaryo.paywall.countdown.p1.welcome"))
        assertTrue(read(start).ended)
    }

    @Test
    fun `sabit bitiste gun ve saat yazilir, bitince metin kalir`() {
        val document = blocks { d ->
            d.getJSONObject("strings").getJSONObject("tr").put("ended", "Teklif sona erdi")
            component(d, "countdown").apply {
                put("mode", "until").put("endsAt", "2026-06-03T13:00:00Z").put("onEnd", "text").put("endedTextKey", "ended")
            }
        }
        val offering = offering(response(document))
        val component = offering.paywall!!.requireDocument().countdown()!!
        val state = env.create().paywallState
        assertEquals("2 gün 01:00:00", clock(state.readCountdown(component, "p1")))
        env.now += 24 * 60 * 60 * 1000L
        assertEquals("1 gün 01:00:00", clock(state.readCountdown(component, "p1")))
        assertEquals("1 day 01:00:00", clock(state.readCountdown(component, "p1"), "en"))
        env.now += 25 * 60 * 60 * 1000L
        assertTrue(state.readCountdown(component, "p1").ended)
        val ended = model(offering, inputs = PaywallInputs(countdownEnded = true))
        assertTrue(ended.isVisible(component, ended.defaultPackage))
        assertEquals("Teklif sona erdi", ended.text((component.onEnd as CountdownEnd.Text).textKey, ended.defaultPackage))
    }

    @Test
    fun `sure dolunca paketler ve olaylar gecilen teklife ait olur`() {
        val offering = offering()
        val m = model(offering, inputs = PaywallInputs(countdownEnded = true))
        assertEquals("standard", m.offering.identifier)
        assertTrue(m.packages.all { it.offeringIdentifier == "standard" })
        assertFalse(m.isVisible(m.document.countdown()!!, m.defaultPackage))
        val event = env.create().enqueuePaywallEvent(PaywallEventType.PURCHASE_STARTED, m.offering, "\$annual")!!
        assertEquals("standard", event.offeringId)
        assertEquals("p1", event.paywallId)

        // Geçilen teklifte belgenin paketleri yoksa o teklifin bütün paketleri gösterilir.
        val other = offering(response(standard = listOf("full_year" to "premium_annual", "full_month" to "premium_monthly")))
        val fallback = model(other, inputs = PaywallInputs(countdownEnded = true))
        assertEquals(listOf("full_year", "full_month"), fallback.packages.map { it.identifier })
        assertNull(fallback.selectedTab)
    }

    // --- çıkış teklifi ---

    @Test
    fun `cikis teklifi gun siniri ve oturum basina bir kez gosterilir`() {
        val offering = offering(response(paywall = { put("exitOffer", exit("winback", sevenDays)) }))
        val day = 24 * 60 * 60 * 1000L
        val key = "monaryo.paywall.exit.p1"
        env.store.putString(key, (env.now - 6 * day).toString())
        assertFalse(env.create().claimExitOffer(offering, listOf(tr)))
        env.store.putString(key, (env.now - 7 * day).toString())
        val monaryo = env.create()
        assertTrue(monaryo.claimExitOffer(offering, listOf(tr)))
        assertEquals(env.now.toString(), env.store.getString(key))
        env.now += 30 * day
        assertFalse("aynı oturumda ikinci kez gösterilmez", monaryo.claimExitOffer(offering, listOf(tr)))

        val session = offering(response(paywall = { put("exitOffer", exit("winback", JSONObject().put("type", "session"))) }))
        val restarted = env.create()
        assertTrue(restarted.claimExitOffer(session, listOf(tr)))
        assertFalse(restarted.claimExitOffer(session, listOf(tr)))
        assertFalse(restarted.claimExitOffer(offering(), listOf(tr)))
    }

    @Test
    fun `cizilemeyen cikis teklifi gosterilmez ve isaretlenmez`() {
        val document = blocks { component(it, "packages").put("packageIds", JSONArray(listOf("\$annual"))) }
        val offering = offering(response(document, paywall = { put("exitOffer", exit("winback", sevenDays)) }))
        assertFalse(env.create().claimExitOffer(offering, listOf(tr)))
        assertNull(env.store.getString("monaryo.paywall.exit.p1"))
    }

    @Test
    fun `cikis ekraninin olaylari isaretli ve deneysiz gonderilir, yerlesimi tasir`() {
        val separate = blocks { it.getJSONObject("strings").getJSONObject("tr").put("title", "Gitmeden önce") }
        val offering = offering(
            response(paywall = {
                put("experimentId", "e1").put("variant", "a").put("placement", "onboarding")
                put("exitOffer", exit("winback", sevenDays).put("paywall", JSONObject().put("id", "geri").put("version", 2).put("document", separate)))
            }),
        )
        val shown = offering.paywall!!.exitOffer!!.offering
        assertEquals("Gitmeden önce", model(shown).let { it.title(it.defaultPackage) })

        val monaryo = env.create()
        val close = monaryo.enqueuePaywallEvent(PaywallEventType.PAYWALL_CLOSE, offering)!!
        assertEquals("e1", close.experimentId)
        assertFalse(close.toJson().has("exitOffer"))
        val impression = monaryo.enqueuePaywallEvent(PaywallEventType.PAYWALL_IMPRESSION, shown, exitOffer = true)!!
        val json = impression.toJson()
        assertEquals("geri", json.getString("paywallId"))
        assertEquals("winback", json.getString("offeringId"))
        assertEquals("onboarding", json.getString("placement"))
        assertTrue(json.getBoolean("exitOffer"))
        assertFalse(json.has("experimentId") || json.has("variant"))
        // Saklanan kuyruktan geri okunur; alanı olmayan eski kayıt da çözülür.
        assertEquals(impression, PaywallEvent.fromJson(json))
        assertEquals(close, PaywallEvent.fromJson(close.toJson()))
    }

    // --- çıkış anketi (1.5.0) ---

    private fun survey(edit: JSONObject.() -> Unit): JSONObject = blocks { it.getJSONObject("exitSurvey").edit() }

    @Test
    fun `cikis anketi sozlesme orneginden cozulur, metinler dile gore secilir`() {
        val paywall = offering().paywall!!
        val survey = paywall.requireDocument().exitSurvey!!
        assertEquals("surveyQuestion", survey.questionKey)
        assertEquals(listOf("too_expensive", "just_looking", "missing_feature"), survey.options.map { it.id })
        assertEquals(50, survey.sampleRate)
        assertEquals(7, (survey.frequency as PaywallExitOfferFrequency.Days).days)

        val turkish = PaywallSurveyModel.create(offering(), listOf(tr))!!
        assertEquals("Neden vazgeçtiniz?", turkish.question)
        assertEquals("too_expensive" to "Fiyat yüksek", turkish.options.first())
        assertEquals("Geç", turkish.skip)
        assertEquals(LayoutDirection.Ltr, turkish.layoutDirection)
        val arabic = PaywallSurveyModel.create(offering(), listOf(Locale("ar")))!!
        assertEquals("لماذا تغادر؟", arabic.question)
        assertEquals("تخطٍّ", arabic.skip)
        assertEquals(LayoutDirection.Rtl, arabic.layoutDirection)
        // Belgede olmayan dil defaultLocale'e düşer; "Geç" paywall'un seçilen diliyle aynı dildedir.
        val german = PaywallSurveyModel.create(offering(), listOf(Locale.GERMANY))!!
        assertEquals("Neden vazgeçtiniz?", german.question)
        assertEquals("Geç", german.skip)
        assertEquals("Überspringen", PaywallSdkStrings.forLanguage("de").surveySkip)
        assertEquals("דילוג", PaywallSdkStrings.forLanguage("he").surveySkip)
    }

    @Test
    fun `varsayilanlar uygulanir, bozuk anket paywall'u bozmadan yok sayilir`() {
        val defaults = offering(response(survey { remove("sampleRate"); remove("frequency") })).paywall!!.requireDocument().exitSurvey!!
        assertEquals(100, defaults.sampleRate)
        assertNull(defaults.frequency)

        val invalid = listOf<JSONObject.() -> Unit>(
            { remove("questionKey") },
            { put("options", JSONArray(listOf(JSONObject().put("id", "tek").put("labelKey", "surveyJustLooking")))) },
            { getJSONArray("options").getJSONObject(1).put("id", "too_expensive") },
            { getJSONArray("options").getJSONObject(0).put("id", "Buyuk-Harf") },
            { put("frequency", JSONObject().put("type", "always")) },
            { put("frequency", JSONObject().put("type", "days").put("days", 0)) },
        )
        for (edit in invalid) {
            val document = offering(response(survey(edit))).paywall!!.requireDocument()
            assertNull(document.exitSurvey)
            assertEquals(13, document.components.size)
        }
        assertNull(PaywallSurveyModel.create(offering(response(blocks { it.remove("exitSurvey") })), listOf(tr)))
    }

    @Test
    fun `anket gun siniri, oturum siniri ve orneklemeyle sorulur`() {
        val survey = offering().paywall!!.requireDocument().exitSurvey!!
        val day = 24 * 60 * 60 * 1000L
        var roll = 49
        val state = PaywallStateStore(env.store, { env.now }) { bound -> assertEquals(100, bound); roll }
        assertTrue(state.claimExitSurvey(survey, "p1"))
        assertEquals(env.now.toString(), env.store.getString("monaryo.paywall.survey.p1"))
        env.now += 6 * day
        assertFalse("7 gün dolmadan sorulmaz", PaywallStateStore(env.store, { env.now }) { 0 }.claimExitSurvey(survey, "p1"))
        env.now += day
        roll = 50
        val restarted = PaywallStateStore(env.store, { env.now }) { roll }
        assertFalse("örneklemeye girmeyen kapatma sınırı tüketmez", restarted.claimExitSurvey(survey, "p1"))
        assertEquals((env.now - 7 * day).toString(), env.store.getString("monaryo.paywall.survey.p1"))
        roll = 0
        assertTrue(restarted.claimExitSurvey(survey, "p1"))
        env.now += 30 * day
        assertFalse("aynı oturumda ikinci kez sorulmaz", restarted.claimExitSurvey(survey, "p1"))
        assertTrue("sınır paywall kimliğine göredir", restarted.claimExitSurvey(survey, "p2"))
    }

    @Test
    fun `oturum siklikli anket bir kez, sikliksiz anket her kapatmada sorulur`() {
        val session = offering(response(survey { put("frequency", JSONObject().put("type", "session")) })).paywall!!.requireDocument().exitSurvey!!
        val always = offering(response(survey { remove("frequency"); remove("sampleRate") })).paywall!!.requireDocument().exitSurvey!!
        val state = PaywallStateStore(env.store, { env.now }) { 99 }
        assertFalse("yüzde 50 örneklemede 99 girmez", state.claimExitSurvey(session, "p1"))
        val lucky = PaywallStateStore(env.store, { env.now }) { 0 }
        assertTrue(lucky.claimExitSurvey(session, "p1"))
        assertFalse(lucky.claimExitSurvey(session, "p1"))
        assertTrue("yeni oturumda yeniden sorulur", PaywallStateStore(env.store, { env.now }) { 0 }.claimExitSurvey(session, "p1"))
        repeat(3) { assertTrue(state.claimExitSurvey(always, "p9")) }
        assertNull(env.store.getString("monaryo.paywall.survey.p9"))

        val monaryo = env.create()
        assertTrue(monaryo.claimExitSurvey(offering(response(survey { remove("frequency"); remove("sampleRate") }))))
        assertFalse(monaryo.claimExitSurvey(offering(response(blocks { it.remove("exitSurvey") }))))
    }

    @Test
    fun `anket yaniti ana paywall alanlariyla ve surveyOption ile gonderilir`() {
        val offering = offering(
            response(paywall = {
                put("experimentId", "e1").put("variant", "b").put("placement", "onboarding")
                put("exitOffer", exit("winback", sevenDays))
            }),
        )
        val monaryo = env.create()
        val event = monaryo.enqueuePaywallEvent(
            PaywallEventType.PAYWALL_SURVEY_RESPONSE,
            offering,
            locale = "tr-TR",
            surveyOption = "too_expensive",
        )!!
        val json = event.toJson()
        assertEquals("paywall_survey_response", json.getString("type"))
        assertEquals("too_expensive", json.getString("surveyOption"))
        assertEquals("promo", json.getString("offeringId"))
        assertEquals("p1", json.getString("paywallId"))
        assertEquals(4, json.getInt("paywallVersion"))
        assertEquals("e1", json.getString("experimentId"))
        assertEquals("b", json.getString("variant"))
        assertEquals("onboarding", json.getString("placement"))
        assertEquals("tr-TR", json.getString("locale"))
        assertFalse(json.has("exitOffer") || json.has("packageId"))
        assertEquals(event, PaywallEvent.fromJson(json))
        // Öteki türlerde surveyOption gönderilmez.
        val close = monaryo.enqueuePaywallEvent(PaywallEventType.PAYWALL_CLOSE, offering, surveyOption = "too_expensive")!!
        assertFalse(close.toJson().has("surveyOption"))
        assertEquals(listOf("too_expensive", null), env.http.sentEvents().map { it.optString("surveyOption").ifEmpty { null } })
    }

    @Test
    fun `trackPaywallEvent anket yanitinda gecerli surveyOption ister`() {
        val monaryo = env.create()
        for (option in listOf(null, "", "Fiyat")) {
            try {
                monaryo.trackPaywallEvent(PaywallEventType.PAYWALL_SURVEY_RESPONSE, offering(), surveyOption = option)
                throw AssertionError("hata bekleniyordu: $option")
            } catch (e: MonaryoException) {
                assertEquals(MonaryoException.VALIDATION_FAILED, e.code)
            }
        }
        assertTrue(env.http.sentEvents().isEmpty())
        monaryo.trackPaywallEvent(PaywallEventType.PAYWALL_SURVEY_RESPONSE, offering(), locale = "en", surveyOption = "just_looking")
        assertEquals("just_looking", env.http.sentEvents().single().getString("surveyOption"))
    }
}
