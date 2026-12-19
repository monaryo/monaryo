package com.monaryo.internal

import com.monaryo.FeatureIcon
import com.monaryo.FlowAction
import com.monaryo.FlowButtonStyle
import com.monaryo.FlowComponent
import com.monaryo.FlowDocument
import com.monaryo.FlowOption
import com.monaryo.FlowScreen
import com.monaryo.FlowSkip
import com.monaryo.FlowThen
import com.monaryo.ImageFit
import com.monaryo.MonaryoException
import com.monaryo.MonaryoFlow
import com.monaryo.PaywallFeature
import org.json.JSONException
import org.json.JSONObject

/**
 * `contracts/flow-v1.json` belgesini tip güvenli modellere çevirir.
 *
 * Tanınmayan ya da bozuk bileşen atlanır, tanınmayan eylemi olan düğme çizilmez, seçenek eylemsiz sayılır. İlerleme yolu
 * kalmayan ekrana `flow.skip` metinli bir "sonraki" düğmesi eklenir.
 */
internal object FlowParser {

    private val FLOW_ID = Regex("^[a-z][a-z0-9-]{1,62}$")
    private val HTTPS_URL = Regex("""^https://\S+$""")

    /** Atlama düğmesinin ve eklenen kurtarma düğmesinin metin anahtarı. */
    const val SKIP_KEY: String = "flow.skip"

    fun validateId(flowId: String) {
        if (FLOW_ID.matches(flowId)) return
        throw MonaryoException(
            MonaryoException.VALIDATION_FAILED,
            "Geçersiz akış kimliği: '$flowId'.",
            fields = mapOf("flowId" to "invalid"),
        )
    }

    /** `{ "flow": { "id", "version", "document" } }` gövdesini çözer; çizilemeyen belge `invalid_response` verir. */
    fun parseResponse(body: String): MonaryoFlow = try {
        val flow = JSONObject(body).getJSONObject("flow")
        val document = flow.getJSONObject("document")
        MonaryoFlow(flow.getString("id"), flow.getInt("version"), parseDocument(document), document.toString())
    } catch (e: JSONException) {
        throw JsonParser.invalidResponse(e)
    }

    fun parseDocument(json: JSONObject): FlowDocument {
        val schemaVersion = json.optInt("schemaVersion", -1)
        if (schemaVersion != FlowDocument.SUPPORTED_SCHEMA_VERSION) {
            throw invalid("Akış şema sürümü desteklenmiyor: $schemaVersion.")
        }
        try {
            val defaultLocale = json.getString("defaultLocale")
            val strings = PaywallParser.parseStrings(json.getJSONObject("strings"))
            if (strings[defaultLocale] == null) throw invalid("strings[$defaultLocale] yok.")
            val screenJson = json.getJSONArray("screens").objects()
                .filter { !it.stringOrNull("id").isNullOrEmpty() }
                .distinctBy { it.getString("id") }
            val ids = screenJson.map { it.getString("id") }.toSet()
            val parsed = screenJson.map { parseScreen(it, ids) }
            if (parsed.all { it.components.isEmpty() }) throw invalid("Akışta çizilebilir ekran yok.")
            return FlowDocument(
                schemaVersion = schemaVersion,
                defaultLocale = defaultLocale,
                progressBar = json.optBoolean("progressBar", true),
                backButton = json.optBoolean("backButton", true),
                closeButton = json.optBoolean("closeButton", true),
                strings = strings,
                theme = PaywallParser.parseTheme(json.getJSONObject("theme")),
                screens = parsed.map(::withForwardPath),
            )
        } catch (e: JSONException) {
            throw JsonParser.invalidResponse(e)
        } catch (e: MonaryoException) {
            // Ortak tema çözücüsü paywall koduyla hata verir; akışta tek çözümleme kodu kullanılır.
            throw if (e.code == MonaryoException.INVALID_RESPONSE) e else JsonParser.invalidResponse(e)
        }
    }

    private fun parseScreen(json: JSONObject, screenIds: Set<String>): FlowScreen {
        val id = json.getString("id")
        // Var olmayan ekrana ya da ekranın kendisine giden eylem tanınmayan eylem gibi yok sayılır.
        val action = { value: JSONObject? -> parseAction(value)?.takeUnless { it is FlowAction.GoTo && (it.screenId == id || it.screenId !in screenIds) } }
        return FlowScreen(
            id = id,
            skip = json.optJSONObject("skip")?.let { skip ->
                action(skip.optJSONObject("action"))?.let { FlowSkip(it, skip.stringOrNull("textKey")) }
            },
            components = json.optJSONArray("components").objects().mapNotNull { component ->
                try {
                    parseComponent(component, action)
                } catch (_: JSONException) {
                    // Zorunlu alanı eksik bileşen, tanınmayan bileşen gibi atlanır.
                    null
                }
            },
        )
    }

