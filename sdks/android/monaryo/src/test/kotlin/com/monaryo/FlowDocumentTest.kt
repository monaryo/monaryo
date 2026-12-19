package com.monaryo

import androidx.compose.ui.unit.LayoutDirection
import com.monaryo.internal.FlowParser
import com.monaryo.internal.FlowRenderModel
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.util.Locale

/** Akış test verileri: sözleşmedeki örnek belge (`contracts/examples/flow-v1.example.json` kopyası). */
internal object FlowFixtures {
    val DOCUMENT: String by lazy {
        requireNotNull(FlowFixtures::class.java.classLoader!!.getResource("flow-v1.example.json")).readText()
    }

    const val NEXT: String = """{ "type": "next" }"""

    /** Örnek belge; [screens] verilirse ekranları değiştirilir. */
    fun document(vararg screens: String, edit: (JSONObject) -> Unit = {}): JSONObject = JSONObject(DOCUMENT).also { json ->
        if (screens.isNotEmpty()) json.put("screens", JSONArray(screens.joinToString(",", "[", "]")))
        edit(json)
    }

    /** `GET /sdk/v1/flows/{flowId}` yanıt gövdesi. */
    fun response(document: JSONObject = document()): String =
        JSONObject().put("flow", JSONObject().put("id", "onboarding").put("version", 3).put("document", document)).toString()

    fun flow(vararg screens: String, edit: (JSONObject) -> Unit = {}): MonaryoFlow =
        FlowParser.parseResponse(response(document(*screens, edit = edit)))

    fun screen(id: String, vararg components: String, skip: String? = null): String {
        val skipJson = skip?.let { """ "skip": { "action": $it }, """ }.orEmpty()
        return """{ "id": "$id", $skipJson "components": [ ${components.joinToString(",")} ] }"""
    }

    fun button(action: String, textKey: String = "start"): String =
        """{ "type": "button", "textKey": "$textKey", "action": $action }"""

    /** `a`, `b`, `c` seçenekli soru. */
    fun choice(type: String, id: String, extra: String = ""): String =
        """{ "type": "$type", "id": "$id", $extra "options": [
            { "id": "a", "textKey": "goalWork" }, { "id": "b", "textKey": "goalWork" }, { "id": "c", "textKey": "goalWork" } ] }"""
}

internal val FlowScreen.questions: List<FlowComponent.Choice> get() = components.filterIsInstance<FlowComponent.Choice>()
internal val FlowScreen.buttons: List<FlowComponent.Button> get() = components.filterIsInstance<FlowComponent.Button>()

class FlowDocumentTest {
    private val f = FlowFixtures

    private fun expectInvalid(document: JSONObject) {
        try {
            FlowParser.parseDocument(document)
        } catch (e: MonaryoException) {
            assertEquals(MonaryoException.INVALID_RESPONSE, e.code)
            return
        }
        fail("invalid_response bekleniyordu")
    }

    @Test
    fun `ornek belge varsayilanlarla cozulur`() {
        val flow = f.flow()
        val doc = flow.document
        assertEquals("onboarding", flow.id)
        assertEquals(3, flow.version)
        // Ham belge sunucunun gönderdiğiyle aynıdır; sarmalayıcılar bunu taşır.
        assertEquals(f.document().toString(), JSONObject(flow.documentJson).toString())
        assertEquals(1, doc.schemaVersion)
        assertEquals("tr", doc.defaultLocale)
        assertTrue(doc.progressBar)
        assertTrue(doc.backButton)
        assertFalse(doc.closeButton)
        assertEquals(12, doc.theme.cornerRadius)
        assertEquals(setOf("tr", "en"), doc.strings.keys)
        assertEquals(listOf("welcome", "goal", "topics", "notifications", "offer"), doc.screens.map { it.id })

        val welcome = doc.screens[0]
        assertEquals(listOf("Image", "Title", "Subtitle", "Button", "Button"), welcome.components.map { it::class.simpleName })
        val image = welcome.components[0] as FlowComponent.Image
        assertEquals("https://cdn.monaryo.com/paywall/hero.png", image.url)
        assertEquals(1.78f, image.aspectRatio, 0.001f)
        assertEquals(ImageFit.COVER, image.fit)
        assertNull(image.altKey)
        assertEquals(listOf("start", "learnMore"), welcome.buttons.map { it.textKey })
        assertEquals(listOf(FlowButtonStyle.PRIMARY, FlowButtonStyle.LINK), welcome.buttons.map { it.style })
        assertSame(FlowAction.Next, welcome.buttons[0].action)
        assertEquals("https://monaryo.com/legal/privacy", (welcome.buttons[1].action as FlowAction.OpenUrl).url)

        val goal = doc.screens[1].questions.single()
        assertEquals("goal", goal.id)
        assertFalse(goal.multiple)
        assertTrue(goal.required)
        assertNull(goal.titleKey)
        assertEquals(listOf("work", "home", "learn"), goal.options.map { it.id })
        assertEquals(FeatureIcon.HEART, goal.options[1].icon)
        assertEquals("notifications", (goal.options[1].action as FlowAction.GoTo).screenId)

        assertSame(FlowAction.Next, doc.screens[2].skip?.action)
        assertNull(doc.screens[2].skip?.textKey)
        assertEquals(FeatureIcon.SPARKLE, (doc.screens[3].components[0] as FlowComponent.Icon).icon)
        assertEquals(16, (doc.screens[3].components[3] as FlowComponent.Spacer).size)
        assertEquals(FlowThen.NEXT, (doc.screens[3].buttons.single().action as FlowAction.RequestNotifications).then)
        val paywall = doc.screens[4].buttons[0].action as FlowAction.ShowPaywall
        assertEquals("onboarding", paywall.placement)
        assertEquals(FlowThen.COMPLETE, paywall.then)
        assertEquals(FlowButtonStyle.SECONDARY, doc.screens[4].buttons[1].style)
        assertSame(FlowAction.Complete, doc.screens[4].buttons[1].action)
    }

