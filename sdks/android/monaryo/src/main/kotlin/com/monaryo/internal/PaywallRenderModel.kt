package com.monaryo.internal

import androidx.compose.ui.unit.LayoutDirection
import com.monaryo.CountdownEnd
import com.monaryo.MonaryoException
import com.monaryo.Offering
import com.monaryo.OfferingPaywall
import com.monaryo.Package
import com.monaryo.PaywallComponent
import com.monaryo.PaywallDocument
import com.monaryo.PaywallPalette
import com.monaryo.PaywallTab
import java.math.BigDecimal
import java.math.RoundingMode
import java.text.NumberFormat
import java.util.Currency
import java.util.Locale

/** Bir paketin metinlerdeki yer tutuculara yerleşen yerelleştirilmiş değerleri. */
internal data class PackagePlaceholders(
    val price: String,
    val period: String,
    val pricePerMonth: String,
    val trialDays: String,
    val productName: String,
) {
    fun asMap(): Map<String, String> = mapOf(
        "price" to price,
        "period" to period,
        "pricePerMonth" to pricePerMonth,
        "trialDays" to trialDays,
        "productName" to productName,
    )
}

/** Belge dışındaki, çizimi etkileyen değerler. */
internal data class PaywallInputs(
    val selectedTabId: String? = null,
    val countdownEnded: Boolean = false,
    /** [PaywallVariables.sanitize] sonucundaki özel değişkenler. */
    val variables: Map<String, String> = emptyMap(),
    /** Cihazın ilk dil etiketi (ör. `pt-BR`) ve teklif isteğinde gönderilen ülke; görünürlük koşulları içindir. */
    val languageTag: String? = null,
    val country: String? = null,
)

/**
 * Paywall belgesini çizime hazır hale getiren saf (Android/Compose çalışma zamanı gerektirmeyen) katman:
 * yerel ayar seçimi, yazı yönü, palet, yer tutucular ve paket çözümü burada yapılır.
 */
