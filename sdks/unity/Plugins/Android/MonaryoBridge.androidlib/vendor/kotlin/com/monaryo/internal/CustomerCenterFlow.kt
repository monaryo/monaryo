package com.monaryo.internal

import org.json.JSONObject

/**
 * Konsoldaki iptal ve iade akışı ayarının bu aboneye göre çözülmüş hâli (`GET /sdk/v1/customer-center`, sözleşme 3.14.1).
 * Metin alanı `null` ise SDK'nın hazır metni gösterilir.
 */
internal data class CustomerCenterConfig(
    val cancel: Flow?,
    val refund: Flow?,
    val offers: List<Offer>,
    val supportEmail: String?,
    val supportUrl: String?,
) {
    data class Reason(val id: String, val title: String?, val freeText: Boolean, val offerId: String?)

    data class Flow(val survey: Boolean, val title: String?, val reasons: List<Reason>, val defaultOfferId: String?)

    data class Offer(
        val id: String,
        val type: String,
        val title: String? = null,
        val message: String? = null,
        val buttonTitle: String? = null,
        val productId: String? = null,
        val offerIdentifier: String? = null,
        val url: String? = null,
    ) {
        /** Uygulamak için gereken alanı eksik teklif gösterilmez. */
        val isUsable: Boolean
            get() = when (type) {
                "google_offer" -> !productId.isNullOrEmpty() && !offerIdentifier.isNullOrEmpty()
                "switch_plan" -> !productId.isNullOrEmpty()
                "pause" -> url?.startsWith("https://") == true
                "message" -> !message.isNullOrEmpty()
                else -> true
            }
    }

    companion object {
        /** Tanınmayan alanlar yok sayılır; kimliği olmayan kayıt atlanır. */
        fun parse(body: String): CustomerCenterConfig {
            val root = JSONObject(body)
            val support = root.optJSONObject("support")
            return CustomerCenterConfig(
                cancel = root.optJSONObject("cancel")?.let(::flow),
                refund = root.optJSONObject("refund")?.let(::flow),
                offers = root.optJSONArray("offers").objects().mapNotNull(::offer),
                supportEmail = support?.stringOrNull("email"),
                supportUrl = support?.stringOrNull("url"),
            )
        }

        private fun flow(json: JSONObject) = Flow(
            survey = json.optBoolean("survey"),
            title = json.stringOrNull("title"),
            reasons = json.optJSONArray("reasons").objects().mapNotNull { reason ->
                Reason(
                    id = reason.stringOrNull("id") ?: return@mapNotNull null,
                    title = reason.stringOrNull("title"),
                    freeText = reason.optBoolean("freeText"),
                    offerId = reason.stringOrNull("offerId"),
                )
            },
            defaultOfferId = json.stringOrNull("defaultOfferId"),
        )

        private fun offer(json: JSONObject): Offer? {
            return Offer(
                id = json.stringOrNull("id") ?: return null,
                type = json.stringOrNull("type") ?: return null,
                title = json.stringOrNull("title"),
                message = json.stringOrNull("message"),
                buttonTitle = json.stringOrNull("buttonTitle"),
                productId = json.stringOrNull("productId"),
                offerIdentifier = json.stringOrNull("offerIdentifier"),
                url = json.stringOrNull("url"),
            )
        }
    }
}

/** Akışın amacı: abonelik iptali ya da iade isteği. */
internal enum class CustomerCenterFlowKind(val value: String) { CANCEL("cancel"), REFUND("refund") }

/** Kullanıcının üzerinde akışı başlattığı satın alım; [store] sunucudaki mağaza adıdır. */
internal data class CustomerCenterTarget(val productId: String, val store: String)

/** Müşteri merkezi olayı (sözleşme 3.14.3); kimlik, zaman ve kullanıcı kuyruğa yazılırken eklenir. */
internal data class CustomerCenterEventDraft(
    val type: String,
    val sessionId: String,
    val store: String,
    val productId: String,
    val reasonId: String? = null,
    val comment: String? = null,
    val offerId: String? = null,
)

/** `POST /sdk/v1/events` gövdesindeki müşteri merkezi olayı. */
internal data class CustomerCenterEvent(
    override val id: String,
    val appUserId: String,
    override val occurredAtMillis: Long,
    val draft: CustomerCenterEventDraft,
    val locale: String? = null,
) : QueuedEvent {
    override fun toJson(): JSONObject = JSONObject().apply {
        put("id", id)
        put("type", draft.type)
        put("appUserId", appUserId)
        put("occurredAt", Iso8601.format(occurredAtMillis))
        put("sessionId", draft.sessionId)
        put("store", draft.store)
        put("productId", draft.productId)
        draft.reasonId?.let { put("reasonId", it) }
        draft.comment?.let { put("comment", it) }
        draft.offerId?.let { put("offerId", it) }
        locale?.let { put("locale", it) }
    }

    companion object {
        private val NAMES = listOf("flow_started", "survey_answered", "offer_shown", "offer_accepted", "offer_declined", "flow_continued")
        private val TYPES = CustomerCenterFlowKind.entries.flatMap { kind -> NAMES.map { "${kind.value}_$it" } }.toSet()

        fun fromJson(json: JSONObject): CustomerCenterEvent? {
            return CustomerCenterEvent(
                id = json.stringOrNull("id") ?: return null,
                appUserId = json.stringOrNull("appUserId") ?: return null,
                occurredAtMillis = json.stringOrNull("occurredAt")?.let(Iso8601::parse)?.time ?: return null,
                draft = CustomerCenterEventDraft(
                    type = json.stringOrNull("type")?.takeIf { it in TYPES } ?: return null,
                    sessionId = json.stringOrNull("sessionId") ?: return null,
                    store = json.stringOrNull("store") ?: return null,
                    productId = json.stringOrNull("productId") ?: return null,
                    reasonId = json.stringOrNull("reasonId"),
                    comment = json.stringOrNull("comment"),
                    offerId = json.stringOrNull("offerId"),
                ),
                locale = json.stringOrNull("locale"),
            )
        }
    }
}

