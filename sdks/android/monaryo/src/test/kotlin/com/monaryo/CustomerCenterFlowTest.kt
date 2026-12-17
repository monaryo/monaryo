package com.monaryo

import com.monaryo.internal.CustomerCenterActionType
import com.monaryo.internal.CustomerCenterActions
import com.monaryo.internal.CustomerCenterConfig
import com.monaryo.internal.CustomerCenterController
import com.monaryo.internal.CustomerCenterController.Outcome
import com.monaryo.internal.CustomerCenterEvent
import com.monaryo.internal.CustomerCenterEventDraft
import com.monaryo.internal.CustomerCenterFlowKind
import com.monaryo.internal.CustomerCenterFlowSession
import com.monaryo.internal.CustomerCenterRenderModel
import com.monaryo.internal.CustomerCenterStrings
import com.monaryo.internal.CustomerCenterTarget
import com.monaryo.internal.JsonParser
import com.monaryo.internal.ProductType
import com.monaryo.internal.PurchaseFlowResult
import com.monaryo.internal.QueuedEvent
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Locale

class CustomerCenterFlowTest {

    private val json = """
        { "version": 3,
          "cancel": { "survey": true, "title": null, "defaultOfferId": null, "yeniAlan": 1, "reasons": [
            { "id": "too_expensive", "title": "Pahalı", "freeText": false, "offerId": "indirim" },
            { "id": "technical_issues", "title": null, "freeText": true, "offerId": "destek" },
            { "id": "other", "title": null, "freeText": false, "offerId": "bilinmeyen" },
            { "id": "temporary", "title": null, "freeText": false, "offerId": null } ] },
          "refund": { "survey": false, "title": null, "reasons": [], "defaultOfferId": "erisim" },
          "offers": [
            { "id": "indirim", "type": "google_offer", "productId": "premium", "offerIdentifier": "kal50" },
            { "id": "destek", "type": "support" },
            { "id": "bilinmeyen", "type": "hologram" },
            { "id": "erisim", "type": "promotional_access", "entitlementId": "premium", "duration": "P7D" } ],
          "support": { "email": "destek@example.com", "url": null } }
    """.trimIndent()
    private val config = CustomerCenterConfig.parse(json)
    private val target = CustomerCenterTarget("premium", "google")
    private val allTypes = setOf("google_offer", "switch_plan", "pause", "support", "message", "promotional_access")

    private inner class FakeActions(
        var config: CustomerCenterConfig? = this@CustomerCenterFlowTest.config,
        var types: Set<String> = allTypes,
    ) : CustomerCenterActions {
        val events = mutableListOf<CustomerCenterEventDraft>()
        var delayMillis = 0L
        var failure: MonaryoException? = null
        val calls = mutableListOf<String>()
        private val info = JsonParser.parseSubscriberResponse(Fixtures.subscriber("user_1", "premium")).first

        override fun supportedOfferTypes(target: CustomerCenterTarget) = types
        override suspend fun config(target: CustomerCenterTarget, sessionId: String): CustomerCenterConfig {
            calls += "config:$sessionId"
            delay(delayMillis)
            return config ?: throw MonaryoException.NetworkError(null)
        }
        override fun track(events: List<CustomerCenterEventDraft>) {
            this.events += events
        }
        override suspend fun purchase(offer: CustomerCenterConfig.Offer, target: CustomerCenterTarget): CustomerInfo {
            calls += "purchase:${offer.offerIdentifier}"
            failure?.let { throw it }
            return info
        }
        override suspend fun claimAccess(target: CustomerCenterTarget, offerId: String, sessionId: String): CustomerInfo {
            calls += "claim:$offerId"
            return info
        }
        val sentTypes get() = events.map { it.type }
    }

    private var sessions = 0
    private fun controller(actions: FakeActions, timeout: Long = 1_000) = CustomerCenterController(actions, timeout) { "oturum-${++sessions}" }

