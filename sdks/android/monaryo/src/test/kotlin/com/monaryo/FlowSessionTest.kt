package com.monaryo

import com.monaryo.internal.FlowEffect
import com.monaryo.internal.FlowEvent
import com.monaryo.internal.FlowEventType
import com.monaryo.internal.FlowSession
import com.monaryo.internal.FlowSessions
import com.monaryo.internal.FlowStep
import com.monaryo.internal.HttpResponse
import com.monaryo.internal.Iso8601
import com.monaryo.internal.format
import com.monaryo.internal.PaywallEvent
import com.monaryo.internal.QueuedEvent
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.IOException

/** Oturumu ve ürettiği olayları birlikte tutar. */
private class FlowRun(val flow: MonaryoFlow) {
    val steps = mutableListOf<FlowStep>()
    val session = FlowSession(flow, "session-1") { steps += it }.also { it.attach() }

    val screenId: String get() = session.screen().id
    val result: FlowResult? get() = session.state.value.result
    val types: List<String> get() = steps.map { it.type.value }
    val answers: List<List<String>>
        get() = steps.filter { it.type == FlowEventType.ANSWER }.map { listOf(it.questionId!!) + it.optionIds!! }

    fun select(questionId: String, optionId: String): FlowEffect? {
        val question = session.screen().questions.first { it.id == questionId }
        return session.select(question, question.options.first { it.id == optionId })
    }

    fun isSelected(questionId: String, optionId: String): Boolean =
        session.state.value.selections[questionId].orEmpty().contains(optionId)

    fun button(index: Int = 0): FlowAction = session.screen().buttons[index].action
}

class FlowSessionTest {
    private val f = FlowFixtures
    private val twoScreens = arrayOf(f.screen("one", f.button(f.NEXT)), f.screen("two", f.button(f.NEXT)))

    @Test
    fun `olaylar sifirdan baslayan sirayla uretilir ve son ekranda next tamamlar`() {
        val run = FlowRun(f.flow())
        run.session.attach()
        run.session.perform(FlowAction.Next)
        run.select("goal", "work")
        run.select("topics", "habits")
        run.select("topics", "notes")
        run.session.perform(FlowAction.Next)
        run.session.skip()
        run.session.perform(FlowAction.Complete)

        assertEquals(
            listOf(
                "flow_viewed", "flow_screen_viewed", "flow_screen_viewed", "flow_answer", "flow_screen_viewed", "flow_answer",
                "flow_screen_viewed", "flow_screen_viewed", "flow_completed",
            ),
            run.types,
        )
        assertEquals((0..8).toList(), run.steps.map { it.sequence })
        assertEquals(
            listOf(null, "welcome", "goal", "goal", "topics", "topics", "notifications", "offer", "offer"),
            run.steps.map { it.screenId },
        )
        // Çoklu seçim yanıtı dokunma sırasıyla değil belge sırasıyla bildirilir.
        assertEquals(listOf(listOf("goal", "work"), listOf("topics", "notes", "habits")), run.answers)
        assertEquals(
            FlowResult(FlowStatus.COMPLETED, mapOf("goal" to listOf("work"), "topics" to listOf("notes", "habits")), "offer"),
            run.result,
        )

        val last = FlowRun(f.flow(f.screen("only", f.button(f.NEXT))))
        last.session.perform(FlowAction.Next)
        assertEquals(FlowResult(FlowStatus.COMPLETED, emptyMap(), "only"), last.result)
    }

    @Test
    fun `secenek eylemi goTo ile dallanir ve atlanan ekranin yaniti bulunmaz`() {
        val run = FlowRun(f.flow())
        run.session.perform(FlowAction.Next)
        run.select("goal", "home")
        assertEquals("notifications", run.screenId)
        assertTrue(run.session.state.value.canGoBack)
        run.session.goBack()
        assertEquals("goal", run.screenId)
        assertTrue(run.isSelected("goal", "home"))
        run.select("goal", "learn")
        assertEquals("topics", run.screenId)
        // Değişen yanıt yeniden bildirilir.
        assertEquals(listOf(listOf("goal", "home"), listOf("goal", "learn")), run.answers)
        run.session.skip()
        run.session.skip()
        run.session.perform(FlowAction.Complete)
        assertEquals(mapOf("goal" to listOf("learn")), run.result?.answers)
        assertFalse(run.steps.any { it.questionId == "topics" })
    }