/**
 * İptal ve iade akışının arayüzden bağımsız, değişmez durumu. Her adımda [skip] ile doğrudan mağazaya geçilebilir;
 * engelleyen bir adım yoktur. Her geçiş yalnız kendi olaylarını taşıyan yeni bir durum döndürür.
 */
@ConsistentCopyVisibility
internal data class CustomerCenterFlowSession private constructor(
    val kind: CustomerCenterFlowKind,
    val target: CustomerCenterTarget,
    val sessionId: String,
    val flow: CustomerCenterConfig.Flow,
    private val offers: List<CustomerCenterConfig.Offer>,
    val step: Step = Step.Store,
    private val reasonId: String? = null,
    private val accepted: Boolean = false,
    /** Son geçişin olayları. */
    val events: List<CustomerCenterEventDraft> = emptyList(),
) {
    sealed class Step {
        data object Survey : Step()
        data class Offer(val offer: CustomerCenterConfig.Offer) : Step()

        /** Mağazanın ekranı açılmalı. */
        data object Store : Step()
    }

    /** Nedeni (ve isteğe bağlı açıklamayı) kaydeder; nedene bağlı teklif varsa gösterir, yoksa mağazaya geçer. */
    fun answer(reasonId: String, comment: String? = null): CustomerCenterFlowSession {
        val reason = flow.reasons.firstOrNull { it.id == reasonId }
        if (step != Step.Survey || reason == null) return copy(events = emptyList())
        val text = if (reason.freeText) limitComment(comment.orEmpty()) else null
        return copy(reasonId = reasonId, events = emptyList())
            .record("survey_answered", comment = text)
            .showOffer(reason.offerId)
    }

    /** Teklifi ya da anketi geçip mağazaya gider. */
    fun skip(): CustomerCenterFlowSession {
        val offer = (step as? Step.Offer)?.offer
        val base = copy(events = emptyList())
        // Kabul edip mağaza ekranında vazgeçen kullanıcı için ikinci bir yanıt yazılmaz.
        return (if (offer != null && !accepted) base.record("offer_declined", offerId = offer.id) else base).goToStore()
    }

    /** Kullanıcı gösterilen teklifi kullanmak istedi. Satın alma sonucu mağaza işlemiyle sunucuda doğrulanır. */
    fun accept(): CustomerCenterFlowSession {
        val base = copy(events = emptyList())
        val offer = (step as? Step.Offer)?.offer
        return if (offer == null || accepted) base else base.copy(accepted = true).record("offer_accepted", offerId = offer.id)
    }

    private fun showOffer(id: String?): CustomerCenterFlowSession {
        val offer = offers.firstOrNull { it.id == id } ?: return goToStore()
        return copy(step = Step.Offer(offer)).record("offer_shown", offerId = offer.id)
    }

    private fun goToStore() = copy(step = Step.Store).record("flow_continued")

    private fun record(name: String, comment: String? = null, offerId: String? = null) = copy(
        events = events + CustomerCenterEventDraft(
            type = "${kind.value}_$name",
            sessionId = sessionId,
            store = target.store,
            productId = target.productId,
            reasonId = reasonId,
            comment = comment,
            offerId = offerId,
        ),
    )

    companion object {
        const val MAX_COMMENT_LENGTH = 500

        /**
         * @param supportedOfferTypes Bu cihazda uygulanabilen teklif türleri; ötekiler gösterilmeden atlanır.
         * @return Akış konsolda kapalıysa `null`.
         */
        fun start(
            kind: CustomerCenterFlowKind,
            target: CustomerCenterTarget,
            sessionId: String,
            config: CustomerCenterConfig,
            supportedOfferTypes: Set<String>,
        ): CustomerCenterFlowSession? {
            val flow = (if (kind == CustomerCenterFlowKind.CANCEL) config.cancel else config.refund) ?: return null
            val offers = config.offers.filter { it.type in supportedOfferTypes && it.isUsable }
            val session = CustomerCenterFlowSession(kind, target, sessionId, flow, offers).record("flow_started")
            return if (flow.survey && flow.reasons.isNotEmpty()) {
                session.copy(step = Step.Survey)
            } else {
                session.showOffer(flow.defaultOfferId)
            }
        }

        /** Sunucu sınırı Unicode kod noktasıyla sayılır. */
        private fun limitComment(value: String): String? {
            val text = value.trim()
            val end = if (text.codePointCount(0, text.length) > MAX_COMMENT_LENGTH) text.offsetByCodePoints(0, MAX_COMMENT_LENGTH) else text.length
            return text.substring(0, end).takeIf { it.isNotEmpty() }
        }
    }
}
