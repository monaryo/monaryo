package com.monaryo.internal

import androidx.compose.ui.unit.LayoutDirection
import com.monaryo.FlowComponent
import com.monaryo.FlowDocument
import com.monaryo.FlowScreen
import com.monaryo.PaywallPalette
import java.util.Locale

/** Akış belgesini çizime hazırlayan saf katman; yerel ayar, yazı yönü ve palet kuralları paywall ile aynıdır. */
internal class FlowRenderModel(private val document: FlowDocument, deviceLocales: List<Locale>) {
    val localeTag: String =
        PaywallRenderModel.resolveLocale(document.strings.keys, document.defaultLocale, deviceLocales)
    val layoutDirection: LayoutDirection = PaywallRenderModel.layoutDirectionFor(localeTag)

    private val selectedStrings = document.strings[localeTag].orEmpty()
    private val defaultStrings = document.strings[document.defaultLocale].orEmpty()

    fun palette(isDark: Boolean): PaywallPalette = if (isDark) document.theme.dark else document.theme.light

    /** Seçili yerel ayardaki metin; yoksa defaultLocale'deki metin. */
    fun text(key: String): String = selectedStrings[key] ?: defaultStrings[key].orEmpty()

    /** `altKey` yoksa `null` (dekoratif görsel; ekran okuyucu atlar). */
    fun altText(altKey: String?): String? = altKey?.let(::text)?.takeIf { it.isNotBlank() }

    fun progress(screenIndex: Int): Float = (screenIndex + 1f) / document.screens.size

    companion object {
        /** Sondaki art arda düğmeler altta sabit çizilir; öncesi kaydırılır. */
        fun pinnedButtons(screen: FlowScreen): List<FlowComponent.Button> =
            screen.components.takeLastWhile { it is FlowComponent.Button }.filterIsInstance<FlowComponent.Button>()
    }
}