    @Test
    fun `sorunun oznitelik anahtari okunur`() {
        val doc = f.flow().document
        assertEquals("onboarding_goal", doc.screens[1].questions.single().attributeKey)
        val topics = doc.screens[2].questions.single()
        assertEquals("onboarding_topics", topics.attributeKey)
        assertTrue(topics.multiple)
        assertEquals("topicsQuestion", topics.titleKey)
        assertNull(f.flow(f.screen("one", f.choice("singleChoice", "q"), f.button(f.NEXT))).document.screens[0].questions.single().attributeKey)
    }

    @Test
    fun `taninmayan bilesen eylem simge ve alanlar hata vermeden atlanir`() {
        val doc = f.flow(
            """{ "id": "one", "yeni": 1, "components": [
                { "type": "video", "url": "x" },
                { "type": "icon", "icon": "rocket" },
                { "type": "title", "textKey": "start", "renk": "x" },
                { "type": "title" },
                { "type": "image", "url": "http://x.test/a.png", "aspectRatio": 1 },
                { "type": "features", "items": [ { "icon": "rocket", "titleKey": "start" } ] },
                { "type": "singleChoice", "id": "q", "options": [
                    { "id": "a", "textKey": "start", "icon": "rocket", "action": { "type": "teleport" } },
                    { "id": "b", "textKey": "start", "action": ${f.NEXT} } ] },
                ${f.button("""{ "type": "teleport" }""")},
                ${f.button("""{ "type": "goTo", "screenId": "yok" }""")},
                ${f.button("""{ "type": "goTo", "screenId": "one" }""")},
                ${f.button("""{ "type": "openUrl", "url": "http://a.b" }""")},
                ${f.button("""{ "type": "showPaywall" }""")},
                42
            ] }""",
        ).document
        val components = doc.screens[0].components
        // Seçeneklerden biri ilerletmediği için sona kurtarma düğmesi eklenir.
        assertEquals(listOf("Title", "Features", "Choice", "Button"), components.map { it::class.simpleName })
        assertEquals("start", (components[0] as FlowComponent.Title).textKey)
        assertEquals("start", (components[1] as FlowComponent.Features).items.single().titleKey)
        val question = components[2] as FlowComponent.Choice
        assertEquals(listOf("a", "b"), question.options.map { it.id })
        assertEquals(listOf(null, null), question.options.map { it.icon })
        assertNull(question.options[0].action)
        assertSame(FlowAction.Next, question.options[1].action)
        val fallback = components[3] as FlowComponent.Button
        assertEquals(FlowParser.SKIP_KEY, fallback.textKey)
        assertSame(FlowAction.Next, fallback.action)
    }

    @Test
    fun `ilerleme yolu kalmayan ekrana flow_skip metinli next dugmesi eklenir`() {
        val doc = f.flow(
            f.screen("one", """{ "type": "video" }""", """{ "type": "title", "textKey": "start" }""", f.button("""{ "type": "teleport" }""")),
            f.screen("two", f.button("""{ "type": "back" }"""), f.button("""{ "type": "showPaywall", "placement": "p", "then": "stay" }""")),
            f.screen("three", """{ "type": "title", "textKey": "start" }""", skip = f.NEXT),
            f.screen("four", f.button("""{ "type": "requestNotifications" }""")),
            f.screen("five", f.button("""{ "type": "showPaywall", "placement": "p", "then": "yeni" }""")),
        ).document
        fun isFallback(component: FlowComponent) =
            component is FlowComponent.Button && component.textKey == "flow.skip" && component.action === FlowAction.Next &&
                component.style == FlowButtonStyle.PRIMARY
        assertEquals(2, doc.screens[0].components.size)
        assertTrue(isFallback(doc.screens[0].components.last()))
        assertEquals(3, doc.screens[1].components.size)
        assertTrue(isFallback(doc.screens[1].components.last()))
        assertEquals(1, doc.screens[2].components.size)
        assertEquals(1, doc.screens[3].components.size)
        assertEquals(FlowThen.NEXT, (doc.screens[3].buttons.single().action as FlowAction.RequestNotifications).then)
        // Tanınmayan `then` değeri varsayılan `next` sayılır.
        assertEquals(FlowThen.NEXT, (doc.screens[4].buttons.single().action as FlowAction.ShowPaywall).then)
    }

