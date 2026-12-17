package com.monaryo.internal

import com.monaryo.FlowAction
import com.monaryo.FlowComponent
import com.monaryo.FlowOption
import com.monaryo.FlowResult
import com.monaryo.FlowScreen
import com.monaryo.FlowStatus
import com.monaryo.FlowThen
import com.monaryo.MonaryoFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import org.json.JSONArray
import org.json.JSONObject

/** Akış olay türleri (sözleşme 3.13.2). */
internal enum class FlowEventType(val value: String) {
    VIEWED("flow_viewed"),
    SCREEN_VIEWED("flow_screen_viewed"),
    ANSWER("flow_answer"),
    COMPLETED("flow_completed"),
    DISMISSED("flow_dismissed"),
}

/** `POST /sdk/v1/events` gövdesindeki akış olayı. */
internal data class FlowEvent(
    override val id: String,
    val type: FlowEventType,
    val appUserId: String,
    override val occurredAtMillis: Long,
    val flowId: String,
    val flowVersion: Int,
    val sessionId: String,
    val sequence: Int,
    val screenId: String? = null,
    val questionId: String? = null,
    val optionIds: List<String>? = null,
    val locale: String? = null,
) : QueuedEvent {
    override fun toJson(): JSONObject = JSONObject().apply {
        put("id", id)
        put("type", type.value)
        put("appUserId", appUserId)
        put("occurredAt", Iso8601.format(occurredAtMillis))
        put("flowId", flowId)
        put("flowVersion", flowVersion)
        put("sessionId", sessionId)
        put("sequence", sequence)
        screenId?.let { put("screenId", it) }
        questionId?.let { put("questionId", it) }
        optionIds?.let { put("optionIds", JSONArray(it)) }
        locale?.let { put("locale", it) }
    }

    companion object {
        fun fromJson(json: JSONObject): FlowEvent? {
            val typeName = json.stringOrNull("type")
            val type = FlowEventType.entries.firstOrNull { it.value == typeName } ?: return null
            return FlowEvent(
                id = json.stringOrNull("id") ?: return null,
                type = type,
                appUserId = json.stringOrNull("appUserId") ?: return null,
                occurredAtMillis = json.stringOrNull("occurredAt")?.let(Iso8601::parse)?.time ?: return null,
                flowId = json.stringOrNull("flowId") ?: return null,
                flowVersion = json.optInt("flowVersion"),
                sessionId = json.stringOrNull("sessionId") ?: return null,
                sequence = json.optInt("sequence"),
                screenId = json.stringOrNull("screenId"),
                questionId = json.stringOrNull("questionId"),
                optionIds = json.optJSONArray("optionIds")?.let { ids -> (0 until ids.length()).map { ids.getString(it) } },
                locale = json.stringOrNull("locale"),
            )
        }
    }
}

/** Oturumun ürettiği olay; kimlik, kullanıcı ve zaman kuyruğa yazılırken eklenir. */
internal data class FlowStep(
    val type: FlowEventType,
    val sequence: Int,
    val screenId: String? = null,
    val questionId: String? = null,
    val optionIds: List<String>? = null,
)

/** Arayüzün yapması gereken iş. [ShowPaywall] ve [RequestNotifications] bitince [FlowSession.resume] çağrılır. */
internal sealed interface FlowEffect {
    data class OpenUrl(val url: String) : FlowEffect
    data class ShowPaywall(val placement: String, val token: Int) : FlowEffect
    data class RequestNotifications(val token: Int) : FlowEffect
}

/** Çizilen durum. */
internal data class FlowState(
    val screenIndex: Int = 0,
    /** Her ekran geçişinde artar; eski ekrandan geç gelen dokunuşlar bununla ayıklanır. */
    val visit: Int = 0,
    val canGoBack: Boolean = false,
    /** Soru kimliği → belge sırasıyla seçili seçenekler. */
    val selections: Map<String, List<String>> = emptyMap(),
    /** Paywall ya da izin sonucu bekleniyor; dokunuşlar yok sayılır. */
    val busy: Boolean = false,
    val result: FlowResult? = null,
)

/**
 * Akışın arayüzden bağımsız tek gösterimi: geçmiş, seçimler, zorunlu soru denetimi, eylemler ve olaylar.
 * İşlevler her iş parçacığından çağrılabilir.
 */
