package com.monaryo

/**
 * Teklife bağlı, konsolda yayınlanmış paywall (sözleşme bölüm 3.4.1).
 *
 * Belge çözülemezse ya da SDK'nın tanımadığı bir `schemaVersion` taşıyorsa [document] `null`, [documentError]
 * doludur; bu durumda paywall çizilmez.
 */
public class OfferingPaywall internal constructor(
    public val id: String,
    public val version: Int,
    /** Abone bir deneye atanmışsa deney kimliği; aksi halde `null`. */
    public val experimentId: String?,
    /** Abone bir deneye atanmışsa varyant; aksi halde `null`. */
    public val variant: String?,
    /** Tip güvenli paywall belgesi; çözülemediyse `null`. */
    public val document: PaywallDocument?,
    /** Belge çözülemediyse nedeni (örn. [MonaryoException.UNSUPPORTED_PAYWALL_SCHEMA]). */
    public val documentError: MonaryoException?,
    /** Paywall'un geldiği yerleşim (`getOfferings(placement)`); yerleşimsiz isteklerde ve eski sunucularda `null`. */
    public val placement: String? = null,
    /** Kullanıcı satın almadan kapatınca gösterilecek ikinci ekran; tanımlı değilse `null`. Hazır paywall kendisi gösterir. */
    public val exitOffer: PaywallExitOffer? = null,
    /** Belgenin geçebileceği teklifler (ör. geri sayım bitince), kimliğe göre; bu teklifler kendi paywall'larını taşımaz. */
    public val linkedOfferings: Map<String, Offering> = emptyMap(),
) {
    /** Belgeyi döndürür; çözülemediyse [documentError] fırlatılır. */
    public fun requireDocument(): PaywallDocument =
        document ?: throw (documentError ?: MonaryoException(MonaryoException.INVALID_PAYWALL, "Paywall belgesi yok."))

    override fun toString(): String =
        "OfferingPaywall(id=$id, version=$version, experimentId=$experimentId, variant=$variant, " +
            "document=${document != null}, error=${documentError?.code})"
}

/** Satın almadan kapatılan paywall'un yerine gösterilen ikinci ekran (sözleşme 3.4.1). */
public class PaywallExitOffer internal constructor(
    /** Gösterilecek teklif; [Offering.paywall] ikinci ekranın belgesini taşır. */
    public val offering: Offering,
    public val frequency: PaywallExitOfferFrequency,
)

/** Çıkış teklifinin ve çıkış anketinin gösterim sıklığı. */
public sealed class PaywallExitOfferFrequency {
    /** Uygulama açık kaldıkça bir kez. */
    public data object Session : PaywallExitOfferFrequency()

    /** Bu cihazda [days] günde bir kez. */
    public class Days internal constructor(public val days: Int) : PaywallExitOfferFrequency()
}

/** Çıkış anketi (sözleşme 7.1, 1.5.0): kullanıcı satın almadan kapatınca alt sayfada sorulan soru. */
public class PaywallExitSurvey internal constructor(
    /** Sorunun metin anahtarı ([PaywallDocument.strings]). */
    public val questionKey: String,
    /** Gösterim sırasındaki seçenekler (2–6). */
    public val options: List<PaywallSurveyOption>,
    /** Uygun kapatmaların yüzde kaçında sorulacağı (1–100). */
    public val sampleRate: Int,
    /** Gösterim sıklığı; `null` ise her uygun kapatmada sorulur. */
    public val frequency: PaywallExitOfferFrequency?,
) {
    internal companion object {
        private val OPTION_ID = Regex("^[a-z][a-z0-9_]{0,31}$")

        fun isValidOptionId(id: String?): Boolean = id != null && OPTION_ID.matches(id)
    }
}

/** Çıkış anketinin tek seçeneği; [id] `paywall_survey_response` olayında `surveyOption` olarak gönderilir. */
public class PaywallSurveyOption internal constructor(
    public val id: String,
    /** Seçenek metninin anahtarı ([PaywallDocument.strings]). */
    public val labelKey: String,
)

/** Abonenin atandığı deney (yanıttaki üst düzey `experiment` alanı). */
public class Experiment internal constructor(
    public val id: String,
    public val variant: String,
) {
    override fun toString(): String = "Experiment(id=$id, variant=$variant)"
}