    @Test
    fun `zorunlu soru yanitlanmadan ilerletmez ama close ve openUrl etkindir`() {
        val run = FlowRun(
            f.flow(
                f.screen(
                    "one",
                    f.choice("multiChoice", "q"),
                    f.button(f.NEXT),
                    f.button("""{ "type": "complete" }"""),
                    f.button("""{ "type": "goTo", "screenId": "two" }"""),
                    f.button("""{ "type": "requestNotifications", "then": "stay" }"""),
                    f.button("""{ "type": "showPaywall", "placement": "p" }"""),
                    f.button("""{ "type": "openUrl", "url": "https://a.b" }"""),
                ),
                f.screen("two", f.button(f.NEXT)),
            ),
        )
        for (index in 0..4) {
            assertFalse(run.session.isEnabled(run.button(index)))
            assertNull(run.session.perform(run.button(index)))
        }
        assertEquals("one", run.screenId)
        assertFalse(run.session.state.value.busy)
        assertTrue(run.session.isEnabled(FlowAction.Close))
        assertTrue(run.session.isEnabled(FlowAction.Back))
        assertTrue(run.session.isEnabled(run.button(5)))
        assertEquals(FlowEffect.OpenUrl("https://a.b"), run.session.perform(run.button(5)))
        run.session.perform(FlowAction.Back)
        assertEquals("one", run.screenId)

        run.select("q", "a")
        run.select("q", "a")
        assertFalse("kaldırılan seçim yanıt sayılmaz", run.session.canAdvance())
        run.select("q", "b")
        assertTrue(run.session.canAdvance())
        run.session.perform(FlowAction.Next)
        assertEquals(listOf(listOf("q", "b")), run.answers)
        assertEquals("two", run.screenId)
    }

    @Test
    fun `yanit yalniz degisince yeniden ve temizlenen yanit bos listeyle gonderilir`() {
        val run = FlowRun(
            f.flow(
                f.screen("one", f.choice("multiChoice", "q", """ "required": false, """), f.button(f.NEXT)),
                f.screen("two", f.button(f.NEXT)),
            ),
        )
        run.session.perform(FlowAction.Next)
        assertTrue("hiç yanıtlanmayan soru bildirilmez", run.answers.isEmpty())
        run.session.goBack()
        run.select("q", "a")
        run.session.perform(FlowAction.Next)
        run.session.goBack()
        run.session.perform(FlowAction.Next)
        assertEquals(listOf(listOf("q", "a")), run.answers)
        run.session.goBack()
        run.select("q", "a")
        run.session.perform(FlowAction.Next)
        assertEquals(listOf(listOf("q", "a"), listOf("q")), run.answers)
        assertEquals(emptyList<String>(), run.steps.last { it.type == FlowEventType.ANSWER }.optionIds)
        run.session.perform(FlowAction.Next)
        assertEquals(FlowResult(FlowStatus.COMPLETED, emptyMap(), "two"), run.result)
    }

    @Test
    fun `atlama geri ve kapatma yanit gondermez ve goTo gecmise yazilir`() {
        val run = FlowRun(
            f.flow(
                f.screen("one", f.choice("singleChoice", "q"), f.button(f.NEXT), skip = """{ "type": "goTo", "screenId": "three" }"""),
                f.screen("two", f.button(f.NEXT)),
                f.screen("three", f.choice("singleChoice", "r"), f.button(f.NEXT)),
            ),
        )
        assertFalse(run.session.state.value.canGoBack)
        run.select("q", "a")
        run.session.skip()
        assertEquals("three", run.screenId)
        run.select("r", "b")
        run.session.goBack()
        assertEquals("one", run.screenId)
        assertTrue(run.isSelected("q", "a"))
        run.session.close()
        run.session.close()
        assertNull(run.session.perform(FlowAction.Next))
        run.session.skip()
        assertTrue(run.answers.isEmpty())
        assertEquals(listOf("flow_screen_viewed", "flow_dismissed"), run.types.takeLast(2))
        assertEquals(FlowResult(FlowStatus.DISMISSED, emptyMap(), "one"), run.result)
    }