    @Test
    fun `neden teklifi acar teklif gecilince magazaya gidilir`() = runBlocking {
        val actions = FakeActions()
        val c = controller(actions)
        assertEquals(Outcome.None, c.start(CustomerCenterFlowKind.CANCEL, target))
        assertEquals(CustomerCenterFlowSession.Step.Survey, c.session.value?.step)
        c.answer("too_expensive", "yok sayılır")
        assertEquals("indirim", (c.session.value?.step as CustomerCenterFlowSession.Step.Offer).offer.id)
        assertEquals(Outcome.OpenStore(CustomerCenterFlowKind.CANCEL, target), c.skip())
        assertNull(c.session.value)
        assertEquals(
            listOf("cancel_flow_started", "cancel_survey_answered", "cancel_offer_shown", "cancel_offer_declined", "cancel_flow_continued"),
            actions.sentTypes,
        )
        assertEquals(setOf("oturum-1"), actions.events.map { it.sessionId }.toSet())
        assertNull(actions.events[1].comment)
        assertEquals("too_expensive", actions.events[3].reasonId)
        assertEquals("indirim", actions.events[3].offerId)
    }

    @Test
    fun `anket yanitlanmadan ve taninmayan teklifte dogrudan magazaya gecilir`() = runBlocking {
        val actions = FakeActions()
        val c = controller(actions)
        c.start(CustomerCenterFlowKind.CANCEL, target)
        assertTrue(c.skip() is Outcome.OpenStore)
        assertEquals(listOf("cancel_flow_started", "cancel_flow_continued"), actions.sentTypes)

        actions.events.clear()
        c.start(CustomerCenterFlowKind.CANCEL, target)
        assertTrue(c.answer("other") is Outcome.OpenStore)
        assertFalse("cancel_offer_shown" in actions.sentTypes)

        // Satın alma yapılamayan kipte mağaza teklifi gösterilmeden atlanır.
        actions.types = setOf("support")
        c.start(CustomerCenterFlowKind.CANCEL, target)
        assertTrue(c.answer("too_expensive") is Outcome.OpenStore)
    }

    @Test
    fun `ayar okunamazsa gecikirse ya da akis kapaliysa magaza hemen acilir`() = runBlocking {
        val actions = FakeActions(config = null)
        assertTrue(controller(actions).start(CustomerCenterFlowKind.CANCEL, target) is Outcome.OpenStore)
        actions.config = config.copy(cancel = null)
        assertTrue(controller(actions).start(CustomerCenterFlowKind.CANCEL, target) is Outcome.OpenStore)
        actions.config = config
        actions.delayMillis = 5_000
        assertTrue(controller(actions, timeout = 20).start(CustomerCenterFlowKind.CANCEL, target) is Outcome.OpenStore)
        assertTrue(actions.events.isEmpty())
    }

    @Test
    fun `hazirlanan ayar ilk akista kullanilir sonrakinde yeniden okunur`() = runBlocking {
        val actions = FakeActions()
        val c = controller(actions)
        c.prepare(target)
        assertEquals(config, c.config.value)
        c.start(CustomerCenterFlowKind.CANCEL, target)
        c.close()
        c.start(CustomerCenterFlowKind.CANCEL, target)
        assertEquals(listOf("config:oturum-1", "config:oturum-2"), actions.calls)
    }

    @Test
    fun `kabul bir kez yazilir vazgecilen satin almada teklif acik kalir`() = runBlocking {
        val actions = FakeActions()
        val c = controller(actions)
        c.start(CustomerCenterFlowKind.CANCEL, target)
        c.answer("too_expensive")
        actions.failure = MonaryoException.PurchaseCancelled()
        assertEquals(Outcome.None, c.accept())
        assertTrue(c.session.value != null)
        actions.failure = MonaryoException(MonaryoException.STORE_PROBLEM, "x")
        assertEquals("flow.offer.failed", (c.accept() as Outcome.Failed).messageKey)
        actions.failure = null
        assertEquals("flow.offer.applied", (c.accept() as Outcome.Finished).messageKey)
        assertNull(c.session.value)
        assertEquals(1, actions.sentTypes.count { it == "cancel_offer_accepted" })
        assertFalse("cancel_offer_declined" in actions.sentTypes)

        c.start(CustomerCenterFlowKind.CANCEL, target)
        c.answer("too_expensive")
        actions.failure = MonaryoException.PurchasePending()
        assertEquals(Outcome.Finished("flow.offer.pending"), c.accept())
    }

