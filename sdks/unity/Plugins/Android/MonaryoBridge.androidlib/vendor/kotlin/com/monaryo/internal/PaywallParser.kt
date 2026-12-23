package com.monaryo.internal

import com.monaryo.CountdownEnd
import com.monaryo.CountdownSchedule
import com.monaryo.FeatureIcon
import com.monaryo.ImageFit
import com.monaryo.MonaryoException
import com.monaryo.OfferingPaywall
import com.monaryo.PackagesStyle
import com.monaryo.PaywallCarouselPage
import com.monaryo.PaywallComponent
import com.monaryo.PaywallCondition
import com.monaryo.PaywallDocument
import com.monaryo.PaywallExitOfferFrequency
import com.monaryo.PaywallExitSurvey
import com.monaryo.PaywallFeature
import com.monaryo.PaywallPalette
import com.monaryo.PaywallSurveyOption
import com.monaryo.PaywallTab
import com.monaryo.PaywallTheme
import com.monaryo.PaywallVisibility
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

/**
 * `contracts/paywall-v1.json` belgesini tip güvenli modellere çevirir.
 *
 * Sunucu belgeyi zaten doğrular; istemci yine de zorunlu alanları denetler ve çizimi güvensiz kılacak
 * bir eksiklikte [MonaryoException.INVALID_PAYWALL] üretir. Bilinmeyen bileşen tipleri ve 1.4.0 ile gelen bileşenlerin
 * bozuk olanları atlanır; paywall'un geri kalanı çizilir.
 */
internal object PaywallParser {

    private val ITEM_ID = Regex("^[a-z][a-z0-9_-]{0,31}$")
    private val UTC_INSTANT = Regex("""^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$""")
    private val HEX_COLOR = Regex("^#([0-9A-Fa-f]{6})([0-9A-Fa-f]{2})?$")

    /**
     * Teklifteki `paywall` nesnesini çözer. Belge hatası teklif çözümünü bozmaz, [OfferingPaywall.documentError]
     * olur; kimliği olmayan bozuk bir paywall nesnesi yok sayılır (`null`).
     */
    fun parsePaywall(json: JSONObject, logger: Logger? = null): OfferingPaywall? {
        val id = json.stringOrNull("id")
        if (id.isNullOrEmpty()) {
            logger?.warn("Kimliği olmayan paywall nesnesi yok sayıldı.")
            return null
        }
        val version = json.optInt("version", 0)
        val documentJson = json.optJSONObject("document")
        var document: PaywallDocument? = null
        var error: MonaryoException? = null
        if (documentJson == null) {
            error = invalid("paywall.document yok.")
        } else {
            try {
                document = parseDocument(documentJson)
            } catch (e: MonaryoException) {
                logger?.warn("Paywall belgesi çizilemez: $id v$version (${e.code}).", e)
                error = e
            }
        }
        return OfferingPaywall(
            id = id,
            version = version,
            experimentId = json.stringOrNull("experimentId"),
            variant = json.stringOrNull("variant"),
            placement = json.stringOrNull("placement"),
            document = document,
            documentError = error,
        )
    }

    /**
     * Belgeyi çözer.
     *
     * @throws MonaryoException.UnsupportedPaywallSchema `schemaVersion` desteklenenden büyükse.
     * @throws MonaryoException [MonaryoException.INVALID_PAYWALL] zorunlu alan eksik ya da bozuksa.
     */
    fun parseDocument(json: JSONObject): PaywallDocument {
        val schemaVersion = json.optInt("schemaVersion", -1)
        if (schemaVersion > PaywallDocument.SUPPORTED_SCHEMA_VERSION) {
            throw MonaryoException.UnsupportedPaywallSchema(schemaVersion)
        }
        if (schemaVersion < 1) throw invalid("schemaVersion geçersiz.")
        try {
            val defaultLocale = json.getString("defaultLocale")
            val strings = parseStrings(json.getJSONObject("strings"))
            if (strings[defaultLocale] == null) throw invalid("strings[$defaultLocale] yok.")
            val theme = parseTheme(json.getJSONObject("theme"))
            val components = json.getJSONArray("components").objects().mapNotNull(::parseComponent)
            if (components.count { it is PaywallComponent.Packages } != 1) throw invalid("Tek bir packages bileşeni gerekli.")
            if (components.count { it is PaywallComponent.Cta } != 1) throw invalid("Tek bir cta bileşeni gerekli.")
            if (components.count { it is PaywallComponent.Legal } != 1) throw invalid("Tek bir legal bileşeni gerekli.")
            return PaywallDocument(
                schemaVersion = schemaVersion,
                defaultLocale = defaultLocale,
                closeButton = json.optBoolean("closeButton", true),
                strings = strings,
                theme = theme,
                components = components,
                variables = parseVariables(json.optJSONObject("variables")),
                exitSurvey = parseExitSurvey(json.optJSONObject("exitSurvey")),
            )
        } catch (e: JSONException) {
            throw MonaryoException(MonaryoException.INVALID_PAYWALL, "Paywall belgesi çözülemedi.", cause = e)
        }
    }