    @Test
    fun `paywall ve izin surerken diger eylemler yok sayilir ve then uygulanir`() {
        for ((then, expectedScreen) in listOf(null to "two", "stay" to "one", "complete" to "one")) {
            val thenJson = then?.let { """, "then": "$it" """ }.orEmpty()
            val run = FlowRun(
                f.flow(
                    f.screen("one", f.choice("singleChoice", "q"), f.button("""{ "type": "showPaywall", "placement": "p" $thenJson }"""), skip = f.NEXT),
                    f.screen("two", f.button(f.NEXT)),
                ),
            )
            run.select("q", "a")
            val effect = run.session.perform(run.button()) as FlowEffect.ShowPaywall
            assertEquals("p", effect.placement)
            assertTrue(run.session.state.value.busy)
            val count = run.steps.size
            assertNull(run.session.perform(run.button()))
            assertNull(run.select("q", "b"))
            run.session.skip()
            run.session.goBack()
            run.session.systemBack()
            assertEquals(count, run.steps.size)
            assertTrue(run.isSelected("q", "a"))
            run.session.resume(effect.token + 1)
            assertTrue("başka işin sonucu bekleyeni sürdürmez", run.session.state.value.busy)
            run.session.resume(effect.token)
            run.session.resume(effect.token)
            assertFalse(run.session.state.value.busy)
            assertEquals(expectedScreen, run.screenId)
            assertEquals(if (then == "complete") FlowStatus.COMPLETED else null, run.result?.status)
            assertEquals(if (then == "stay") emptyList() else listOf(listOf("q", "a")), run.answers)
        }
    }

    @Test
    fun `izin beklenirken kapatilan akis gec gelen sonucla ikinci kez bitmez`() {
        val run = FlowRun(f.flow(f.screen("one", f.button("""{ "type": "requestNotifications" }""")), f.screen("two", f.button(f.NEXT))))
        val effect = run.session.perform(run.button()) as FlowEffect.RequestNotifications
        run.session.close()
        run.session.resume(effect.token)
        assertEquals(1, run.types.count { it == "flow_dismissed" })
        assertEquals(FlowResult(FlowStatus.DISMISSED, emptyMap(), "one"), run.result)
    }

    @Test
    fun `ekran yeniden kurulunca bekleyen izin dokunuslari acar ve gec yanit uygulanir`() {
        val run = FlowRun(f.flow(f.screen("one", f.button("""{ "type": "requestNotifications" }""")), f.screen("two", f.button(f.NEXT))))
        val effect = run.session.perform(run.button()) as FlowEffect.RequestNotifications
        run.session.attach()
        assertFalse(run.session.state.value.busy)
        assertEquals(2, run.steps.size)
        run.session.resume(effect.token)
        assertEquals("two", run.screenId)
    }

    @Test
    fun `eski ekrandan gec gelen dokunus yok sayilir`() {
        val run = FlowRun(f.flow(*twoScreens))
        val visit = run.session.state.value.visit
        run.session.perform(FlowAction.Next, visit)
        assertEquals("two", run.screenId)
        assertNull(run.session.perform(FlowAction.Next, visit))
        run.session.skip(visit)
        assertNull(run.result)
        assertEquals("two", run.screenId)
    }

    @Test
    fun `sistem geri tusu once geri doner sonra izin varsa kapatir yoksa etkisizdir`() {
        val locked = FlowRun(f.flow(*twoScreens) { it.put("closeButton", false) })
        locked.session.perform(FlowAction.Next)
        locked.session.systemBack()
        assertEquals("one", locked.screenId)
        locked.session.systemBack()
        assertNull(locked.result)

        val closable = FlowRun(f.flow(*twoScreens) { it.put("closeButton", true).put("backButton", false) })
        closable.session.perform(FlowAction.Next)
        closable.session.systemBack()
        assertEquals(FlowResult(FlowStatus.DISMISSED, emptyMap(), "two"), closable.result)
    }

