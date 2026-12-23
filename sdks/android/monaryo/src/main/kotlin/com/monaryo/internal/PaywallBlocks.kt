package com.monaryo.internal

import androidx.compose.ui.unit.LayoutDirection
import com.monaryo.CountdownEnd
import com.monaryo.CountdownSchedule
import com.monaryo.Offering
import com.monaryo.OfferingPaywall
import com.monaryo.Offerings
import com.monaryo.PaywallComponent
import com.monaryo.PaywallCondition
import com.monaryo.PaywallDocument
import com.monaryo.PaywallExitOffer
import com.monaryo.PaywallExitOfferFrequency
import com.monaryo.PaywallExitSurvey
import com.monaryo.PaywallPalette
import com.monaryo.PaywallVisibility
import java.util.Collections
import java.util.Locale
import kotlin.random.Random

// Paywall'un çizimden bağımsız davranışları (contracts/paywall-v1.json, SDK 1.4.0): geri sayım, koşullu görünürlük, özel
// değişkenler, çıkış teklifi ve çıkış anketi (1.5.0) sıklığı. Kurallar ve saklama anahtarları JS SDK'sındaki paywall-blocks.ts ile aynıdır.

internal data class CountdownState(val remainingSeconds: Long, val ended: Boolean, val millisToNextTick: Long) {
    companion object {
        val ENDED = CountdownState(remainingSeconds = 0, ended = true, millisToNextTick = 0)

        fun between(now: Long, endsAt: Long): CountdownState {
            val millis = endsAt - now
            if (millis <= 0) return ENDED
            val seconds = (millis + MILLIS_PER_SECOND - 1) / MILLIS_PER_SECOND
            return CountdownState(seconds, ended = false, millisToNextTick = millis - (seconds - 1) * MILLIS_PER_SECOND)
        }

        private const val MILLIS_PER_SECOND = 1000L
    }
}

internal fun PaywallDocument.countdown(): PaywallComponent.Countdown? =
    components.firstNotNullOfOrNull { it as? PaywallComponent.Countdown }

/**
 * Geri sayım başlangıcı, çıkış teklifi ve çıkış anketi gösterimi cihazda, oturum sınırı bellekte tutulur.
 *
 * @param random `0 until n` aralığında rastgele sayı; anketin `sampleRate` örneklemesi için (testlerde sabitlenir).
 */
internal class PaywallStateStore(
    private val store: KeyValueStore,
    private val clock: () -> Long,
    private val random: (Int) -> Int = { Random.nextInt(it) },
) {
    private val exitOffersThisSession: MutableSet<String> = Collections.synchronizedSet(mutableSetOf())
    private val exitSurveysThisSession: MutableSet<String> = Collections.synchronizedSet(mutableSetOf())

    /**
     * Sayacın anlık durumu. Süreli sayacın başlangıcı ilk çağrıda yazılır; bitince "bitti" işareti yazılır ve cihaz saati
     * geri alınsa da belge yeniden yayınlansa da sayaç bir daha başlamaz.
     */
    fun readCountdown(component: PaywallComponent.Countdown, paywallId: String): CountdownState {
        val now = clock()
        return when (val schedule = component.schedule) {
            is CountdownSchedule.Until -> CountdownState.between(now, schedule.endsAtMillis)
            is CountdownSchedule.Duration -> {
                val key = "$COUNTDOWN_KEY$paywallId.${schedule.id}"
                val stored = store.getString(key)
                if (stored == ENDED) return CountdownState.ENDED
                val start = stored?.toLongOrNull() ?: now.also { store.putString(key, it.toString()) }
                // Saat geri alınmışsa geçen süre sıfır sayılır; sayaç tam süreden uzun görünmez.
                val state = CountdownState.between(now, minOf(start, now) + schedule.seconds * 1000L)
                if (state.ended) store.putString(key, ENDED)
                state
            }
        }
    }

    fun canShowExitOffer(frequency: PaywallExitOfferFrequency, paywallId: String): Boolean {
        if (paywallId in exitOffersThisSession) return false
        return when (frequency) {
            PaywallExitOfferFrequency.Session -> true
            is PaywallExitOfferFrequency.Days -> {
                val last = store.getString(EXIT_KEY + paywallId)?.toLongOrNull()
                last == null || clock() - last >= frequency.days * DAY_MILLIS
            }
        }
    }

    fun markExitOfferShown(paywallId: String) {
        exitOffersThisSession += paywallId
        store.putString(EXIT_KEY + paywallId, clock().toString())
    }

    /**
     * Çıkış anketi bu kapatmada sorulacaksa gösterildi diye işaretler ve `true` döner. Önce sıklık sınırı, sonra her uygun
     * kapatmada yeniden çekilen `sampleRate` örneklemesi uygulanır; örneklemeye girmeyen kapatma sınırı tüketmez.
     */
    fun claimExitSurvey(survey: PaywallExitSurvey, paywallId: String): Boolean {
        val frequency = survey.frequency
        if (frequency != null) {
            if (paywallId in exitSurveysThisSession) return false
            if (frequency is PaywallExitOfferFrequency.Days) {
                val last = store.getString(SURVEY_KEY + paywallId)?.toLongOrNull()
                if (last != null && clock() - last < frequency.days * DAY_MILLIS) return false
            }
        }
        if (random(PERCENT) >= survey.sampleRate) return false
        if (frequency != null) {
            exitSurveysThisSession += paywallId
            store.putString(SURVEY_KEY + paywallId, clock().toString())
        }
        return true
    }

    private companion object {
        const val COUNTDOWN_KEY = "monaryo.paywall.countdown."
        const val EXIT_KEY = "monaryo.paywall.exit."
        const val SURVEY_KEY = "monaryo.paywall.survey."
        const val PERCENT = 100
        const val ENDED = "ended"
        const val DAY_MILLIS = 24L * 60 * 60 * 1000
    }
}