    @Test
    fun `iade akisi sureli erisim verir`() = runBlocking {
        val actions = FakeActions()
        val c = controller(actions)
        c.start(CustomerCenterFlowKind.REFUND, target)
        assertEquals("flow.access.granted", (c.accept() as Outcome.Finished).messageKey)
        assertEquals("claim:erisim", actions.calls.last())
        assertEquals(listOf("refund_flow_started", "refund_offer_shown", "refund_offer_accepted"), actions.sentTypes)
    }

    @Test
    fun `aciklama kod noktasiyla sinirlanir ve bos metin gonderilmez`() = runBlocking {
        val actions = FakeActions()
        val c = controller(actions)
        c.start(CustomerCenterFlowKind.CANCEL, target)
        c.answer("technical_issues", "  " + "😀".repeat(600))
        assertEquals(500, actions.events[1].comment!!.let { it.codePointCount(0, it.length) })
        assertEquals(Outcome.ContactSupport, c.accept())
        c.start(CustomerCenterFlowKind.CANCEL, target)
        c.answer("technical_issues", "   ")
        assertNull(actions.events.last { it.type == "cancel_survey_answered" }.comment)
    }

    // --- Ağ ve satın alma ---

    private suspend fun monaryo(env: TestEnv): Monaryo {
        val recurring = PlayObjects.Phase(200_000_000L, "₺200", "P1M", recurrenceMode = 1, cycles = 0)
        env.billing.products = mapOf(
            ProductType.SUBS to listOf(
                PlayObjects.subscriptionWithOffers(
                    "premium",
                    listOf(
                        PlayObjects.Offer("monthly", null, listOf(recurring)),
                        PlayObjects.Offer("monthly", "kal50", listOf(PlayObjects.Phase(100_000_000L, "₺100", "P1M"), recurring)),
                    ),
                ),
                PlayObjects.subscriptionWith("lite", listOf(PlayObjects.BasePlan("monthly", "₺50", 50_000_000L, billingPeriod = "P1M"))),
            ),
        )
        env.billing.purchasesByType = mapOf(ProductType.SUBS to listOf(PlayObjects.purchase("premium", "eski", acknowledged = true)))
        env.http.fallback = { request ->
            com.monaryo.internal.HttpResponse(200, if ("/customer-center?" in request.url) json else Fixtures.subscriber("user_1", "premium"), emptyMap())
        }
        return env.create(appUserId = "user_1")
    }

    @Test
    fun `ayar istegi ve olay govdesi sozlesmedeki alanlari tasir`() = runBlocking {
        val env = TestEnv()
        val actions = monaryo(env).customerCenterActions({ fakeActivity() }, "tr-TR")
        assertEquals(4, actions.config(target, "oturum").offers.size)
        assertTrue(
            env.http.requests.last().url.endsWith(
                "/sdk/v1/customer-center?appUserId=user_1&store=google&productId=premium&sessionId=oturum&locale=tr-TR",
            ),
        )
        actions.track(listOf(CustomerCenterEventDraft("cancel_survey_answered", "oturum", "google", "premium", "other", "Not")))
        val event = env.http.sentEvents().single()
        assertEquals(
            setOf("id", "type", "appUserId", "occurredAt", "sessionId", "store", "productId", "reasonId", "comment", "locale"),
            event.keys().asSequence().toSet(),
        )
        assertEquals(event.toString(), (QueuedEvent.fromJson(event) as CustomerCenterEvent).toJson().toString())
        assertNull(QueuedEvent.fromJson(JSONObject(event.toString()).put("type", "cancel_hologram")))
    }