    @Test
    fun `sonuc bir kez alinir ve disaridan kapatma surmekte olan akisi dismissed yapar`() {
        val run = FlowRun(f.flow(*twoScreens))
        assertNull(run.session.takeResult())
        run.session.perform(FlowAction.Next)
        assertEquals(FlowResult(FlowStatus.DISMISSED, emptyMap(), "two"), run.session.end())
        assertEquals(FlowStatus.DISMISSED, run.session.takeResult()?.status)
        assertNull(run.session.takeResult())
        // Biten akışın sonucu değişmez.
        run.session.perform(FlowAction.Next)
        assertEquals(FlowStatus.DISMISSED, run.session.end().status)
        assertEquals(1, run.types.count { it == "flow_dismissed" })

        // Hiç görünmemiş akış için olay üretilmez.
        val steps = mutableListOf<FlowStep>()
        val unseen = FlowSession(f.flow(*twoScreens), "session-2") { steps += it }
        assertNull(unseen.perform(FlowAction.Next))
        unseen.close()
        assertNull(unseen.state.value.result)
        assertEquals(FlowStatus.DISMISSED, unseen.end().status)
        assertTrue(steps.isEmpty())
    }

    @Test
    fun `Compose oturumu kimligiyle korunur ve birakilinca kapanir`() {
        var created = 0
        val create = { created++; FlowSession(f.flow(*twoScreens), "kept-$created") { } }
        val first = FlowSessions.obtain(null, create)
        assertSame(first, FlowSessions.obtain(first.id, create))
        assertEquals(1, created)
        FlowSessions.release(first)
        assertEquals(FlowStatus.DISMISSED, first.state.value.result?.status)
        assertNotEquals(first.id, FlowSessions.obtain(first.id, create).also(FlowSessions::release).id)
    }
}

class FlowClientTest {
    private val f = FlowFixtures
    private val env = TestEnv(captureEvents = false)
    private val uuidV4 = Regex("^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$")

    private suspend fun expectCode(code: String, block: suspend () -> Unit) {
        try {
            block()
        } catch (e: MonaryoException) {
            assertEquals(code, e.code)
            return
        }
        fail("$code bekleniyordu")
    }

    private fun sentEvents(): List<JSONObject> =
        env.http.requests.filter { it.url.endsWith("/sdk/v1/events") }.flatMap { request ->
            val events = JSONObject(request.body!!).getJSONArray("events")
            (0 until events.length()).map { events.getJSONObject(it) }
        }

    private fun acceptEvents() {
        env.http.fallback = { HttpResponse(200, """{ "accepted": 1, "duplicates": 0 }""", emptyMap()) }
    }

