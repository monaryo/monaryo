package com.monaryo.kmp

import com.monaryo.kmp.internal.ModelParser
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.put
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertIs
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** `Monaryo.presentFlow` (sözleşme 7.4): köprü argümanları, sonuç eşlemesi ve bildirim izni geri çağrısı. */
class FlowTest {
    private var bridge = FakeNativeBridge()

    private suspend fun configured(platform: String = "ios") {
        bridge = FakeNativeBridge(platform)
        Monaryo.bridgeOverride = { bridge }
        Monaryo.configure(SAMPLE_PUBLIC_KEY)
    }

    @AfterTest
    fun tearDown() = Monaryo.resetForTests()

    private fun JsonObject.text(key: String): String? = (this[key] as? JsonPrimitive)?.takeIf { it.isString }?.content

    /** Akışı açık tutar: `presentFlow` çağrısı [finish] çağrılana dek bekler. */
    private fun holdFlowOpen(): CompletableDeferred<Int> {
        val started = CompletableDeferred<Int>()
        bridge.responder = { call ->
            if (call.method == "presentFlow") {
                started.complete(call.requestId)
                Reply.Pending
            } else {
                FakeNativeBridge.defaultReply(call)
            }
        }
        return started
    }

    private fun finish(requestId: Int, json: String = Fixtures.FLOW_COMPLETED) = bridge.complete(requestId, FakeNativeBridge.text(json))

    @Test
    fun flowResultsAreMapped() = runTest {
        configured()
        val completed = assertIs<FlowResult.Completed>(Monaryo.presentFlow("onboarding"))
        assertEquals(mapOf("goal" to listOf("work"), "topics" to listOf("notes", "habits")), completed.answers)
        assertEquals("offer", completed.lastScreenId)
        val args = bridge.lastCall("presentFlow").args
        assertEquals("onboarding", args.text("flowId"))
        // Geri çağrı verilmediyse izin uygulamaya sorulmaz; akış hemen sürer.
        assertEquals(JsonPrimitive(false), args["handlesNotifications"])

        bridge.responder = { FakeNativeBridge.text("""{"type":"dismissed","answers":{},"lastScreenId":"welcome"}""") }
        val dismissed = assertIs<FlowResult.Dismissed>(Monaryo.presentFlow("onboarding"))
        assertTrue(dismissed.answers.isEmpty())
        assertEquals("welcome", dismissed.lastScreenId)

        // Akış yüklenirken kapatıldıysa son ekran yoktur.
        bridge.responder = { FakeNativeBridge.text("""{"type":"dismissed"}""") }
        assertNull(assertIs<FlowResult.Dismissed>(Monaryo.presentFlow("onboarding")).lastScreenId)
    }

    @Test
    fun getFlowReturnsTheDocumentAsSent() = runTest {
        configured()
        val document = """{"schemaVersion":1,"defaultLocale":"tr","screens":[{"id":"welcome","components":[]}],"x-future":true}"""
        bridge.responder = { call ->
            if (call.method == "getFlow") FakeNativeBridge.text("""{"id":"onboarding","version":3,"document":$document}""")
            else FakeNativeBridge.defaultReply(call)
        }
        val flow = Monaryo.getFlow("onboarding")
        assertEquals("onboarding", flow.id)
        assertEquals(3, flow.version)
        // Çizicinin tanımadığı alanlar da korunur.
        assertEquals(document, flow.documentJson)
        assertEquals("onboarding", bridge.lastCall("getFlow").args.text("flowId"))
    }