    private fun parseComponent(json: JSONObject, action: (JSONObject?) -> FlowAction?): FlowComponent? =
        when (json.stringOrNull("type")) {
            "icon" -> FeatureIcon.fromValue(json.stringOrNull("icon"))?.let { FlowComponent.Icon(it) }
            "image" -> json.getString("url").takeIf(HTTPS_URL::matches)?.let { url ->
                FlowComponent.Image(
                    url = url,
                    aspectRatio = json.getDouble("aspectRatio").toFloat().coerceIn(MIN_ASPECT, MAX_ASPECT),
                    fit = if (json.stringOrNull("fit") == ImageFit.CONTAIN.value) ImageFit.CONTAIN else ImageFit.COVER,
                    altKey = json.stringOrNull("altKey"),
                )
            }
            "title" -> FlowComponent.Title(json.getString("textKey"))
            "subtitle" -> FlowComponent.Subtitle(json.getString("textKey"))
            "text" -> FlowComponent.Text(json.getString("textKey"))
            "features" -> FlowComponent.Features(
                json.getJSONArray("items").objects().map { item ->
                    PaywallFeature(
                        icon = FeatureIcon.fromValue(item.stringOrNull("icon")) ?: FeatureIcon.CHECK,
                        titleKey = item.getString("titleKey"),
                        bodyKey = item.stringOrNull("bodyKey"),
                    )
                },
            )
            "spacer" -> FlowComponent.Spacer(json.optInt("size", MIN_SPACER).coerceIn(MIN_SPACER, MAX_SPACER))
            "singleChoice" -> parseChoice(json, multiple = false, action = action)
            "multiChoice" -> parseChoice(json, multiple = true, action = action)
            "button" -> action(json.optJSONObject("action"))?.let { parsed ->
                FlowComponent.Button(
                    textKey = json.getString("textKey"),
                    style = FlowButtonStyle.entries.firstOrNull { it.value == json.stringOrNull("style") } ?: FlowButtonStyle.PRIMARY,
                    action = parsed,
                )
            }
            else -> null
        }

    private fun parseChoice(json: JSONObject, multiple: Boolean, action: (JSONObject?) -> FlowAction?): FlowComponent.Choice? {
        val options = json.getJSONArray("options").objects().map { option ->
            FlowOption(
                id = option.getString("id"),
                textKey = option.getString("textKey"),
                icon = FeatureIcon.fromValue(option.stringOrNull("icon")),
                action = if (multiple) null else action(option.optJSONObject("action")),
            )
        }
        if (options.isEmpty()) return null
        return FlowComponent.Choice(
            id = json.getString("id"),
            multiple = multiple,
            titleKey = json.stringOrNull("titleKey"),
            required = json.optBoolean("required", true),
            attributeKey = json.stringOrNull("attributeKey"),
            options = options,
        )
    }

    private fun parseAction(json: JSONObject?): FlowAction? = when (json?.stringOrNull("type")) {
        "next" -> FlowAction.Next
        "goTo" -> json.stringOrNull("screenId")?.let { FlowAction.GoTo(it) }
        "back" -> FlowAction.Back
        "complete" -> FlowAction.Complete
        "close" -> FlowAction.Close
        "showPaywall" -> json.stringOrNull("placement")?.takeIf { it.isNotBlank() }?.let { FlowAction.ShowPaywall(it, then(json)) }
        "openUrl" -> json.stringOrNull("url")?.takeIf(HTTPS_URL::matches)?.let { FlowAction.OpenUrl(it) }
        "requestNotifications" -> FlowAction.RequestNotifications(then(json))
        else -> null
    }

    private fun then(json: JSONObject): FlowThen =
        FlowThen.entries.firstOrNull { it.value == json.stringOrNull("then") } ?: FlowThen.NEXT

    /** Çıkmaza giren ekrana "sonraki" düğmesi ekler; üstteki kapatma düğmesi ilerleme yolu sayılmaz. */
    private fun withForwardPath(screen: FlowScreen): FlowScreen {
        val hasPath = screen.skip != null || screen.components.any { component ->
            when (component) {
                is FlowComponent.Button -> component.action.movesForward
                // Seçeneklerden biri bile ilerletmiyorsa o yanıtı veren kullanıcı ekranda kalırdı.
                is FlowComponent.Choice -> component.options.all { it.action?.movesForward == true }
                else -> false
            }
        }
        if (hasPath) return screen
        val next = FlowComponent.Button(SKIP_KEY, FlowButtonStyle.PRIMARY, FlowAction.Next)
        return FlowScreen(screen.id, skip = null, components = screen.components + next)
    }

    private val FlowAction.movesForward: Boolean
        get() = when (this) {
            FlowAction.Next, is FlowAction.GoTo, FlowAction.Complete, FlowAction.Close -> true
            is FlowAction.ShowPaywall -> then != FlowThen.STAY
            is FlowAction.RequestNotifications -> then != FlowThen.STAY
            FlowAction.Back, is FlowAction.OpenUrl -> false
        }

    private fun invalid(message: String) = MonaryoException(MonaryoException.INVALID_RESPONSE, message)

    private const val MIN_ASPECT = 0.25f
    private const val MAX_ASPECT = 4f
    private const val MIN_SPACER = 4
    private const val MAX_SPACER = 64
}