    @Test
    fun `ayni urunun teklifi degisim parametresi olmadan ucuz plan eski abonelik degistirilerek alinir`() = runBlocking {
        val env = TestEnv()
        val actions = monaryo(env).customerCenterActions({ fakeActivity() }, "tr")
        assertTrue("google_offer" in actions.supportedOfferTypes(target))
        assertFalse("switch_plan" in actions.supportedOfferTypes(CustomerCenterTarget("a", "apple")))

        env.billing.nextFlowResult = PurchaseFlowResult.Success(listOf(PlayObjects.purchase("premium", "yeni")))
        actions.purchase(config.offers.first(), target)
        assertEquals("token-monthly-kal50", env.billing.launchedOfferToken)
        assertNull(env.billing.launchedReplacement)
        assertFalse(JSONObject(env.http.requests.last { it.url.endsWith("/purchases") }.body!!).has("presentedOfferingId"))

        env.billing.nextFlowResult = PurchaseFlowResult.Success(listOf(PlayObjects.purchase("premium", "yeni2")))
        actions.purchase(CustomerCenterConfig.Offer("ucuz", "switch_plan", productId = "lite:monthly"), target)
        assertEquals("token-monthly", env.billing.launchedOfferToken)
        assertEquals("premium", env.billing.launchedReplacement?.oldProductId)
        assertEquals(SubscriptionReplacementMode.DEFERRED, env.billing.launchedReplacement?.mode)
    }

    @Test
    fun `play teklifi dondurmezse urun yok hatasi verilir`() = runBlocking {
        val env = TestEnv()
        val actions = monaryo(env).customerCenterActions({ fakeActivity() }, "tr")
        val code = try {
            actions.purchase(CustomerCenterConfig.Offer("x", "google_offer", productId = "premium", offerIdentifier = "yok"), target)
            null
        } catch (e: MonaryoException) {
            e.code
        }
        assertEquals(MonaryoException.PRODUCT_NOT_AVAILABLE, code)
        assertFalse(env.events.any { it.startsWith("launch:") })
    }

    @Test
    fun `iptal ve iade eylemi yalniz konsolda aciksa gorunur`() {
        val body = JSONObject(Fixtures.SUBSCRIBER.replace("\"store\": \"apple\"", "\"store\": \"google\"")).toString()
        val info = JsonParser.parseSubscriberResponse(body).first
        val options = CustomerCenterOptions()
        fun model(c: CustomerCenterConfig?) = CustomerCenterRenderModel.create(info, options, Locale.ENGLISH, "com.acme", config = c)
        val closed = model(null)
        assertFalse(closed.actions.any { it.type == CustomerCenterActionType.CANCEL_SUBSCRIPTION || it.type == CustomerCenterActionType.REQUEST_REFUND })
        assertEquals(CustomerCenterTarget("com.acme.premium.annual", "google"), closed.centerTarget)
        val open = model(config).actions
        assertEquals("Cancel subscription", open.first { it.type == CustomerCenterActionType.CANCEL_SUBSCRIPTION }.label)
        assertEquals(CustomerCenterRenderModel.PLAY_REFUND_URL, open.first { it.type == CustomerCenterActionType.REQUEST_REFUND }.url)
        assertTrue(model(config.copy(refund = null)).actions.none { it.type == CustomerCenterActionType.REQUEST_REFUND })
        assertEquals(
            "mailto:destek@example.com?subject=Support%20request%20%28user_42%29",
            CustomerCenterRenderModel.supportUrl(options, config, "user_42", CustomerCenterStrings.create(Locale.ENGLISH, emptyMap())),
        )
    }

    @Test
    fun `hazir metinler iki dilde de tam`() {
        assertEquals(CustomerCenterStrings.EN.keys, CustomerCenterStrings.TR.keys)
        assertTrue(CustomerCenterStrings.TR.values.all { it.isNotBlank() })
    }
}