    @Test
    fun getFlowValidatesAndPropagatesErrors() = runTest {
        configured()
        // Geçersiz kimlik köprüye gitmeden reddedilir.
        assertEquals(MonaryoErrorCode.VALIDATION_FAILED, assertFailsWith<MonaryoException> { Monaryo.getFlow("Bad Id") }.code)
        assertEquals(0, bridge.count("getFlow"))
        // presentFlow'un aksine indirme hatası istisnadır.
        bridge.responder = { FakeNativeBridge.failure("flow_not_found") }
        assertEquals(MonaryoErrorCode.FLOW_NOT_FOUND, assertFailsWith<MonaryoException> { Monaryo.getFlow("onboarding") }.code)
        // Belgesi nesne olmayan yanıt beklenmeyen yanıttır.
        bridge.responder = { FakeNativeBridge.text("""{"id":"onboarding","version":3,"document":[]}""") }
        assertEquals(MonaryoErrorCode.UNEXPECTED_RESPONSE, assertFailsWith<MonaryoException> { Monaryo.getFlow("onboarding") }.code)
    }

    @Test
    fun flowAnswersAreNotWrittenAsAttributesByTheSdk() = runTest {
        configured()
        assertIs<FlowResult.Completed>(Monaryo.presentFlow("onboarding"))
        // Öznitelikler sunucuda `flow_answer` olaylarından yazılır (sözleşme 3.13).
        assertEquals(0, bridge.count("setAttributes"))
    }

    @Test
    fun flowErrorsAreResultsNotExceptions() = runTest {
        configured()
        // Köprüler indirme ve gösterim hatalarını reddederek bildirir.
        bridge.responder = { FakeNativeBridge.failure("flow_not_found", "Akış yayında değil") { put("status", 404) } }
        val notFound = assertIs<FlowResult.Error>(Monaryo.presentFlow("onboarding"))
        assertEquals(MonaryoErrorCode.FLOW_NOT_FOUND, notFound.error.code)
        assertEquals(404, notFound.error.status)

        bridge.responder = { FakeNativeBridge.failure("presentation_unavailable", "Etkin pencere yok") }
        assertEquals(MonaryoErrorCode.PRESENTATION_UNAVAILABLE, assertIs<FlowResult.Error>(Monaryo.presentFlow("onboarding")).error.code)

        // Swift `decoding_failed`, Kotlin `invalid_response` kodu tek tipe çevrilir.
        bridge.responder = { FakeNativeBridge.failure("decoding_failed", "Akış belgesi çözülemedi") }
        val undecodable = assertIs<FlowResult.Error>(Monaryo.presentFlow("onboarding"))
        assertEquals(MonaryoErrorCode.UNEXPECTED_RESPONSE, undecodable.error.code)
        assertEquals("decoding_failed", undecodable.error.nativeCode)

        bridge.responder = { FakeNativeBridge.text("""{"type":"error","error":{"code":"network_error","message":"Bağlantı yok"}}""") }
        assertEquals(MonaryoErrorCode.NETWORK_ERROR, assertIs<FlowResult.Error>(Monaryo.presentFlow("onboarding")).error.code)

        bridge.responder = { FakeNativeBridge.text("""{"type":"baska"}""") }
        assertEquals(MonaryoErrorCode.UNEXPECTED_RESPONSE, assertIs<FlowResult.Error>(Monaryo.presentFlow("onboarding")).error.code)
    }

    @Test
    fun invalidFlowIdIsRejectedBeforeTheBridge() = runTest {
        configured()
        for (flowId in listOf("", "Onboarding", "1akis", "a", "akış", "onboarding flow", "a".repeat(64))) {
            val error = assertMonaryoError(MonaryoErrorCode.VALIDATION_FAILED) { Monaryo.presentFlow(flowId) }
            assertEquals(mapOf("flowId" to "invalid"), error.fields)
        }
        assertEquals(0, bridge.count("presentFlow"))
        assertIs<FlowResult.Completed>(Monaryo.presentFlow("a".repeat(63)))
    }

    @Test
    fun flowRequiresConfiguration() = runTest {
        assertMonaryoError(MonaryoErrorCode.NOT_CONFIGURED) { Monaryo.presentFlow("onboarding") }
    }