    /** Metin tablosu; akış belgesi de aynı biçimi kullanır. */
    fun parseStrings(json: JSONObject): Map<String, Map<String, String>> {
        val result = LinkedHashMap<String, Map<String, String>>()
        val locales = json.keys()
        while (locales.hasNext()) {
            val locale = locales.next()
            val table = json.optJSONObject(locale) ?: continue
            val values = LinkedHashMap<String, String>()
            val keys = table.keys()
            while (keys.hasNext()) {
                val key = keys.next()
                table.stringOrNull(key)?.let { values[key] = it }
            }
            result[locale] = values
        }
        return result
    }

    /** Renk paletleri; akış belgesi de aynı biçimi kullanır. */
    fun parseTheme(json: JSONObject): PaywallTheme = PaywallTheme(
        light = parsePalette(json.getJSONObject("light")),
        dark = parsePalette(json.getJSONObject("dark")),
        cornerRadius = json.optInt("cornerRadius", DEFAULT_CORNER_RADIUS).coerceIn(0, MAX_CORNER_RADIUS),
    )

    private fun parsePalette(json: JSONObject): PaywallPalette = PaywallPalette(
        background = color(json, "background"),
        surface = color(json, "surface"),
        text = color(json, "text"),
        secondaryText = color(json, "secondaryText"),
        accent = color(json, "accent"),
        onAccent = color(json, "onAccent"),
        border = color(json, "border"),
    )

    private fun color(json: JSONObject, key: String): Long =
        parseHexColor(json.getString(key)) ?: throw invalid("Geçersiz renk: $key")

    /** `#RRGGBB` ya da `#RRGGBBAA` değerini ARGB'ye çevirir. */
    fun parseHexColor(value: String): Long? {
        val m = HEX_COLOR.matchEntire(value.trim()) ?: return null
        val rgb = m.groupValues[1].toLong(16)
        val alpha = m.groupValues[2].takeIf { it.isNotEmpty() }?.toLong(16) ?: 0xFFL
        return (alpha shl 24) or rgb
    }

    private fun parseVariables(json: JSONObject?): Map<String, String> {
        if (json == null) return emptyMap()
        val result = LinkedHashMap<String, String>()
        for (name in json.keys()) {
            val key = json.optJSONObject(name)?.stringOrNull("defaultKey") ?: continue
            if (PaywallVariables.isValidName(name)) result[name] = key
        }
        return result
    }

    /**
     * Çıkış anketi. Bozuk anket paywall'u bozmaz, yalnız sorulmaz (`null`): tanınmayan sıklık, eksik soru, geçersiz ya da
     * yinelenen seçenek kimliği, 2'den az seçenek. 6'dan fazla seçenekte ilk 6'sı alınır; `sampleRate` 1–100 aralığına çekilir.
     */
    private fun parseExitSurvey(json: JSONObject?): PaywallExitSurvey? {
        if (json == null) return null
        val questionKey = json.stringOrNull("questionKey")?.takeIf { it.isNotEmpty() } ?: return null
        val options = json.optJSONArray("options").objects().map { o ->
            val id = o.stringOrNull("id")?.takeIf(PaywallExitSurvey::isValidOptionId) ?: return null
            PaywallSurveyOption(id, o.stringOrNull("labelKey")?.takeIf { it.isNotEmpty() } ?: return null)
        }.take(MAX_SURVEY_OPTIONS)
        if (options.size < MIN_SURVEY_OPTIONS || options.map { it.id }.toSet().size != options.size) return null
        val frequencyNode = json.opt("frequency")
        val frequency = when {
            frequencyNode == null || frequencyNode == JSONObject.NULL -> null
            frequencyNode !is JSONObject -> return null
            else -> parseFrequency(frequencyNode) ?: return null
        }
        return PaywallExitSurvey(
            questionKey = questionKey,
            options = options,
            sampleRate = json.optInt("sampleRate", MAX_SAMPLE_RATE).coerceIn(1, MAX_SAMPLE_RATE),
            frequency = frequency,
        )
    }

    /** Çıkış teklifi ve anket sıklığı: `session` ya da `days` (en az 1 gün); tanınmayan değer `null`. */
    private fun parseFrequency(json: JSONObject): PaywallExitOfferFrequency? = when (json.stringOrNull("type")) {
        "session" -> PaywallExitOfferFrequency.Session
        "days" -> json.optInt("days", 0).takeIf { it >= 1 }?.let { PaywallExitOfferFrequency.Days(it) }
        else -> null
    }