    @Test
    fun `cok secimli sorunun secenek eylemi ve desteklenmeyen hedefli atlama duser`() {
        val doc = f.flow(
            f.screen(
                "one",
                """{ "type": "multiChoice", "id": "q", "required": false, "options": [
                    { "id": "a", "textKey": "start", "action": ${f.NEXT} }, { "id": "b", "textKey": "start" } ] }""",
                f.button(f.NEXT),
                skip = """{ "type": "goTo", "screenId": "yok" }""",
            ),
            f.screen("two", f.button("""{ "type": "goTo", "screenId": "one" }""")),
            f.screen("two", f.button(f.NEXT)),
        ).document
        val question = doc.screens[0].questions.single()
        assertFalse(question.required)
        assertEquals(listOf(null, null), question.options.map { it.action })
        assertNull(doc.screens[0].skip)
        // Aynı kimlikli ikinci ekran yok sayılır.
        assertEquals(listOf("one", "two"), doc.screens.map { it.id })
        assertEquals("one", (doc.screens[1].buttons.single().action as FlowAction.GoTo).screenId)
    }

    @Test
    fun `baska sema surumu ve cizilebilir ekrani olmayan belge hatadir`() {
        for (version in listOf(0, 2)) expectInvalid(f.document { it.put("schemaVersion", version) })
        expectInvalid(f.document { it.remove("schemaVersion") })
        expectInvalid(f.document { it.put("screens", JSONArray()) })
        expectInvalid(f.document { it.remove("screens") })
        expectInvalid(f.document(f.screen("one", """{ "type": "video" }""")))
        expectInvalid(f.document { it.put("strings", JSONObject().put("en", JSONObject())) })
        expectInvalid(f.document { it.remove("theme") })
        try {
            FlowParser.parseResponse("""{ "flow": { "id": "onboarding" } }""")
            fail("invalid_response bekleniyordu")
        } catch (e: MonaryoException) {
            assertEquals(MonaryoException.INVALID_RESPONSE, e.code)
        }
    }

    @Test
    fun `akis kimligi bicimi denetlenir`() {
        for (id in listOf("onboarding", "ab", "a1-b2", "a".repeat(63))) FlowParser.validateId(id)
        for (id in listOf("", "a", "Onboarding", "1flow", "a_b", "a/b", "a".repeat(64))) {
            try {
                FlowParser.validateId(id)
                fail("validation_failed bekleniyordu: $id")
            } catch (e: MonaryoException) {
                assertEquals(MonaryoException.VALIDATION_FAILED, e.code)
                assertEquals(mapOf("flowId" to "invalid"), e.fields)
            }
        }
    }

    @Test
    fun `cizim modeli yerel ayari metni yazi yonunu ve sabit dugmeleri verir`() {
        val doc = f.flow {
            val strings = it.getJSONObject("strings")
            strings.getJSONObject("en").remove("start")
            strings.put("ar", JSONObject().put("start", "ابدأ"))
        }.document
        val english = FlowRenderModel(doc, listOf(Locale.forLanguageTag("en-GB")))
        assertEquals("en", english.localeTag)
        assertEquals(LayoutDirection.Ltr, english.layoutDirection)
        assertEquals(doc.strings.getValue("tr").getValue("start"), english.text("start"))
        assertEquals("", english.text("yok"))
        assertNull(english.altText(null))
        assertEquals(0.2f, english.progress(0), 0.001f)
        assertEquals(1f, english.progress(4), 0.001f)

        val arabic = FlowRenderModel(doc, listOf(Locale.forLanguageTag("ar-SA")))
        assertEquals("ar", arabic.localeTag)
        assertEquals(LayoutDirection.Rtl, arabic.layoutDirection)
        assertEquals("ابدأ", arabic.text("start"))
        assertEquals("tr", FlowRenderModel(doc, listOf(Locale.JAPANESE)).localeTag)

        assertEquals(listOf("start", "learnMore"), FlowRenderModel.pinnedButtons(doc.screens[0]).map { it.textKey })
        assertTrue(FlowRenderModel.pinnedButtons(doc.screens[1]).isEmpty())
        assertEquals(listOf("offerSee", "offerFree"), FlowRenderModel.pinnedButtons(doc.screens[4]).map { it.textKey })
    }
}
