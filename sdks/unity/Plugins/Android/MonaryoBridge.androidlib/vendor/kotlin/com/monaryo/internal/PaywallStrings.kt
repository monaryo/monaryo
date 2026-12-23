package com.monaryo.internal

import java.util.Locale

/** ISO 8601 süre birimleri. */
internal enum class PeriodUnit { DAY, WEEK, MONTH, YEAR }

/** Tek birime indirgenmiş süre; örn. `P3M` → 3 ay. */
internal data class BillingPeriod(val count: Int, val unit: PeriodUnit) {
    /** Yaklaşık ay karşılığı (aylık fiyat hesabı için). */
    val months: Double
        get() = when (unit) {
            PeriodUnit.YEAR -> count * 12.0
            PeriodUnit.MONTH -> count.toDouble()
            PeriodUnit.WEEK -> count * 12.0 / 52.0
            PeriodUnit.DAY -> count * 12.0 / 365.0
        }

    /** Yaklaşık gün karşılığı (deneme süresi için). */
    val days: Int
        get() = when (unit) {
            PeriodUnit.YEAR -> count * 365
            PeriodUnit.MONTH -> count * 30
            PeriodUnit.WEEK -> count * 7
            PeriodUnit.DAY -> count
        }

    companion object {
        private val PATTERN = Regex("""^P(?:(\d+)Y)?(?:(\d+)M)?(?:(\d+)W)?(?:(\d+)D)?$""")

        /** Play'in döndürdüğü ISO 8601 süresini (`P1Y`, `P6M`, `P1W`, `P7D`) çözer; çözülemezse `null`. */
        fun parse(value: String?): BillingPeriod? {
            val m = PATTERN.matchEntire(value?.trim().orEmpty()) ?: return null
            val (y, mo, w, d) = m.destructured.toList().map { it.toIntOrNull() ?: 0 }
            return when {
                y > 0 && mo == 0 && w == 0 && d == 0 -> BillingPeriod(y, PeriodUnit.YEAR)
                (y > 0 || mo > 0) && w == 0 && d == 0 -> BillingPeriod(y * 12 + mo, PeriodUnit.MONTH)
                w > 0 && d == 0 && y == 0 && mo == 0 -> BillingPeriod(w, PeriodUnit.WEEK)
                y == 0 && mo == 0 && (w > 0 || d > 0) -> BillingPeriod(w * 7 + d, PeriodUnit.DAY)
                else -> null
            }
        }
    }
}

/**
 * SDK'nın kendi ürettiği paywall metinleri (dönem adları ve hata iletisi). Paywall belgesindeki metinler
 * belgeden gelir; bu tablo yalnız mağaza verisinden türetilen ve belgede bulunmayan metinleri karşılar.
 * Seçilen paywall yerel ayarının diliyle eşleşir; tabloda olmayan dil İngilizceye düşer.
 */