/**
 * Çıkış anketinin çizilecek metinleri. Dil paywall'la aynı kuralla seçilir (tam etiket → dil → `defaultLocale`); soru ve
 * seçenekler belgenin `strings` bölümünden, "Geç" SDK'nın kendi metinlerinden gelir.
 */
internal class PaywallSurveyModel private constructor(
    val question: String,
    /** Gösterim sırasında (seçenek kimliği, metin). */
    val options: List<Pair<String, String>>,
    val skip: String,
    val layoutDirection: LayoutDirection,
    private val document: PaywallDocument,
) {
    fun palette(isDark: Boolean): PaywallPalette = if (isDark) document.theme.dark else document.theme.light

    companion object {
        /** Ana paywall belgesinde anket yoksa `null`. */
        fun create(offering: Offering, deviceLocales: List<Locale>): PaywallSurveyModel? {
            val document = offering.paywall?.document ?: return null
            val survey = document.exitSurvey ?: return null
            val localeTag = PaywallRenderModel.resolveLocale(document, deviceLocales)
            val selected = document.strings[localeTag].orEmpty()
            val fallback = document.strings[document.defaultLocale].orEmpty()
            val text = { key: String -> selected[key] ?: fallback[key].orEmpty() }
            return PaywallSurveyModel(
                question = text(survey.questionKey),
                options = survey.options.map { it.id to text(it.labelKey) },
                skip = PaywallSdkStrings.forLanguage(PaywallRenderModel.languageOf(localeTag)).surveySkip,
                layoutDirection = PaywallRenderModel.layoutDirectionFor(localeTag),
                document = document,
            )
        }
    }
}

/** Kalan süre: `1 gün 03:12:45`. Saat bölümü sağdan sola metinde de soldan sağa kalır. */
internal fun formatCountdown(totalSeconds: Long, strings: PaywallSdkStrings): String {
    val seconds = totalSeconds.coerceAtLeast(0)
    val days = seconds / 86_400
    val clock = String.format(Locale.ROOT, "\u2066%02d:%02d:%02d\u2069", seconds % 86_400 / 3600, seconds % 3600 / 60, seconds % 60)
    return if (days == 0L) clock else "${strings.days(days.toInt())} $clock"
}

/** Uygulamanın verdiği değişkenlerin düz metne indirgenmesi. */
internal object PaywallVariables {
    private const val MAX_LENGTH = 200
    private val NAME = Regex("^[a-z][A-Za-z0-9_]{0,31}$")

    // Denetim, satır/paragraf ayracı ve yazı yönü karakterleri: metnin geri kalanının görünümünü değiştirebilirler.
    private val UNSAFE_CHARACTERS =
        Regex("[\u0000-\u001f\u007f-\u009f\u061c\u200e\u200f\u2028-\u202e\u2066-\u2069]+")

    fun isValidName(name: String): Boolean = NAME.matches(name)

    /** Adı geçersiz ya da değeri boş olan atlanır. */
    fun sanitize(variables: Map<String, String>): Map<String, String> {
        val result = LinkedHashMap<String, String>()
        for ((name, value) in variables) {
            if (!isValidName(name)) continue
            val text = value.replace(UNSAFE_CHARACTERS, " ").trim()
            val end = if (text.codePointCount(0, text.length) > MAX_LENGTH) text.offsetByCodePoints(0, MAX_LENGTH) else text.length
            if (end > 0) result[name] = text.substring(0, end)
        }
        return result
    }
}