/** `contracts/paywall-v1.json` belgesinin tip güvenli karşılığı. */
public class PaywallDocument internal constructor(
    public val schemaVersion: Int,
    public val defaultLocale: String,
    /** Kapatma düğmesi gösterilsin mi (varsayılan `true`). */
    public val closeButton: Boolean,
    /** Yerel ayar → (anahtar → metin). */
    public val strings: Map<String, Map<String, String>>,
    public val theme: PaywallTheme,
    public val components: List<PaywallComponent>,
    /** Özel değişkenler: ad → varsayılan metnin anahtarı. Metinlerde `{{custom.ad}}` olarak kullanılır. */
    public val variables: Map<String, String> = emptyMap(),
    /** Satın almadan kapatınca sorulan "neden?" sorusu (1.5.0); tanımlı değilse `null`. Hazır paywall kendisi sorar. */
    public val exitSurvey: PaywallExitSurvey? = null,
) {
    public companion object {
        /** SDK'nın çizebildiği en yüksek şema sürümü. */
        public const val SUPPORTED_SCHEMA_VERSION: Int = 1
    }
}

/** Açık ve koyu renk paletleri ile köşe yarıçapı. */
public class PaywallTheme internal constructor(
    public val light: PaywallPalette,
    public val dark: PaywallPalette,
    /** dp cinsinden köşe yarıçapı (0–32, varsayılan 12). */
    public val cornerRadius: Int,
)

/** Renkler ARGB (`0xAARRGGBB`) biçimindedir. */
public class PaywallPalette internal constructor(
    public val background: Long,
    public val surface: Long,
    public val text: Long,
    public val secondaryText: Long,
    public val accent: Long,
    public val onAccent: Long,
    public val border: Long,
)

/** Bileşenin görünme koşulu. */
public class PaywallVisibility internal constructor(
    /** `true` ise koşullardan birinin sağlanması yeter; `false` ise hepsi sağlanmalıdır. */
    public val matchesAny: Boolean,
    public val conditions: List<PaywallCondition>,
)

/** Tek bir görünürlük koşulu. SDK'nın tanımadığı alan ya da işleç hiçbir zaman sağlanmaz. */
public class PaywallCondition internal constructor(
    /** `trial`, `package`, `tab`, `platform`, `language`, `country`, `countdown` ya da `variable`. */
    public val field: String,
    /** `in` ya da `not_in`. */
    public val operator: String,
    public val values: List<String>,
    /** Yalnız [field] `variable` iken: özel değişkenin adı. */
    public val name: String?,
)

/** Paywall bileşenleri; belgedeki sırayla çizilir. */
public sealed class PaywallComponent {
    /** `null` ise bileşen her zaman görünür. Paketler, CTA, yasal bağlantılar ve sekmeler koşula bağlanamaz. */
    public open val visibleWhen: PaywallVisibility? get() = null

    public class Image internal constructor(
        public val url: String,
        /** genişlik / yükseklik */
        public val aspectRatio: Float,
        public val fit: ImageFit,
        /** Erişilebilirlik etiketi anahtarı; `null` ise görsel dekoratiftir. */
        public val altKey: String?,
        override val visibleWhen: PaywallVisibility? = null,
    ) : PaywallComponent()

    public class Title internal constructor(
        public val textKey: String,
        override val visibleWhen: PaywallVisibility? = null,
    ) : PaywallComponent()

    public class Subtitle internal constructor(
        public val textKey: String,
        override val visibleWhen: PaywallVisibility? = null,
    ) : PaywallComponent()

    public class Text internal constructor(
        public val textKey: String,
        override val visibleWhen: PaywallVisibility? = null,
    ) : PaywallComponent()

    public class Features internal constructor(
        public val items: List<PaywallFeature>,
        override val visibleWhen: PaywallVisibility? = null,
    ) : PaywallComponent()

    public class Packages internal constructor(
        public val packageIds: List<String>,
        public val defaultPackageId: String,
        public val style: PackagesStyle,
        public val showPricePerMonth: Boolean,
        /** Paket kimliği → rozet metni anahtarı. */
        public val badges: Map<String, String>,
    ) : PaywallComponent()