internal class PaywallSdkStrings private constructor(
    private val singular: Map<PeriodUnit, String>,
    private val plural: (Int, PeriodUnit) -> String,
    /** Satın alma ya da geri yükleme başarısız olduğunda gösterilen genel ileti. */
    val purchaseFailed: String,
    /** Geri yüklenecek satın alma bulunamadığında ya da geri yükleme başarısız olduğunda gösterilen ileti. */
    val restoreFailed: String,
    /** İşlem sürerken ilerleme göstergesinin erişilebilirlik etiketi. */
    val processing: String,
    /** Video düğmesinin erişilebilirlik etiketleri. */
    val playVideo: String,
    val pauseVideo: String,
    /** Çıkış anketindeki "Geç" düğmesi. */
    val surveySkip: String,
    /** "1 gün"; [period] tek birimde sayıyı yazmadığından geri sayım için ayrıdır. */
    private val oneDay: String,
) {
    /** Geri sayımın gün bölümü; sayı her zaman yazılır. */
    fun days(count: Int): String = if (count == 1) oneDay else plural(count, PeriodUnit.DAY)

    /** `P1Y` → "yıl", `P3M` → "3 ay". */
    fun period(period: BillingPeriod): String =
        if (period.count == 1) singular.getValue(period.unit) else plural(period.count, period.unit)

    companion object {
        fun forLanguage(language: String): PaywallSdkStrings {
            val supported = SdkLanguage.match(language) ?: SdkLanguage.FALLBACK
            return TABLE[supported] ?: PaywallTranslations.strings(supported) ?: TABLE.getValue(SdkLanguage.FALLBACK)
        }

        /** [PaywallTranslations] satırları için; çoğul çekim [forms] ile seçilir. */
        fun translated(
            names: List<String>,
            forms: PluralForms,
            purchaseFailed: String,
            restoreFailed: String,
            processing: String,
            playVideo: String,
            pauseVideo: String,
            surveySkip: String,
        ) = PaywallSdkStrings(
            singular = PeriodUnit.entries.zip(names).toMap(),
            plural = forms::format,
            purchaseFailed = purchaseFailed,
            restoreFailed = restoreFailed,
            processing = processing,
            playVideo = playVideo,
            pauseVideo = pauseVideo,
            surveySkip = surveySkip,
            oneDay = forms.one?.let { forms.format(1, PeriodUnit.DAY) } ?: "1 ${names[PeriodUnit.DAY.ordinal]}",
        )

        private fun simple(
            singular: List<String>,
            plural: List<String>,
            purchaseFailed: String,
            restoreFailed: String,
            processing: String,
            playVideo: String,
            pauseVideo: String,
            surveySkip: String,
            oneDay: String,
        ) = PaywallSdkStrings(
            singular = PeriodUnit.entries.zip(singular).toMap(),
            plural = { n, unit -> plural[unit.ordinal].format(Locale.ROOT, n) },
            purchaseFailed = purchaseFailed,
            restoreFailed = restoreFailed,
            processing = processing,
            playVideo = playVideo,
            pauseVideo = pauseVideo,
            surveySkip = surveySkip,
            oneDay = oneDay,
        )

        // Birim sırası: DAY, WEEK, MONTH, YEAR.
        private val TABLE: Map<String, PaywallSdkStrings> = mapOf(
            "en" to simple(
                listOf("day", "week", "month", "year"),
                listOf("%d days", "%d weeks", "%d months", "%d years"),
                "The purchase could not be completed. Please try again.",
                "Purchases could not be restored. Please try again.",
                "Processing",
                "Play video",
                "Pause video",
                "Skip",
                "1 day",
            ),
            "tr" to simple(
                listOf("gün", "hafta", "ay", "yıl"),
                listOf("%d gün", "%d hafta", "%d ay", "%d yıl"),
                "Satın alma tamamlanamadı. Lütfen tekrar deneyin.",
                "Satın alımlar geri yüklenemedi. Lütfen tekrar deneyin.",
                "İşleniyor",
                "Videoyu oynat",
                "Videoyu duraklat",
                "Geç",
                "1 gün",
            ),
            "de" to simple(
                listOf("Tag", "Woche", "Monat", "Jahr"),
                listOf("%d Tage", "%d Wochen", "%d Monate", "%d Jahre"),
                "Der Kauf konnte nicht abgeschlossen werden. Bitte versuche es erneut.",
                "Käufe konnten nicht wiederhergestellt werden. Bitte versuche es erneut.",
                "Wird verarbeitet",
                "Video abspielen",
                "Video pausieren",
                "Überspringen",
                "1 Tag",
            ),
            "fr" to simple(
                listOf("jour", "semaine", "mois", "an"),
                listOf("%d jours", "%d semaines", "%d mois", "%d ans"),
                "L’achat n’a pas pu être finalisé. Veuillez réessayer.",
                "Les achats n’ont pas pu être restaurés. Veuillez réessayer.",
                "Traitement en cours",
                "Lire la vidéo",
                "Mettre la vidéo en pause",
                "Passer",
                "1 jour",
            ),
            "es" to simple(
                listOf("día", "semana", "mes", "año"),
                listOf("%d días", "%d semanas", "%d meses", "%d años"),
                "No se pudo completar la compra. Inténtalo de nuevo.",
                "No se pudieron restaurar las compras. Inténtalo de nuevo.",
                "Procesando",
                "Reproducir vídeo",
                "Pausar vídeo",
                "Omitir",
                "1 día",
            ),
            "it" to simple(
                listOf("giorno", "settimana", "mese", "anno"),
                listOf("%d giorni", "%d settimane", "%d mesi", "%d anni"),
                "Impossibile completare l’acquisto. Riprova.",
                "Impossibile ripristinare gli acquisti. Riprova.",
                "Elaborazione in corso",
                "Riproduci video",
                "Metti in pausa il video",
                "Salta",
                "1 giorno",
            ),
            "pt" to simple(
                listOf("dia", "semana", "mês", "ano"),
                listOf("%d dias", "%d semanas", "%d meses", "%d anos"),
                "Não foi possível concluir a compra. Tente novamente.",
                "Não foi possível restaurar as compras. Tente novamente.",
                "Processando",
                "Reproduzir vídeo",
                "Pausar vídeo",
                "Pular",
                "1 dia",
            ),
            "nl" to simple(
                listOf("dag", "week", "maand", "jaar"),
                listOf("%d dagen", "%d weken", "%d maanden", "%d jaar"),
                "De aankoop kon niet worden voltooid. Probeer het opnieuw.",
                "Aankopen konden niet worden hersteld. Probeer het opnieuw.",
                "Bezig met verwerken",
                "Video afspelen",
                "Video pauzeren",
                "Overslaan",
                "1 dag",
            ),
            // Rusçada çoğul çekim kuralı yerine kısaltmalar kullanılır (sayıdan bağımsız doğru biçim).
            "ru" to simple(
                listOf("день", "неделя", "месяц", "год"),
                listOf("%d дн.", "%d нед.", "%d мес.", "%d г."),
                "Не удалось завершить покупку. Повторите попытку.",
                "Не удалось восстановить покупки. Повторите попытку.",
                "Обработка",
                "Воспроизвести видео",
                "Приостановить видео",
                "Пропустить",
                "1 дн.",
            ),
            "ja" to simple(
                listOf("日", "週", "月", "年"),
                listOf("%d日", "%d週間", "%dか月", "%d年"),
                "購入を完了できませんでした。もう一度お試しください。",
                "購入を復元できませんでした。もう一度お試しください。",
                "処理中",
                "動画を再生",
                "動画を一時停止",
                "スキップ",
                "1日",
            ),
            "zh" to simple(
                listOf("天", "周", "月", "年"),
                listOf("%d天", "%d周", "%d个月", "%d年"),
                "无法完成购买，请重试。",
                "无法恢复购买，请重试。",
                "正在处理",
                "播放视频",
                "暂停视频",
                "跳过",
                "1天",
            ),
            "ko" to simple(
                listOf("일", "주", "월", "년"),
                listOf("%d일", "%d주", "%d개월", "%d년"),
                "구매를 완료할 수 없습니다. 다시 시도해 주세요.",
                "구매를 복원할 수 없습니다. 다시 시도해 주세요.",
                "처리 중",
                "동영상 재생",
                "동영상 일시중지",
                "건너뛰기",
                "1일",
            ),
            "ar" to PaywallSdkStrings(
                singular = mapOf(
                    PeriodUnit.DAY to "يوم",
                    PeriodUnit.WEEK to "أسبوع",
                    PeriodUnit.MONTH to "شهر",
                    PeriodUnit.YEAR to "سنة",
                ),
                plural = ::arabicPlural,
                purchaseFailed = "تعذّر إكمال عملية الشراء. يُرجى المحاولة مرة أخرى.",
                restoreFailed = "تعذّرت استعادة المشتريات. يُرجى المحاولة مرة أخرى.",
                processing = "جارٍ المعالجة",
                playVideo = "تشغيل الفيديو",
                pauseVideo = "إيقاف الفيديو مؤقتًا",
                surveySkip = "تخطٍّ",
                oneDay = "يوم واحد",
            ),
        )

        /** Arapça sayı uyumu: 2 ikil, 3–10 çoğul, 11 ve üzeri tekil (tenvinli) biçim. */
        private fun arabicPlural(n: Int, unit: PeriodUnit): String {
            val dual = mapOf(
                PeriodUnit.DAY to "يومان",
                PeriodUnit.WEEK to "أسبوعان",
                PeriodUnit.MONTH to "شهران",
                PeriodUnit.YEAR to "سنتان",
            )
            val few = mapOf(
                PeriodUnit.DAY to "أيام",
                PeriodUnit.WEEK to "أسابيع",
                PeriodUnit.MONTH to "أشهر",
                PeriodUnit.YEAR to "سنوات",
            )
            val many = mapOf(
                PeriodUnit.DAY to "يومًا",
                PeriodUnit.WEEK to "أسبوعًا",
                PeriodUnit.MONTH to "شهرًا",
                PeriodUnit.YEAR to "سنة",
            )
            return when (n) {
                2 -> dual.getValue(unit)
                in 3..10 -> "$n ${few.getValue(unit)}"
                else -> "$n ${many.getValue(unit)}"
            }
        }
    }
}

/**
 * Sayılı dönem biçimleri; listeler [PeriodUnit] sırasındadır ve `{count}` yer tutucusu içerir. Dilin ayırmadığı
 * biçimler boş bırakılır, o durumda [other] kullanılır. Dönem sayıları tam sayı olduğundan kesirli kural yoktur.
 */
internal class PluralForms(
    private val language: String,
    private val other: List<String>,
    val one: List<String>? = null,
    private val two: List<String>? = null,
    private val few: List<String>? = null,
) {
    fun format(count: Int, unit: PeriodUnit): String {
        val forms = when {
            isOne(count) -> one
            count == 2 && two != null -> two
            isFew(count) -> few
            else -> null
        } ?: other
        return forms[unit.ordinal].replace("{count}", count.toString())
    }

    private fun isOne(count: Int): Boolean =
        if (language == "uk") count % 10 == 1 && count % 100 != 11 else count == 1

    private fun isFew(count: Int): Boolean = when (language) {
        "uk", "pl" -> count % 10 in 2..4 && count % 100 !in 12..14
        "cs" -> count in 2..4
        "ro" -> count == 0 || count % 100 in 1..19
        else -> false
    }
}
