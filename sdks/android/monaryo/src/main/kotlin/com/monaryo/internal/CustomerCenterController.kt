package com.monaryo.internal

import com.monaryo.CustomerInfo
import com.monaryo.MonaryoException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.withTimeoutOrNull

/** Müşteri merkezi akışının SDK ile konuştuğu işlemler; testlerde sahte uygulama verilir. */
internal interface CustomerCenterActions {
    /** Bu satın alımda cihazın uygulayabildiği teklif türleri. */
    fun supportedOfferTypes(target: CustomerCenterTarget): Set<String>

    suspend fun config(target: CustomerCenterTarget, sessionId: String): CustomerCenterConfig

    /** Olayları kalıcı kuyruğa yazar; ağ beklenmez. */
    fun track(events: List<CustomerCenterEventDraft>)

    suspend fun purchase(offer: CustomerCenterConfig.Offer, target: CustomerCenterTarget): CustomerInfo

    suspend fun claimAccess(target: CustomerCenterTarget, offerId: String, sessionId: String): CustomerInfo
}

/**
 * İptal ve iade akışını yürütür. Ayar [timeoutMillis] içinde okunamazsa ya da akış kapalıysa kullanıcı beklemeden mağazaya
 * geçer; akış hiçbir zaman iptali ya da iade isteğini engellemez.
 */
internal class CustomerCenterController(
    private val actions: CustomerCenterActions,
    private val timeoutMillis: Long = CONFIG_TIMEOUT_MILLIS,
    private val newSessionId: () -> String = PaywallEvent::newId,
) {
    /** Kullanıcı eyleminden sonra arayüzün yapması gereken iş. */
    sealed class Outcome {
        /** Akış ekranı sürüyor ya da bir şey yapılması gerekmiyor. */
        data object None : Outcome()
        data class OpenStore(val kind: CustomerCenterFlowKind, val target: CustomerCenterTarget) : Outcome()
        data class OpenUrl(val url: String) : Outcome()
        data object ContactSupport : Outcome()

        /** Teklif uygulandı ya da sonuç beklemede; [messageKey] gösterilir. [info] doluysa liste yenilenir. */
        data class Finished(val messageKey: String, val info: CustomerInfo? = null) : Outcome()

        /** Teklif uygulanamadı; kullanıcı aynı adımda kalır. */
        data class Failed(val messageKey: String, val error: MonaryoException) : Outcome()
    }

    private class Prepared(val target: CustomerCenterTarget, val sessionId: String, val config: CustomerCenterConfig)

    private val _session = MutableStateFlow<CustomerCenterFlowSession?>(null)
    private val _busy = MutableStateFlow(false)
    private val _config = MutableStateFlow<CustomerCenterConfig?>(null)
    private var prepared: Prepared? = null

    /** Açık olan akış; yoksa abonelik listesi gösterilir. */
    val session: StateFlow<CustomerCenterFlowSession?> = _session
    val busy: StateFlow<Boolean> = _busy

    /** Son okunan ayar: hangi eylemlerin görüneceği ve destek adresi. */
    val config: StateFlow<CustomerCenterConfig?> = _config

    /** Ekran açılınca ayarı okur; okunamazsa ekran değişmez. */
    suspend fun prepare(target: CustomerCenterTarget?) {
        prepared = null
        if (target == null) {
            _config.value = null
            return
        }
        val sessionId = newSessionId()
        val config = fetch(target, sessionId) ?: return
        prepared = Prepared(target, sessionId, config)
        _config.value = config
    }

    suspend fun start(kind: CustomerCenterFlowKind, target: CustomerCenterTarget): Outcome {
        if (_busy.value || _session.value != null) return Outcome.None
        val ready = prepared?.takeIf { it.target == target } ?: run {
            val sessionId = newSessionId()
            working { fetch(target, sessionId) }?.let { Prepared(target, sessionId, it) }
        }
        prepared = null
        ready?.let { _config.value = it.config }
        val session = ready?.let {
            CustomerCenterFlowSession.start(kind, target, it.sessionId, it.config, actions.supportedOfferTypes(target))
        } ?: return Outcome.OpenStore(kind, target)
        return advance(session)
    }

    fun answer(reasonId: String, comment: String? = null): Outcome = move { it.answer(reasonId, comment) }

    /** Anketi ya da teklifi geçip mağazaya gider. */
    fun skip(): Outcome = move { it.skip() }

    /** Akışı kapatır; abonelik listesine dönülür. */
    fun close() {
        if (!_busy.value) _session.value = null
    }

    /** Gösterilen teklifi uygular. */
    suspend fun accept(): Outcome {
        val current = _session.value ?: return Outcome.None
        val offer = (current.step as? CustomerCenterFlowSession.Step.Offer)?.offer
        if (_busy.value || offer == null) return Outcome.None
        val session = current.accept()
        _session.value = session
        actions.track(session.events)
        when (offer.type) {
            "pause" -> return closing(Outcome.OpenUrl(offer.url.orEmpty()))
            "support" -> return closing(Outcome.ContactSupport)
        }
        return try {
            if (offer.type == "promotional_access") {
                val info = working { actions.claimAccess(session.target, offer.id, session.sessionId) }
                closing(Outcome.Finished("flow.access.granted", info))
            } else {
                val info = working { actions.purchase(offer, session.target) }
                closing(Outcome.Finished(if (offer.type == "switch_plan") "flow.plan.changed" else "flow.offer.applied", info))
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: MonaryoException.PurchaseCancelled) {
            Outcome.None
        } catch (e: MonaryoException.PurchasePending) {
            closing(Outcome.Finished("flow.offer.pending"))
        } catch (e: MonaryoException) {
            Outcome.Failed("flow.offer.failed", e)
        }
    }

    private fun move(transition: (CustomerCenterFlowSession) -> CustomerCenterFlowSession): Outcome {
        val current = _session.value
        return if (_busy.value || current == null) Outcome.None else advance(transition(current))
    }

    private fun advance(session: CustomerCenterFlowSession): Outcome {
        actions.track(session.events)
        if (session.step != CustomerCenterFlowSession.Step.Store) {
            _session.value = session
            return Outcome.None
        }
        return closing(Outcome.OpenStore(session.kind, session.target))
    }

    private fun closing(outcome: Outcome): Outcome {
        _session.value = null
        return outcome
    }

    private suspend fun <T> working(block: suspend () -> T): T {
        _busy.value = true
        return try {
            block()
        } finally {
            _busy.value = false
        }
    }

    private suspend fun fetch(target: CustomerCenterTarget, sessionId: String): CustomerCenterConfig? = try {
        withTimeoutOrNull(timeoutMillis) { actions.config(target, sessionId) }
    } catch (e: CancellationException) {
        throw e
    } catch (_: MonaryoException) {
        // Akış ayarı isteğe bağlıdır; hata kullanıcının mağazaya geçmesini geciktirmemeli.
        null
    }

    companion object {
        const val CONFIG_TIMEOUT_MILLIS: Long = 3_000
    }
}