internal class FlowSession(
    val flow: MonaryoFlow,
    val id: String,
    private val onStep: (FlowStep) -> Unit,
) {
    private class Pending(val token: Int, val then: FlowThen)

    private val lock = Any()
    private val screens = flow.document.screens
    private val history = ArrayDeque<Int>()
    private val sentAnswers = LinkedHashMap<String, List<String>>()
    private var started = false
    private var sequence = 0
    private var lastToken = 0
    private var pending: Pending? = null
    private var resultTaken = false

    private val _state = MutableStateFlow(FlowState())
    val state: StateFlow<FlowState> = _state.asStateFlow()

    fun screen(state: FlowState = _state.value): FlowScreen = screens[state.screenIndex]

    /**
     * Akış ekrana geldiğinde çağrılır; ilk çağrı açılış olaylarını üretir. Ekran yeniden kurulduysa (döndürme) bekleyen
     * izin yanıtı kaybolmuş olabilir: dokunuşlar yeniden açılır, yanıt yine de gelirse uygulanır.
     */
    fun attach(): Unit = synchronized(lock) {
        if (!started) {
            started = true
            emit(FlowEventType.VIEWED)
            emit(FlowEventType.SCREEN_VIEWED, screen().id)
        } else if (_state.value.result == null) {
            _state.value = _state.value.copy(busy = false)
        }
    }

    /** Ekrandaki zorunlu soruların hepsi yanıtlandı mı. */
    fun canAdvance(state: FlowState = _state.value): Boolean =
        screen(state).components.all { it !is FlowComponent.Choice || !it.required || !state.selections[it.id].isNullOrEmpty() }

    /** Düğmenin basılabilir olup olmadığı. */
    fun isEnabled(action: FlowAction, state: FlowState = _state.value): Boolean =
        !state.busy && state.result == null && (!action.needsAnswers || canAdvance(state))

    /** Seçeneği işaretler (çoklu seçimde açar/kapatır); seçeneğin eylemi varsa hemen çalıştırır. */
    fun select(question: FlowComponent.Choice, option: FlowOption, visit: Int = _state.value.visit): FlowEffect? =
        synchronized(lock) {
            val current = _state.value
            if (!accepts(visit)) return null
            val selected = current.selections[question.id].orEmpty()
            val next = when {
                !question.multiple -> listOf(option.id)
                else -> question.options.map { it.id }.filter { (it in selected) != (it == option.id) }
            }
            _state.value = current.copy(selections = current.selections + (question.id to next))
            option.action?.let { perform(it, visit) }
        }

    /** Düğmenin ya da seçeneğin eylemi. */
    fun perform(action: FlowAction, visit: Int = _state.value.visit): FlowEffect? = synchronized(lock) {
        if (!accepts(visit) || !isEnabled(action)) return null
        when (action) {
            FlowAction.Next -> advance(FlowThen.NEXT)
            FlowAction.Complete -> advance(FlowThen.COMPLETE)
            is FlowAction.GoTo -> {
                sendAnswers()
                goTo(action.screenId)
            }
            FlowAction.Back -> back()
            FlowAction.Close -> finish(FlowStatus.DISMISSED)
            is FlowAction.OpenUrl -> return FlowEffect.OpenUrl(action.url)
            is FlowAction.ShowPaywall -> return FlowEffect.ShowPaywall(action.placement, suspendFor(action.then))
            is FlowAction.RequestNotifications -> return FlowEffect.RequestNotifications(suspendFor(action.then))
        }
        null
    }

    /** Üstteki atlama düğmesi: yanıt göndermez, zorunlu soruyu beklemez. */
    fun skip(visit: Int = _state.value.visit): Unit = synchronized(lock) {
        val action = screen().skip?.action
        if (action == null || !accepts(visit)) return
        when (action) {
            is FlowAction.GoTo -> goTo(action.screenId)
            FlowAction.Complete -> finish(FlowStatus.COMPLETED)
            FlowAction.Close -> finish(FlowStatus.DISMISSED)
            else -> moveNext()
        }
    }

    /** Üstteki geri düğmesi. */
    fun goBack(): Unit = synchronized(lock) {
        if (accepts(_state.value.visit)) back()
    }

    /** Üstteki kapatma düğmesi; yanıtı hiç gelmeyen izin isteğinde kullanıcı kilitlenmesin diye beklerken de çalışır. */
    fun close(): Unit = synchronized(lock) {
        if (started) finish(FlowStatus.DISMISSED)
    }

    /** Sistem geri tuşu: izin veriliyorsa önceki ekran, yoksa kapatma; ikisi de yoksa etkisiz. */
    fun systemBack(): Unit = synchronized(lock) {
        val document = flow.document
        when {
            _state.value.busy -> Unit
            document.backButton && history.isNotEmpty() -> goBack()
            document.closeButton -> close()
        }
    }

    /** Paywall kapandığında ya da izin sonuçlandığında çağrılır; aynı [token] ikinci kez gelirse yok sayılır. */
    fun resume(token: Int): Unit = synchronized(lock) {
        val waiting = pending?.takeIf { it.token == token } ?: return
        pending = null
        _state.value = _state.value.copy(busy = false)
        if (_state.value.result == null) advance(waiting.then)
    }

    /** Akış dışarıdan kapatıldığında (etkinlik kapandı, bileşen kaldırıldı) sonucu verir; sürüyorsa kapatılmış sayılır. */
    fun end(): FlowResult = synchronized(lock) {
        finish(FlowStatus.DISMISSED)
        _state.value.result!!
    }

    /** Sonucu yalnız bir kez verir; ekran yeniden kurulsa da geri çağrı yinelenmez. */
    fun takeResult(): FlowResult? = synchronized(lock) {
        _state.value.result?.takeUnless { resultTaken }?.also { resultTaken = true }
    }

    private val FlowAction.needsAnswers: Boolean
        get() = this !is FlowAction.Back && this !is FlowAction.Close && this !is FlowAction.OpenUrl

    private fun accepts(visit: Int): Boolean {
        val current = _state.value
        return started && !current.busy && current.result == null && visit == current.visit
    }

    private fun suspendFor(then: FlowThen): Int {
        lastToken++
        pending = Pending(lastToken, then)
        _state.value = _state.value.copy(busy = true)
        return lastToken
    }

    private fun advance(then: FlowThen) {
        if (then == FlowThen.STAY) return
        sendAnswers()
        if (then == FlowThen.COMPLETE) finish(FlowStatus.COMPLETED) else moveNext()
    }

    private fun moveNext() {
        val next = _state.value.screenIndex + 1
        if (next < screens.size) show(next, remember = true) else finish(FlowStatus.COMPLETED)
    }

    private fun goTo(screenId: String) {
        val index = screens.indexOfFirst { it.id == screenId }
        if (index >= 0) show(index, remember = true)
    }

    private fun back() {
        history.removeLastOrNull()?.let { show(it, remember = false) }
    }

    private fun show(index: Int, remember: Boolean) {
        val current = _state.value
        if (remember) history.addLast(current.screenIndex)
        pending = null
        _state.value = current.copy(screenIndex = index, visit = current.visit + 1, canGoBack = history.isNotEmpty(), busy = false)
        emit(FlowEventType.SCREEN_VIEWED, screens[index].id)
    }

    /** Ekrandaki yanıtlardan yeni ya da değişmiş olanları bildirir; önceden gönderilip temizlenen yanıt boş liste gider. */
    private fun sendAnswers() {
        val state = _state.value
        val screen = screen(state)
        for (question in screen.components.filterIsInstance<FlowComponent.Choice>()) {
            val answer = state.selections[question.id].orEmpty()
            if (answer == sentAnswers[question.id].orEmpty()) continue
            sentAnswers[question.id] = answer
            emit(FlowEventType.ANSWER, screen.id, question.id, answer)
        }
    }

    private fun finish(status: FlowStatus) {
        val current = _state.value
        if (current.result != null) return
        pending = null
        val screenId = screen(current).id
        val result = FlowResult(status, sentAnswers.filterValues { it.isNotEmpty() }, screenId)
        _state.value = current.copy(busy = false, result = result)
        // Hiç görünmemiş akış için kapanış olayı üretilmez.
        if (started) emit(if (status == FlowStatus.COMPLETED) FlowEventType.COMPLETED else FlowEventType.DISMISSED, screenId)
    }

    private fun emit(type: FlowEventType, screenId: String? = null, questionId: String? = null, optionIds: List<String>? = null) {
        onStep(FlowStep(type, sequence++, screenId, questionId, optionIds))
    }
}

/**
 * Compose `Flow` bileşeninin süren oturumları. Etkinlik yeniden kurulurken (döndürme) oturum burada kalır; süreç
 * kapanırsa akış baştan başlar.
 */
internal object FlowSessions {
    private val sessions = java.util.concurrent.ConcurrentHashMap<String, FlowSession>()

    fun obtain(id: String?, create: () -> FlowSession): FlowSession =
        id?.let { sessions[it] } ?: create().also { sessions[it.id] = it }

    /** Bileşen kalıcı olarak kaldırıldı: süren oturum kapatılmış sayılır. */
    fun release(session: FlowSession) {
        sessions.remove(session.id)
        session.end()
    }
}