    /**
     * Çıkış teklifinin ham biçimi; öteki tekliflere [PaywallOfferingLinker] bağlar. Tanınmayan sıklıkta sınır bilinemeyeceğinden
     * ve ayrı belge çözülemezse ikinci ekran hiç gösterilmez (`null`).
     */
    fun parseExitOffer(paywallJson: JSONObject, logger: Logger? = null): RawExitOffer? {
        val json = paywallJson.optJSONObject("exitOffer") ?: return null
        val frequency = json.optJSONObject("frequency") ?: return null
        val paywallNode = json.optJSONObject("paywall")
        val separate = paywallNode?.let { parsePaywall(it, logger) }
        if (paywallNode != null && separate?.document == null) return null
        return RawExitOffer(
            offeringId = json.stringOrNull("offeringId") ?: return null,
            frequency = parseFrequency(frequency) ?: return null,
            paywall = separate,
        )
    }

    private fun parseVisibility(json: JSONObject): PaywallVisibility? {
        val node = json.opt("visibleWhen")
        if (node == null || node == JSONObject.NULL) return null
        val visibility = node as? JSONObject
        val conditions = visibility?.optJSONArray("conditions").objects().map { c ->
            PaywallCondition(
                field = c.stringOrNull("field").orEmpty(),
                operator = c.stringOrNull("operator").orEmpty(),
                values = c.optJSONArray("values")?.strings().orEmpty(),
                name = c.stringOrNull("name"),
            )
        }
        // Çözülemeyen koşul sağlanmamış sayılır: "biri yeter" kuralı boş listede hiçbir zaman sağlanmaz.
        return PaywallVisibility(
            matchesAny = conditions.isEmpty() || visibility?.stringOrNull("match") == "any",
            conditions = conditions,
        )
    }

    /** 1.4.0 ile gelen bileşenler isteğe bağlıdır; bozuk olanı belgeyi çizilemez kılmaz, atlanır. */
    private fun optional(parse: () -> PaywallComponent): PaywallComponent? = try {
        parse()
    } catch (_: JSONException) {
        null
    } catch (_: MonaryoException) {
        null
    }

    private fun parseCountdown(json: JSONObject): PaywallComponent.Countdown = PaywallComponent.Countdown(
        schedule = when (json.getString("mode")) {
            "until" -> {
                val endsAt = json.getString("endsAt").takeIf(UTC_INSTANT::matches)?.let(Iso8601::parse)
                CountdownSchedule.Until(endsAt?.time ?: throw invalid("countdown.endsAt geçersiz."))
            }
            "duration" -> CountdownSchedule.Duration(
                seconds = json.getInt("durationSeconds").also { if (it !in COUNTDOWN_SECONDS) throw invalid("countdown.durationSeconds geçersiz.") },
                id = json.getString("id").also { if (!ITEM_ID.matches(it)) throw invalid("countdown.id geçersiz.") },
            )
            else -> throw invalid("countdown.mode tanınmıyor.")
        },
        labelKey = json.stringOrNull("labelKey"),
        onEnd = when (json.getString("onEnd")) {
            "hide" -> CountdownEnd.Hide
            "text" -> CountdownEnd.Text(json.getString("endedTextKey"))
            "offering" -> CountdownEnd.SwitchOffering(json.getString("offeringId"))
            else -> throw invalid("countdown.onEnd tanınmıyor.")
        },
        visibleWhen = parseVisibility(json),
    )

    private fun parseCarousel(json: JSONObject): PaywallComponent.Carousel = PaywallComponent.Carousel(
        aspectRatio = aspectRatio(json),
        fit = fit(json),
        autoAdvanceSeconds = if (json.has("autoAdvanceSeconds")) {
            json.getInt("autoAdvanceSeconds").coerceIn(MIN_ADVANCE_SECONDS, MAX_ADVANCE_SECONDS)
        } else {
            null
        },
        pages = json.getJSONArray("pages").objects().map { page ->
            PaywallCarouselPage(
                url = page.stringOrNull("url")?.also(::requireHttps),
                altKey = page.stringOrNull("altKey"),
                titleKey = page.stringOrNull("titleKey"),
                textKey = page.stringOrNull("textKey"),
            )
        }.ifEmpty { throw invalid("carousel.pages boş.") },
        visibleWhen = parseVisibility(json),
    )

    private fun parseTabs(json: JSONObject): PaywallComponent.Tabs {
        val tabs = json.getJSONArray("tabs").objects().map { tab ->
            PaywallTab(
                id = tab.getString("id"),
                labelKey = tab.getString("labelKey"),
                packageIds = tab.getJSONArray("packageIds").strings().distinct(),
                defaultPackageId = tab.stringOrNull("defaultPackageId"),
            )
        }
        if (tabs.isEmpty()) throw invalid("tabs boş.")
        return PaywallComponent.Tabs(tabs, json.getString("defaultTabId"))
    }