    @Test
    fun `getFlow yayindaki akisi indirir ve onbellege almaz`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        repeat(2) { env.http.enqueue(200, f.response()) }
        val flow = monaryo.getFlow("onboarding")
        assertEquals("onboarding", flow.id)
        assertEquals(3, flow.version)
        assertEquals(5, flow.document.screens.size)
        monaryo.getFlow("onboarding")
        val requests = env.http.requests.filter { it.url.contains("/sdk/v1/flows/") }
        assertEquals(2, requests.size)
        assertEquals("GET", requests[0].method)
        assertEquals("https://api.test.monaryo.com/sdk/v1/flows/onboarding", requests[0].url)
    }

    @Test
    fun `gecersiz kimlik istek gonderilmeden reddedilir ve sunucu ile belge hatalari tasinir`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        val before = env.http.requests.size
        for (id in listOf("", "a", "Onboarding", "a/b")) expectCode(MonaryoException.VALIDATION_FAILED) { monaryo.getFlow(id) }
        assertEquals(before, env.http.requests.size)

        env.http.enqueue(404, """{ "type": "about:blank", "title": "Not Found", "status": 404, "code": "flow_not_found", "traceId": "t" }""")
        expectCode(MonaryoException.FLOW_NOT_FOUND) { monaryo.getFlow("onboarding") }
        env.http.enqueue(200, f.response(f.document { it.put("schemaVersion", 2) }))
        expectCode(MonaryoException.INVALID_RESPONSE) { monaryo.getFlow("onboarding") }
        env.http.fallback = { throw IOException("bağlantı yok") }
        expectCode(MonaryoException.NETWORK_ERROR) { monaryo.getFlow("onboarding") }
    }

    @Test
    fun `akis olaylari sozlesmedeki alanlarla ve paywall alanlari olmadan gonderilir`() {
        val monaryo = env.create(appUserId = "user_42")
        acceptEvents()
        val session = monaryo.newFlowSession(f.flow(), "tr-TR")
        assertTrue(uuidV4.matches(session.id))
        session.attach()
        session.perform(FlowAction.Next)
        val goal = session.screen().questions.single()
        session.select(goal, goal.options[0])

        val events = sentEvents()
        assertEquals(listOf("flow_viewed", "flow_screen_viewed", "flow_screen_viewed", "flow_answer", "flow_screen_viewed"), events.map { it.getString("type") })
        assertEquals((0..4).toList(), events.map { it.getInt("sequence") })
        assertEquals(5, events.map { it.getString("id") }.toSet().size)
        for (event in events) {
            assertTrue(uuidV4.matches(event.getString("id")))
            assertEquals("user_42", event.getString("appUserId"))
            assertEquals(Iso8601.format(env.now), event.getString("occurredAt"))
            assertEquals("onboarding", event.getString("flowId"))
            assertEquals(3, event.getInt("flowVersion"))
            assertEquals(session.id, event.getString("sessionId"))
            assertEquals("tr-TR", event.getString("locale"))
            assertFalse(event.has("offeringId") || event.has("paywallId") || event.has("packageId"))
        }
        assertFalse(events[0].has("screenId"))
        assertEquals("welcome", events[1].getString("screenId"))
        // Soru `attributeKey` tanımlıyorsa yanıtı özniteliğe sunucu bu olaydan yazar; SDK ayrıca öznitelik göndermez.
        assertEquals("onboarding_goal", goal.attributeKey)
        val answer = events[3]
        assertEquals("goal", answer.getString("screenId"))
        assertEquals("goal", answer.getString("questionId"))
        assertEquals("""["work"]""", answer.getJSONArray("optionIds").toString())
        assertFalse(events[2].has("questionId") || events[2].has("optionIds"))
        assertFalse(env.http.requests.any { it.url.endsWith("/attributes") })
        assertTrue(monaryo.pendingEvents().isEmpty())
    }

    @Test
    fun `temizlenen yanit bos optionIds ile gonderilir`() {
        val monaryo = env.create(appUserId = "user_42")
        acceptEvents()
        val flow = f.flow(
            f.screen("one", f.choice("multiChoice", "q", """ "required": false, "attributeKey": "topics", """), f.button(f.NEXT)),
            f.screen("two", f.button(f.NEXT)),
        )
        val session = monaryo.newFlowSession(flow, null)
        session.attach()
        val question = session.screen().questions.single()
        session.select(question, question.options[2])
        session.select(question, question.options[0])
        session.perform(FlowAction.Next)
        session.goBack()
        session.select(question, question.options[0])
        session.select(question, question.options[2])
        session.perform(FlowAction.Next)
        val answers = sentEvents().filter { it.getString("type") == "flow_answer" }
        assertEquals(listOf("""["a","c"]""", "[]"), answers.map { it.getJSONArray("optionIds").toString() })
        assertFalse(answers[0].has("locale"))
    }

    @Test
    fun `cevrimdisi akis olayi ayni id ile saklanir ve paywall olaylariyla birlikte gonderilir`() = runBlocking {
        val monaryo = env.create(appUserId = "user_42")
        env.http.enqueue(200, PaywallFixtures.offerings())
        val offering = monaryo.getOfferings().current!!
        env.http.fallback = { throw IOException("bağlantı yok") }
        val session = monaryo.newFlowSession(f.flow(), "tr")
        session.attach()
        monaryo.enqueuePaywallEvent(PaywallEventType.PAYWALL_IMPRESSION, offering)

        val pending = monaryo.pendingEvents()
        assertEquals(listOf("flow_viewed", "flow_screen_viewed", "paywall_impression"), pending.map { it.toJson().getString("type") })
        assertTrue(pending[0] is FlowEvent && pending[2] is PaywallEvent)
        // Kuyruk diske yazılıp yeniden okununca olaylar aynı kalır.
        assertEquals(pending, pending.map { QueuedEvent.fromJson(JSONObject(it.toJson().toString())) })

        // Uygulama yeniden açılınca kuyruk aynı kimliklerle, tek istekte gönderilir.
        val before = env.http.requests.size
        env.http.fallback = null
        env.http.enqueue(200, """{ "accepted": 3, "duplicates": 0 }""")
        val restarted = env.create(appUserId = "user_42")
        val sent = JSONObject(env.http.requests.drop(before).single { it.url.endsWith("/sdk/v1/events") }.body!!).getJSONArray("events")
        assertEquals(pending.map { it.id }, (0 until sent.length()).map { sent.getJSONObject(it).getString("id") })
        assertTrue(restarted.pendingEvents().isEmpty())
    }

    @Test
    fun `sunum istegi sonucu dinleyiciye bir kez iletir`() {
        val monaryo = env.create(appUserId = "user_42")
        acceptEvents()
        val results = mutableListOf<FlowPresentationResult>()
        val request = PresentationRegistry.Request.Flow("onboarding", FlowOptions()) { results += it }
        val id = PresentationRegistry.register(request)
        assertNotNull(PresentationRegistry.get(id))
        val session = monaryo.newFlowSession(f.flow(), null).also { request.session = it }
        session.attach()
        session.perform(FlowAction.Next)
        val goal = session.screen().questions.single()
        session.select(goal, goal.options[1])
        // Etkinlik akış bitmeden kapanırsa akış kapatılmış sayılır.
        PresentationRegistry.complete(id, PresentationResult.Cancelled)
        PresentationRegistry.complete(id, PresentationResult.Cancelled)
        val finished = results.single() as FlowPresentationResult.Finished
        assertEquals(FlowResult(FlowStatus.DISMISSED, mapOf("goal" to listOf("home")), "notifications"), finished.result)
        assertEquals("flow_dismissed", sentEvents().last().getString("type"))
        assertNull(PresentationRegistry.get(id))
    }

    @Test
    fun `tamamlanan akisin ve acilamayan sunumun sonucu`() {
        val monaryo = env.create(appUserId = "user_42")
        acceptEvents()
        val results = mutableListOf<FlowPresentationResult>()
        val completed = PresentationRegistry.Request.Flow("onboarding", FlowOptions()) { results += it }
        val session = monaryo.newFlowSession(f.flow(f.screen("only", f.button(f.NEXT))), null).also { completed.session = it }
        session.attach()
        session.perform(FlowAction.Next)
        PresentationRegistry.complete(PresentationRegistry.register(completed), PresentationResult.Cancelled)
        assertEquals(FlowResult(FlowStatus.COMPLETED, emptyMap(), "only"), (results[0] as FlowPresentationResult.Finished).result)

        // Akış indirilemeden kapanan etkinlik: ekran yok.
        val loading = PresentationRegistry.Request.Flow("onboarding", FlowOptions()) { results += it }
        PresentationRegistry.complete(PresentationRegistry.register(loading), PresentationResult.Cancelled)
        assertEquals(FlowResult(FlowStatus.DISMISSED, emptyMap(), null), (results[1] as FlowPresentationResult.Finished).result)

        val failing = PresentationRegistry.Request.Flow("onboarding", FlowOptions()) { results += it }
        val error = MonaryoException(MonaryoException.FLOW_NOT_FOUND, "yok")
        PresentationRegistry.complete(PresentationRegistry.register(failing), PresentationResult.Error(error))
        assertSame(error, (results[2] as FlowPresentationResult.Error).error)
        assertEquals(3, results.size)
    }

    @Test
    fun `bildirim izni ve baglanti geri cagrilari seceneklerde tasinir`() {
        val empty = FlowOptions()
        assertNull(empty.onRequestNotifications)
        assertNull(empty.onOpenUrl)
        val opened = mutableListOf<String>()
        val granted = mutableListOf<Boolean>()
        val options = FlowOptions(
            onRequestNotifications = { _, completion -> completion.complete(false) },
            onOpenUrl = { opened += it },
        )
        options.onOpenUrl?.invoke("https://a.b")
        assertEquals(listOf("https://a.b"), opened)
        assertNotNull(options.onRequestNotifications)
        FlowNotificationCompletion { granted += it }.complete(true)
        assertEquals(listOf(true), granted)
    }
}