/** Koşulların karşılaştırıldığı değerler; bilinmeyen değer `null`dur. */
internal class PaywallConditionContext(
    val trialEligible: Boolean,
    val packageId: String,
    val tabId: String?,
    /** Cihazın dil etiketi (ör. `pt-BR`). */
    val language: String?,
    val country: String?,
    val countdownEnded: Boolean?,
    val variable: (String) -> String?,
) {
    fun isVisible(visibility: PaywallVisibility?): Boolean = when {
        visibility == null -> true
        visibility.matchesAny -> visibility.conditions.any(::holds)
        else -> visibility.conditions.all(::holds)
    }

    private fun holds(condition: PaywallCondition): Boolean {
        val actual = when (condition.field) {
            "trial" -> listOf(if (trialEligible) "eligible" else "ineligible")
            "package" -> listOf(packageId)
            "tab" -> listOfNotNull(tabId)
            "platform" -> listOf(PLATFORM)
            "language" -> listOfNotNull(language, language?.substringBefore('-'))
            "country" -> listOfNotNull(country)
            "countdown" -> listOfNotNull(countdownEnded?.let { if (it) "ended" else "active" })
            "variable" -> listOfNotNull(condition.name?.let(variable))
            else -> return false
        }
        val matches = actual.any { value -> value.isNotEmpty() && condition.values.any { it.equals(value, ignoreCase = true) } }
        return when (condition.operator) {
            "in" -> matches
            "not_in" -> !matches
            else -> false
        }
    }

    private companion object {
        const val PLATFORM = "android"
    }
}

/**
 * Paywall belgesinin başvurduğu öteki teklifleri (geri sayım bitişi, çıkış teklifi) mağaza ürünleriyle eşleşmiş
 * tekliflere bağlar. Bağlanan teklifler paywall'sız kopyadır; nesne ağacında döngü oluşmaz.
 */
internal object PaywallOfferingLinker {
    fun offerings(raw: RawOfferings, matched: Map<String, Offering>): Offerings {
        val bare = matched.filterValues { it.availablePackages.isNotEmpty() }.mapValues { it.value.withPaywall(null) }
        val exits = raw.offerings.associate { it.identifier to it.exitOffer }
        val all = matched.mapValuesTo(LinkedHashMap()) { (identifier, offering) ->
            val paywall = offering.paywall
            if (paywall?.document == null) offering else offering.withPaywall(link(paywall, identifier, exits[identifier], bare))
        }
        return Offerings(raw.currentOfferingId?.let { all[it] }, all, raw.experiment)
    }

    private fun link(paywall: OfferingPaywall, ownId: String, exit: RawExitOffer?, bare: Map<String, Offering>): OfferingPaywall {
        val target = exit?.let { bare[it.offeringId] }
        val exitOffer = if (target == null) {
            null
        } else {
            val shown = exit.paywall ?: paywall
            // Çıkış ekranı deneyin parçası değildir; deney bilgisi taşımaz ve ikinci bir çıkış teklifi açmaz.
            val exitPaywall = copy(shown, shown.linked(target.identifier, bare), placement = paywall.placement, experiment = false)
            PaywallExitOffer(target.withPaywall(exitPaywall), exit.frequency)
        }
        return copy(paywall, paywall.linked(ownId, bare), paywall.placement, experiment = true, exitOffer = exitOffer)
    }

    private fun OfferingPaywall.linked(ownId: String, bare: Map<String, Offering>): Map<String, Offering> {
        val id = (document?.countdown()?.onEnd as? CountdownEnd.SwitchOffering)?.offeringId ?: return emptyMap()
        return if (id == ownId) emptyMap() else listOfNotNull(bare[id]).associateBy { it.identifier }
    }

    private fun copy(
        source: OfferingPaywall,
        linkedOfferings: Map<String, Offering>,
        placement: String?,
        experiment: Boolean,
        exitOffer: PaywallExitOffer? = null,
    ) = OfferingPaywall(
        id = source.id,
        version = source.version,
        experimentId = source.experimentId.takeIf { experiment },
        variant = source.variant.takeIf { experiment },
        document = source.document,
        documentError = source.documentError,
        placement = placement,
        exitOffer = exitOffer,
        linkedOfferings = linkedOfferings,
    )
}