    private fun requireHttps(url: String) {
        if (!url.startsWith("https://")) throw invalid("Medya adresi https olmalı.")
    }

    private fun aspectRatio(json: JSONObject): Float = json.getDouble("aspectRatio").toFloat().coerceIn(MIN_ASPECT, MAX_ASPECT)

    private fun fit(json: JSONObject): ImageFit =
        if (json.stringOrNull("fit") == ImageFit.CONTAIN.value) ImageFit.CONTAIN else ImageFit.COVER

    private fun parseComponent(json: JSONObject): PaywallComponent? = when (json.stringOrNull("type")) {
        "countdown" -> optional { parseCountdown(json) }
        "video" -> optional {
            PaywallComponent.Video(
                url = json.getString("url").also(::requireHttps),
                posterUrl = json.getString("posterUrl").also(::requireHttps),
                aspectRatio = aspectRatio(json),
                fit = fit(json),
                muted = json.optBoolean("muted", true),
                loop = json.optBoolean("loop", true),
                altKey = json.stringOrNull("altKey"),
                visibleWhen = parseVisibility(json),
            )
        }
        "carousel" -> optional { parseCarousel(json) }
        "tabs" -> optional { parseTabs(json) }
        "image" -> PaywallComponent.Image(
            url = json.getString("url").also(::requireHttps),
            aspectRatio = aspectRatio(json),
            fit = fit(json),
            altKey = json.stringOrNull("altKey"),
            visibleWhen = parseVisibility(json),
        )
        "title" -> PaywallComponent.Title(json.getString("textKey"), parseVisibility(json))
        "subtitle" -> PaywallComponent.Subtitle(json.getString("textKey"), parseVisibility(json))
        "text" -> PaywallComponent.Text(json.getString("textKey"), parseVisibility(json))
        "features" -> PaywallComponent.Features(
            items = json.getJSONArray("items").objects().map { item ->
                PaywallFeature(
                    icon = FeatureIcon.fromValue(item.stringOrNull("icon")) ?: FeatureIcon.CHECK,
                    titleKey = item.getString("titleKey"),
                    bodyKey = item.stringOrNull("bodyKey"),
                )
            },
            visibleWhen = parseVisibility(json),
        )
        "packages" -> {
            val ids = json.getJSONArray("packageIds").strings().distinct()
            if (ids.isEmpty()) throw invalid("packageIds boş.")
            val badges = LinkedHashMap<String, String>()
            json.optJSONObject("badges")?.let { b ->
                val keys = b.keys()
                while (keys.hasNext()) {
                    val k = keys.next()
                    b.stringOrNull(k)?.let { badges[k] = it }
                }
            }
            PaywallComponent.Packages(
                packageIds = ids,
                defaultPackageId = json.getString("defaultPackageId"),
                style = if (json.stringOrNull("style") == PackagesStyle.CARDS.value) PackagesStyle.CARDS else PackagesStyle.LIST,
                showPricePerMonth = json.optBoolean("showPricePerMonth", true),
                badges = badges,
            )
        }
        "cta" -> PaywallComponent.Cta(json.getString("textKey"), json.stringOrNull("trialTextKey"))
        "legal" -> PaywallComponent.Legal(
            termsUrl = json.getString("termsUrl"),
            privacyUrl = json.getString("privacyUrl"),
            footnoteKey = json.stringOrNull("footnoteKey"),
        )
        "spacer" -> PaywallComponent.Spacer(
            size = json.optInt("size", MIN_SPACER).coerceIn(MIN_SPACER, MAX_SPACER),
            visibleWhen = parseVisibility(json),
        )
        // v1 içinde tanınmayan bileşen tipi çizimi engellemez.
        else -> null
    }

    private fun JSONArray.strings(): List<String> = (0 until length()).mapNotNull { optString(it, null) }

    private fun invalid(message: String) = MonaryoException(MonaryoException.INVALID_PAYWALL, message)

    private const val DEFAULT_CORNER_RADIUS = 12
    private const val MAX_CORNER_RADIUS = 32
    private const val MIN_ASPECT = 0.25f
    private const val MAX_ASPECT = 4f
    private const val MIN_SPACER = 4
    private const val MAX_SPACER = 64
    private const val MIN_ADVANCE_SECONDS = 3
    private const val MAX_ADVANCE_SECONDS = 30
    private const val MIN_SURVEY_OPTIONS = 2
    private const val MAX_SURVEY_OPTIONS = 6
    private const val MAX_SAMPLE_RATE = 100
    private val COUNTDOWN_SECONDS = 60..2_592_000
}