    @Test
    fun notificationRequestIsAnsweredByTheAppCallback() = runTest {
        configured()
        val started = holdFlowOpen()
        var asked = 0
        val flow = async {
            Monaryo.presentFlow(
                "onboarding",
                FlowOptions(onRequestNotifications = {
                    asked += 1
                    true
                }),
            )
        }
        val requestId = started.await()
        assertEquals(JsonPrimitive(true), bridge.lastCall("presentFlow").args["handlesNotifications"])
        assertTrue(bridge.handlesFlowNotifications)

        bridge.requestFlowNotifications("istek-1")
        testScheduler.advanceUntilIdle()
        assertEquals(1, asked)
        val answer = bridge.lastCall("resolveFlowNotifications").args
        assertEquals("istek-1", answer.text("requestId"))
        assertEquals(JsonPrimitive(true), answer["granted"])

        finish(requestId)
        assertIs<FlowResult.Completed>(flow.await())
        // Akış kapanınca dinleyici kaldırılır.
        assertFalse(bridge.handlesFlowNotifications)
    }

    @Test
    fun failingNotificationCallbackCountsAsDenied() = runTest {
        configured()
        val started = holdFlowOpen()
        val flow = async {
            Monaryo.presentFlow("onboarding", FlowOptions(onRequestNotifications = { throw IllegalStateException("izin sorulamadı") }))
        }
        val requestId = started.await()
        bridge.requestFlowNotifications("istek-2")
        testScheduler.advanceUntilIdle()
        assertEquals(JsonPrimitive(false), bridge.lastCall("resolveFlowNotifications").args["granted"])
        finish(requestId, """{"type":"dismissed","answers":{},"lastScreenId":"notifications"}""")
        assertEquals("notifications", assertIs<FlowResult.Dismissed>(flow.await()).lastScreenId)
    }

    @Test
    fun pendingNotificationCallbackIsCancelledWhenTheFlowCloses() = runTest {
        configured()
        val started = holdFlowOpen()
        val neverAnswered = CompletableDeferred<Boolean>()
        val flow = async { Monaryo.presentFlow("onboarding", FlowOptions(onRequestNotifications = { neverAnswered.await() })) }
        val requestId = started.await()
        bridge.requestFlowNotifications("istek-3")
        testScheduler.advanceUntilIdle()
        // Kullanıcı izin penceresi açıkken akışı kapattı: sonuç beklemeden döner, yanıt gönderilmez.
        finish(requestId, """{"type":"dismissed","answers":{},"lastScreenId":"notifications"}""")
        assertIs<FlowResult.Dismissed>(flow.await())
        assertEquals(0, bridge.count("resolveFlowNotifications"))
        assertFalse(bridge.handlesFlowNotifications)
    }

    @Test
    fun secondFlowWhileOneIsOpenIsAnErrorResult() = runTest {
        configured()
        val started = holdFlowOpen()
        val first = async { Monaryo.presentFlow("onboarding") }
        val requestId = started.await()
        val second = assertIs<FlowResult.Error>(Monaryo.presentFlow("survey"))
        assertEquals(MonaryoErrorCode.PRESENTATION_UNAVAILABLE, second.error.code)
        assertEquals(1, bridge.count("presentFlow"))
        finish(requestId)
        assertIs<FlowResult.Completed>(first.await())
        // Kilit serbest kaldı: yeni akış açılabilir.
        bridge.responder = FakeNativeBridge::defaultReply
        assertIs<FlowResult.Completed>(Monaryo.presentFlow("survey"))
    }

    @Test
    fun parserRejectsMalformedAnswers() {
        val completed = assertIs<FlowResult.Completed>(ModelParser.parseFlowResult("""{"type":"completed","answers":null}"""))
        assertTrue(completed.answers.isEmpty())
        for (json in listOf("""{"type":"completed","answers":{"goal":"work"}}""", """{"type":"completed","answers":{"goal":[1]}}""", "[]")) {
            val error = runCatching { ModelParser.parseFlowResult(json) }.exceptionOrNull()
            assertEquals(MonaryoErrorCode.UNEXPECTED_RESPONSE, assertIs<MonaryoException>(error).code)
        }
    }

    @Test
    fun flowNotFoundIsAKnownCode() {
        assertEquals(MonaryoErrorCode.FLOW_NOT_FOUND, MonaryoErrorCode.normalize("flow_not_found"))
    }
}