internal class PaywallRenderModel private constructor(
    /** Gösterilen, satın alınan ve olaylara yazılan teklif; geri sayım bitince belgenin geçtiği teklif olur. */
    val offering: Offering,
    val paywall: OfferingPaywall,
    val document: PaywallDocument,
    /** Belgeden seçilen yerel ayar etiketi (örn. `tr`, `pt-BR`). */
    val localeTag: String,
    val layoutDirection: LayoutDirection,
    /** Belgedeki sırayla, mağazada ve seçili sekmede bulunan paketler. */
    val packages: List<Package>,
    /** Sekme anahtarında gösterilecek sekmeler; anahtar gösterilmeyecekse boş. */
    val tabs: List<PaywallTab>,
    val selectedTab: PaywallTab?,
    val defaultPackage: Package,
    val packagesComponent: PaywallComponent.Packages,
    val cta: PaywallComponent.Cta,
    val legal: PaywallComponent.Legal,
    val sdkStrings: PaywallSdkStrings,
    /** Fiyat ve sayı biçimlendirmede kullanılan cihaz yerel ayarı. */
    private val formatLocale: Locale,
    private val inputs: PaywallInputs,
) {
    private val selectedStrings: Map<String, String> = document.strings[localeTag].orEmpty()
    private val defaultStrings: Map<String, String> = document.strings[document.defaultLocale].orEmpty()

    /** `{{custom.ad}}` değerleri: uygulamanın verdiği, yoksa belgenin varsayılan metni. */
    private val customValues: Map<String, String> =
        document.variables.entries.associate { (name, key) -> CUSTOM_PREFIX + name to (inputs.variables[name] ?: rawString(key)) }

    /** Geri sayım bittiyse `true`; belgede geri sayım yoksa `null`. */
    val countdownEnded: Boolean? = document.countdown()?.let { inputs.countdownEnded }

    /** Koşulu sağlanmayan, seçeneği kalmayan ya da süresi dolan bileşen çizilmez. */
    fun isVisible(component: PaywallComponent, selected: Package): Boolean = when {
        component is PaywallComponent.Tabs -> selectedTab != null
        component is PaywallComponent.Countdown && countdownEnded == true && component.onEnd !is CountdownEnd.Text -> false
        else -> conditionContext(selected).isVisible(component.visibleWhen)
    }

    private fun conditionContext(selected: Package) = PaywallConditionContext(
        trialEligible = hasFreeTrial(selected),
        packageId = selected.identifier,
        tabId = selectedTab?.id,
        language = inputs.languageTag,
        country = inputs.country,
        countdownEnded = countdownEnded,
        // Koşul çeviriden etkilenmesin diye varsayılan, ana dildeki metinle karşılaştırılır.
        variable = { name -> inputs.variables[name] ?: document.variables[name]?.let(defaultStrings::get) },
    )

    /** Cihaz koyu temadaysa `theme.dark`, değilse `theme.light`. */
    fun palette(isDark: Boolean): PaywallPalette = if (isDark) document.theme.dark else document.theme.light

    /** Seçili yerel ayardaki metin; yoksa defaultLocale'deki metin; o da yoksa boş metin. */
    fun rawString(key: String): String = selectedStrings[key] ?: defaultStrings[key].orEmpty()

    /** Metni seçili paketin değerleriyle doldurur. */
    fun text(key: String, selected: Package?): String {
        val raw = rawString(key)
        return if (selected == null) raw else fill(raw, placeholders(selected).asMap() + customValues)
    }

    /** `altKey` yoksa `null` (dekoratif görsel; ekran okuyucu atlar). */
    fun altText(altKey: String?, selected: Package? = null): String? = optionalText(altKey, selected)

    /** Anahtarı ya da metni olmayan isteğe bağlı metin `null`dur. */
    fun optionalText(key: String?, selected: Package?): String? = key?.let { text(it, selected) }?.takeIf { it.isNotBlank() }

    /** Belgenin ilk başlığı; yoksa boş metin. */
    fun title(selected: Package): String =
        document.components.firstNotNullOfOrNull { it as? PaywallComponent.Title }?.let { text(it.textKey, selected) }.orEmpty()

    /** Seçili pakette ücretsiz deneme varsa `trialTextKey`, yoksa `textKey`. */
    fun ctaText(selected: Package): String {
        val key = cta.trialTextKey?.takeIf { hasFreeTrial(selected) } ?: cta.textKey
        return text(key, selected)
    }

    fun badge(pkg: Package): String? = optionalText(packagesComponent.badges[pkg.identifier], pkg)

    /** Paket satırının başlığı: ürün adı, yoksa paket kimliği. */
    fun packageTitle(pkg: Package): String = placeholders(pkg).productName.ifBlank { pkg.identifier }

    /** "₺599,99 / yıl"; tek seferlik üründe yalnız fiyat. */
    fun priceLine(pkg: Package): String {
        val p = placeholders(pkg)
        // Test Store ürünlerinde fiyat yoktur; yalnız dönem gösterilir.
        if (p.price.isEmpty()) return p.period
        return if (p.period.isEmpty()) p.price else "${p.price} / ${p.period}"
    }

    /** Aylık karşılık satırı ("₺50,00 / ay"); aylık olmayan aboneliklerde ve [PaywallComponent.Packages.showPricePerMonth] açıkken. */
    fun pricePerMonthLine(pkg: Package): String? {
        if (!packagesComponent.showPricePerMonth) return null
        val period = BillingPeriod.parse(pkg.billingPeriod) ?: return null
        if (period.unit == PeriodUnit.MONTH && period.count == 1) return null
        val perMonth = placeholders(pkg).pricePerMonth.ifEmpty { return null }
        return "$perMonth / ${sdkStrings.period(BillingPeriod(1, PeriodUnit.MONTH))}"
    }

    fun hasFreeTrial(pkg: Package): Boolean = BillingPeriod.parse(pkg.freeTrialPeriod) != null

    fun placeholders(pkg: Package): PackagePlaceholders {
        val period = BillingPeriod.parse(pkg.billingPeriod)
        val trial = BillingPeriod.parse(pkg.freeTrialPeriod)
        return PackagePlaceholders(
            price = pkg.formattedPrice,
            period = period?.let(sdkStrings::period).orEmpty(),
            pricePerMonth = period?.let { formatPerMonth(pkg.priceMicros, pkg.currencyCode, it) }.orEmpty(),
            trialDays = trial?.let { NumberFormat.getIntegerInstance(formatLocale).format(it.days) }.orEmpty(),
            productName = productName(pkg),
        )
    }

    /** Mağazadaki ürün adı; Test Store ürününde (mağaza ürünü yok) ürün kimliği. */
    private fun productName(pkg: Package): String {
        pkg.amazonProduct?.let { return it.title }
        val details = pkg.storeProductDetails ?: return if (pkg.isTestStoreProduct) pkg.productId else ""
        return runCatching { details.name }.getOrNull().orEmpty()
    }

    private fun formatPerMonth(priceMicros: Long, currencyCode: String, period: BillingPeriod): String? {
        if (period.months <= 0.0) return null
        return try {
            val currency = Currency.getInstance(currencyCode)
            val format = NumberFormat.getCurrencyInstance(formatLocale)
            format.currency = currency
            val digits = currency.defaultFractionDigits.coerceAtLeast(0)
            format.minimumFractionDigits = digits
            format.maximumFractionDigits = digits
            val perMonth = BigDecimal.valueOf(priceMicros)
                .divide(BigDecimal.valueOf(MICROS), MATH_SCALE, RoundingMode.HALF_UP)
                .divide(BigDecimal.valueOf(period.months), digits, RoundingMode.HALF_UP)
            format.format(perMonth)
        } catch (_: IllegalArgumentException) {
            null
        }
    }

    companion object {
        /** Sözleşme: dil alt etiketi bunlardan biriyse düzen sağdan sola çizilir. */
        val RTL_LANGUAGES: Set<String> = setOf("ar", "fa", "he", "ur", "ps", "sd", "yi", "dv", "ug")

        private const val MICROS = 1_000_000L
        private const val MATH_SCALE = 6
        private const val CUSTOM_PREFIX = "custom."
        private val PLACEHOLDER = Regex("""\{\{(price|period|pricePerMonth|trialDays|productName|custom\.[A-Za-z0-9_]+)\}\}""")

        /**
         * Çizim modelini kurar.
         *
         * @param deviceLocales Cihazın tercih ettiği yerel ayarlar (öncelik sırasıyla).
         * @param inputs Seçili sekme, geri sayım, özel değişkenler ve koşulların karşılaştırıldığı cihaz bilgisi.
         * @throws MonaryoException teklifte paywall yoksa ([MonaryoException.PAYWALL_NOT_AVAILABLE]), belge
         * çizilemiyorsa (örn. [MonaryoException.UnsupportedPaywallSchema]) ya da mağazada hiç paket kalmadıysa
         * ([MonaryoException.PAYWALL_NO_PACKAGES]).
         */
        fun create(
            offering: Offering,
            deviceLocales: List<Locale>,
            inputs: PaywallInputs = PaywallInputs(languageTag = deviceLocales.firstOrNull()?.toLanguageTag()),
        ): PaywallRenderModel {
            val paywall = offering.paywall ?: throw MonaryoException(
                MonaryoException.PAYWALL_NOT_AVAILABLE,
                "'${offering.identifier}' teklifine bağlı paywall yok.",
            )
            val document = paywall.requireDocument()
            val packagesComponent = document.components.filterIsInstance<PaywallComponent.Packages>().first()
            // Süre dolunca paketler, fiyatlar, satın alma ve olaylar belgenin gösterdiği teklife geçer.
            val linked = (document.countdown()?.onEnd as? CountdownEnd.SwitchOffering)
                ?.takeIf { inputs.countdownEnded }
                ?.let { paywall.linkedOfferings[it.offeringId] }
            val shown = linked?.withPaywall(paywall) ?: offering
            val available = packagesComponent.packageIds.mapNotNull(shown::getPackage)
                .ifEmpty { if (linked == null) emptyList() else shown.availablePackages }
            if (available.isEmpty()) {
                throw MonaryoException(
                    MonaryoException.PAYWALL_NO_PACKAGES,
                    "Paywall'daki paketlerin hiçbiri mağazada bulunamadı: ${packagesComponent.packageIds}",
                )
            }
            val tabsComponent = document.components.firstNotNullOfOrNull { it as? PaywallComponent.Tabs }
            // Seçilecek tek sekme kaldıysa anahtar anlamsızdır; bütün paketler listelenir.
            val tabs = tabsComponent?.tabs.orEmpty()
                .filter { tab -> available.any { it.identifier in tab.packageIds } }
                .takeIf { it.size > 1 }.orEmpty()
            val selectedTab = tabs.firstOrNull { it.id == inputs.selectedTabId }
                ?: tabs.firstOrNull { it.id == tabsComponent?.defaultTabId }
                ?: tabs.firstOrNull()
            val packages = if (selectedTab == null) available else available.filter { it.identifier in selectedTab.packageIds }
            val defaultPackageId = if (selectedTab == null) packagesComponent.defaultPackageId else selectedTab.defaultPackageId
            val localeTag = resolveLocale(document, deviceLocales)
            return PaywallRenderModel(
                offering = shown,
                paywall = paywall,
                document = document,
                localeTag = localeTag,
                layoutDirection = layoutDirectionFor(localeTag),
                packages = packages,
                tabs = tabs,
                selectedTab = selectedTab,
                defaultPackage = packages.firstOrNull { it.identifier == defaultPackageId } ?: packages.first(),
                packagesComponent = packagesComponent,
                cta = document.components.filterIsInstance<PaywallComponent.Cta>().first(),
                legal = document.components.filterIsInstance<PaywallComponent.Legal>().first(),
                sdkStrings = PaywallSdkStrings.forLanguage(languageOf(localeTag)),
                formatLocale = deviceLocales.firstOrNull() ?: Locale.getDefault(),
                inputs = inputs,
            )
        }

        /**
         * Yerel ayar seçimi: her cihaz yerel ayarı için tam etiket (`pt-BR`) → yazı biçimli etiket (`zh-Hant`) →
         * dil alt etiketi (`pt`); hiçbiri yoksa `defaultLocale`. Karşılaştırma büyük/küçük harf duyarsızdır.
         */
        fun resolveLocale(document: PaywallDocument, deviceLocales: List<Locale>): String =
            resolveLocale(document.strings.keys, document.defaultLocale, deviceLocales)

        fun resolveLocale(locales: Set<String>, defaultLocale: String, deviceLocales: List<Locale>): String {
            val available = locales.associateBy { it.lowercase(Locale.ROOT) }
            for (locale in deviceLocales) {
                for (candidate in candidates(locale)) {
                    available[candidate.lowercase(Locale.ROOT)]?.let { return it }
                }
            }
            return defaultLocale
        }

        private fun candidates(locale: Locale): List<String> {
            val language = locale.language.takeIf { it.isNotEmpty() } ?: return emptyList()
            // Locale.toLanguageTag eski kodları (iw, in, ji) güncel karşılıklarına (he, id, yi) çevirir.
            val normalizedLanguage = Locale.forLanguageTag(language).toLanguageTag().substringBefore('-')
            val script = locale.script.orEmpty()
            val region = locale.country.orEmpty()
            return listOfNotNull(
                listOf(normalizedLanguage, script, region).filter { it.isNotEmpty() }.joinToString("-"),
                if (script.isNotEmpty()) "$normalizedLanguage-$script" else null,
                if (region.isNotEmpty()) "$normalizedLanguage-$region" else null,
                normalizedLanguage,
            ).distinct()
        }

        fun languageOf(tag: String): String = tag.substringBefore('-').lowercase(Locale.ROOT)

        fun layoutDirectionFor(localeTag: String): LayoutDirection =
            if (languageOf(localeTag) in RTL_LANGUAGES) LayoutDirection.Rtl else LayoutDirection.Ltr

        /**
         * Yalnız sözleşmedeki beş yer tutucu ve belgede tanımlı özel değişkenler doldurulur; diğer `{{…}}` dizileri olduğu
         * gibi kalır. Metin tek geçişte doldurulur: değerin içindeki `{{…}}` yeniden açılmaz. Değeri boş olan yer
         * tutucu, bitişiğindeki ayraçla (`/`, `·`, `-` …) birlikte kaldırılır ve boşluklar toparlanır; böylece fiyatsız
         * ürünlerde (ör. Test Store) "Continue for  / year" gibi yarım metin kalmaz. Kural JS SDK'sındaki
         * `fillPaywallPlaceholders` ile aynıdır.
         */
        fun fill(template: String, values: Map<String, String>): String {
            var hasMissing = false
            val replaced = PLACEHOLDER.replace(template) { match ->
                val value = values[match.groupValues[1]] ?: return@replace match.value
                if (value.isEmpty()) {
                    hasMissing = true
                    MISSING
                } else {
                    value
                }
            }
            if (!hasMissing) return replaced
            return replaced
                // İki yanında da ayraç varsa soldaki kalır; yalnız bir yanında varsa o ayraç da gider.
                .replace(MISSING_BETWEEN_SEPARATORS, "$1")
                .replace(MISSING_WITH_SEPARATOR, " ")
                .replace(EMPTY_BRACKETS, "")
                .replace(REPEATED_SPACES, " ")
                .replace(EDGE_SEPARATORS, "")
        }

        /** Boş değerli yer tutucunun geçici işareti; özel değişkenlerden ayıklandığı için metinde bulunamaz. */
        private const val MISSING = "\u0000"
        private const val SEPARATOR = """[/·•|–—\-]"""
        private val MISSING_BETWEEN_SEPARATORS = Regex("""(\s*$SEPARATOR\s*)$MISSING\s*$SEPARATOR""")
        private val MISSING_WITH_SEPARATOR = Regex("""(?:\s*$SEPARATOR\s*)?$MISSING(?:\s*$SEPARATOR)?""")
        private val EMPTY_BRACKETS = Regex("""\(\s*\)|\[\s*]""")
        private val REPEATED_SPACES = Regex("""[ \t]{2,}""")
        private val EDGE_SEPARATORS = Regex("""^(?:\s|$SEPARATOR)+|(?:\s|$SEPARATOR)+$""")
    }
}