    public class Cta internal constructor(
        public val textKey: String,
        /** Seçili pakette ücretsiz deneme varsa kullanılan metin anahtarı. */
        public val trialTextKey: String?,
    ) : PaywallComponent()

    public class Legal internal constructor(
        public val termsUrl: String,
        public val privacyUrl: String,
        public val footnoteKey: String?,
    ) : PaywallComponent()

    public class Spacer internal constructor(
        /** dp cinsinden yükseklik (4–64). */
        public val size: Int,
        override val visibleWhen: PaywallVisibility? = null,
    ) : PaywallComponent()

    /** Geri sayım. Biten sayaç yeniden başlamaz. */
    public class Countdown internal constructor(
        public val schedule: CountdownSchedule,
        public val labelKey: String?,
        public val onEnd: CountdownEnd,
        override val visibleWhen: PaywallVisibility? = null,
    ) : PaywallComponent()

    public class Video internal constructor(
        public val url: String,
        /** Video başlamadan ya da oynatılamadığında gösterilen görsel. */
        public val posterUrl: String,
        /** genişlik / yükseklik */
        public val aspectRatio: Float,
        public val fit: ImageFit,
        /** Sessiz video kendiliğinden başlar; sesli video kullanıcı başlatınca oynar. */
        public val muted: Boolean,
        public val loop: Boolean,
        public val altKey: String?,
        override val visibleWhen: PaywallVisibility? = null,
    ) : PaywallComponent()

    public class Carousel internal constructor(
        /** Sayfa görsellerinin genişlik / yükseklik oranı. */
        public val aspectRatio: Float,
        public val fit: ImageFit,
        /** `null` ise sayfalar kendiliğinden ilerlemez. */
        public val autoAdvanceSeconds: Int?,
        public val pages: List<PaywallCarouselPage>,
        override val visibleWhen: PaywallVisibility? = null,
    ) : PaywallComponent()

    /** Plan anahtarı; [Packages] yalnız seçili sekmenin paketlerini gösterir. */
    public class Tabs internal constructor(
        public val tabs: List<PaywallTab>,
        public val defaultTabId: String,
    ) : PaywallComponent()
}

/** Geri sayımın ne zaman biteceği. */
public sealed class CountdownSchedule {
    /** Herkes için aynı an (epoch milisaniye). */
    public class Until internal constructor(public val endsAtMillis: Long) : CountdownSchedule()

    /** Süre bu cihazdaki ilk gösterimde başlar ve saklanır. */
    public class Duration internal constructor(public val seconds: Int, public val id: String) : CountdownSchedule()
}

/** Geri sayım bitince olacak olan. */
public sealed class CountdownEnd {
    /** Sayaç gizlenir. */
    public data object Hide : CountdownEnd()

    /** Sayacın yerine metin yazılır. */
    public class Text internal constructor(public val textKey: String) : CountdownEnd()

    /** Sayaç gizlenir ve paketler başka bir teklife geçer ([OfferingPaywall.linkedOfferings]). */
    public class SwitchOffering internal constructor(public val offeringId: String) : CountdownEnd()
}

public class PaywallCarouselPage internal constructor(
    public val url: String?,
    public val altKey: String?,
    public val titleKey: String?,
    public val textKey: String?,
)

public class PaywallTab internal constructor(
    public val id: String,
    public val labelKey: String,
    public val packageIds: List<String>,
    /** Sekme açılınca seçilen paket; `null` ise ilk paket. */
    public val defaultPackageId: String?,
)

public class PaywallFeature internal constructor(
    public val icon: FeatureIcon,
    public val titleKey: String,
    public val bodyKey: String?,
)

public enum class FeatureIcon(public val value: String) {
    CHECK("check"),
    STAR("star"),
    SPARKLE("sparkle"),
    LOCK("lock"),
    BOLT("bolt"),
    HEART("heart"),
    GIFT("gift"),
    SHIELD("shield"),
    CLOUD("cloud"),
    INFINITY("infinity");

    public companion object {
        public fun fromValue(value: String?): FeatureIcon? = entries.firstOrNull { it.value == value }
    }
}

public enum class ImageFit(public val value: String) {
    COVER("cover"),
    CONTAIN("contain"),
}

public enum class PackagesStyle(public val value: String) {
    LIST("list"),
    CARDS("cards"),
}
