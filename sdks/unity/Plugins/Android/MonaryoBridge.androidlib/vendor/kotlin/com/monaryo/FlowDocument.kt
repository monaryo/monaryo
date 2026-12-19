package com.monaryo

import android.app.Activity

/** Konsolda yayımlanan karşılama akışı (sözleşme 3.13); [Monaryo.getFlow]. */
public class MonaryoFlow internal constructor(
    public val id: String,
    public val version: Int,
    public val document: FlowDocument,
    /**
     * Sunucunun gönderdiği belge, hiçbir alanı atlanmadan JSON metni olarak (`contracts/flow-v1.json`). Sarmalayıcılar
     * belgeyi kendi katmanlarına bununla taşır; tip güvenli erişim için [document] kullanılır.
     */
    public val documentJson: String,
) {
    override fun toString(): String = "MonaryoFlow(id=$id, version=$version, screens=${document.screens.size})"
}

/** `contracts/flow-v1.json` belgesinin tip güvenli karşılığı. İlk ekran listenin ilk öğesidir. */
public class FlowDocument internal constructor(
    public val schemaVersion: Int,
    public val defaultLocale: String,
    public val progressBar: Boolean,
    public val backButton: Boolean,
    public val closeButton: Boolean,
    /** Yerel ayar → (anahtar → metin). */
    public val strings: Map<String, Map<String, String>>,
    public val theme: PaywallTheme,
    public val screens: List<FlowScreen>,
) {
    public companion object {
        /** SDK'nın çizebildiği şema sürümü. */
        public const val SUPPORTED_SCHEMA_VERSION: Int = 1
    }
}

public class FlowScreen internal constructor(
    public val id: String,
    /** Üst köşedeki atlama düğmesi; yanıt göndermez ve zorunlu soruyu beklemez. */
    public val skip: FlowSkip?,
    public val components: List<FlowComponent>,
)

public class FlowSkip internal constructor(
    public val action: FlowAction,
    /** `null` ise `flow.skip` metni kullanılır. */
    public val textKey: String?,
)

/** Akış bileşenleri; belgedeki sırayla çizilir, sondaki art arda düğmeler altta sabittir. */
public sealed class FlowComponent {
    /** Vurgu renginde büyük, dekoratif simge. */
    public class Icon internal constructor(public val icon: FeatureIcon) : FlowComponent()

    public class Image internal constructor(
        public val url: String,
        /** genişlik / yükseklik */
        public val aspectRatio: Float,
        public val fit: ImageFit,
        /** Erişilebilirlik etiketi anahtarı; `null` ise görsel dekoratiftir. */
        public val altKey: String?,
    ) : FlowComponent()

    public class Title internal constructor(public val textKey: String) : FlowComponent()

    public class Subtitle internal constructor(public val textKey: String) : FlowComponent()

    public class Text internal constructor(public val textKey: String) : FlowComponent()

    public class Features internal constructor(public val items: List<PaywallFeature>) : FlowComponent()

    public class Spacer internal constructor(
        /** dp cinsinden yükseklik (4–64). */
        public val size: Int,
    ) : FlowComponent()

    /** Tek ([multiple] `false`) ya da çok seçimli soru. */
    public class Choice internal constructor(
        public val id: String,
        public val multiple: Boolean,
        public val titleKey: String?,
        /** `true` iken yanıtlanmadan ilerleten düğmeler etkin olmaz. */
        public val required: Boolean,
        /** Sunucunun yanıtı yazdığı abone özniteliği; SDK ayrıca öznitelik göndermez. */
        public val attributeKey: String?,
        public val options: List<FlowOption>,
    ) : FlowComponent()

    public class Button internal constructor(
        public val textKey: String,
        public val style: FlowButtonStyle,
        public val action: FlowAction,
    ) : FlowComponent()
}

public class FlowOption internal constructor(
    public val id: String,
    public val textKey: String,
    public val icon: FeatureIcon?,
    /** Verilirse seçeneğe dokunmak yanıtı kaydeder ve eylemi hemen çalıştırır. */
    public val action: FlowAction?,
)

public enum class FlowButtonStyle(public val value: String) {
    PRIMARY("primary"),
    SECONDARY("secondary"),
    LINK("link"),
}

/** Paywall ya da izin penceresi kapandıktan sonra akışın ne yapacağı; sonuçtan bağımsız uygulanır. */
public enum class FlowThen(public val value: String) {
    NEXT("next"),
    COMPLETE("complete"),
    STAY("stay"),
}

public sealed class FlowAction {
    /** Listedeki sonraki ekran; son ekranda akışı tamamlar. */
    public data object Next : FlowAction()

    public class GoTo internal constructor(public val screenId: String) : FlowAction()

    /** Geçmişteki önceki ekran; ilk ekranda etkisizdir. */
    public data object Back : FlowAction()

    public data object Complete : FlowAction()

    public data object Close : FlowAction()

    public class ShowPaywall internal constructor(public val placement: String, public val then: FlowThen) : FlowAction()

    public class OpenUrl internal constructor(public val url: String) : FlowAction()

    public class RequestNotifications internal constructor(public val then: FlowThen) : FlowAction()
}

/** Akışın nasıl kapandığı. */
public enum class FlowStatus(public val value: String) {
    COMPLETED("completed"),
    DISMISSED("dismissed"),
}

/** Kapanan akışın sonucu. */
public data class FlowResult(
    val status: FlowStatus,
    /** Gönderilen yanıtlar: soru kimliği → belge sırasıyla seçenek kimlikleri. Atlanan ve boş bırakılan sorular yer almaz. */
    val answers: Map<String, List<String>>,
    /** Son görünen ekran; akış daha yüklenirken kapatıldıysa `null`. */
    val lastScreenId: String?,
)

/** [Monaryo.presentFlow] sonucu. */
public sealed class FlowPresentationResult {
    /** Akış açıldı ve kapandı. */
    public class Finished internal constructor(public val result: FlowResult) : FlowPresentationResult()

    /** Akış indirilemedi ya da açılamadı; uygulama kendi ilk ekranıyla sürmelidir. */
    public class Error internal constructor(public val error: MonaryoException) : FlowPresentationResult()
}

/** [Monaryo.presentFlow] dinleyicisi; ana iş parçacığında tam bir kez çağrılır. */
public fun interface FlowPresentationListener {
    public fun onResult(result: FlowPresentationResult)
}

/** Bildirim izni sonucunu akışa iletir; herhangi bir iş parçacığından çağrılabilir, yalnız ilk çağrı geçerlidir. */
public fun interface FlowNotificationCompletion {
    /** @param granted İzin verildi mi. Akış her iki durumda da sürer. */
    public fun complete(granted: Boolean)
}

/** Akış seçenekleri. */
public class FlowOptions @JvmOverloads constructor(
    /**
     * `requestNotifications` eyleminde ana iş parçacığında çağrılır; izni uygulama ister ve sonucu
     * [FlowNotificationCompletion.complete] ile bildirir. [Activity] akışı gösteren etkinliktir
     * (`androidx.activity.ComponentActivity`). Verilmezse akış hemen sürer; SDK izin istemez.
     */
    public val onRequestNotifications: ((activity: Activity, completion: FlowNotificationCompletion) -> Unit)? = null,
    /** Bağlantı açma eylemi; verilmezse sistem tarayıcısı açılır. */
    public val onOpenUrl: ((url: String) -> Unit)? = null,
)
