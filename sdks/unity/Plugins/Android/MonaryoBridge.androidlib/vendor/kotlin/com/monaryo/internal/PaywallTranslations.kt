// sdks/i18n/generate.mjs üretti; elle düzenlemeyin. Kaynak: sdks/i18n/messages/<dil>.json.
package com.monaryo.internal

/** [PaywallSdkStrings] tablosunda elle yazılmamış dillerin metinleri; dil yoksa `null`. */
internal object PaywallTranslations {
    fun strings(language: String): PaywallSdkStrings? = when (language) {
        "he" -> PaywallSdkStrings.translated(
            names = listOf("יום", "שבוע", "חודש", "שנה"),
            forms = PluralForms(
                language = "he",
                other = listOf("{count} ימים", "{count} שבועות", "{count} חודשים", "{count} שנים"),
                one = listOf("יום אחד", "שבוע אחד", "חודש אחד", "שנה אחת"),
                two = listOf("יומיים", "שבועיים", "חודשיים", "שנתיים"),
            ),
            purchaseFailed = "לא ניתן היה להשלים את הרכישה. יש לנסות שוב.",
            restoreFailed = "לא ניתן היה לשחזר את הרכישות. יש לנסות שוב.",
            processing = "בעיבוד",
            playVideo = "הפעלת הסרטון",
            pauseVideo = "השהיית הסרטון",
            surveySkip = "דילוג",
        )
        "pl" -> PaywallSdkStrings.translated(
            names = listOf("dzień", "tydzień", "miesiąc", "rok"),
            forms = PluralForms(
                language = "pl",
                other = listOf("{count} dni", "{count} tygodni", "{count} miesięcy", "{count} lat"),
                few = listOf("{count} dni", "{count} tygodnie", "{count} miesiące", "{count} lata"),
            ),
            purchaseFailed = "Nie udało się dokończyć zakupu. Spróbuj ponownie.",
            restoreFailed = "Nie udało się przywrócić zakupów. Spróbuj ponownie.",
            processing = "Przetwarzanie",
            playVideo = "Odtwórz wideo",
            pauseVideo = "Wstrzymaj wideo",
            surveySkip = "Pomiń",
        )
        "uk" -> PaywallSdkStrings.translated(
            names = listOf("день", "тиждень", "місяць", "рік"),
            forms = PluralForms(
                language = "uk",
                other = listOf("{count} днів", "{count} тижнів", "{count} місяців", "{count} років"),
                one = listOf("{count} день", "{count} тиждень", "{count} місяць", "{count} рік"),
                few = listOf("{count} дні", "{count} тижні", "{count} місяці", "{count} роки"),
            ),
            purchaseFailed = "Не вдалося завершити покупку. Спробуйте ще раз.",
            restoreFailed = "Не вдалося відновити покупки. Спробуйте ще раз.",
            processing = "Обробка",
            playVideo = "Відтворити відео",
            pauseVideo = "Призупинити відео",
            surveySkip = "Пропустити",
        )
        "ro" -> PaywallSdkStrings.translated(
            names = listOf("zi", "săptămână", "lună", "an"),
            forms = PluralForms(
                language = "ro",
                other = listOf("{count} de zile", "{count} de săptămâni", "{count} de luni", "{count} de ani"),
                one = listOf("1 zi", "1 săptămână", "1 lună", "1 an"),
                few = listOf("{count} zile", "{count} săptămâni", "{count} luni", "{count} ani"),
            ),
            purchaseFailed = "Achiziția nu a putut fi finalizată. Încearcă din nou.",
            restoreFailed = "Achizițiile tale nu au putut fi restaurate. Încearcă din nou.",
            processing = "Se procesează",
            playVideo = "Redă videoclipul",
            pauseVideo = "Pune videoclipul pe pauză",
            surveySkip = "Omite",
        )
        "cs" -> PaywallSdkStrings.translated(
            names = listOf("den", "týden", "měsíc", "rok"),
            forms = PluralForms(
                language = "cs",
                other = listOf("{count} dní", "{count} týdnů", "{count} měsíců", "{count} let"),
                few = listOf("{count} dny", "{count} týdny", "{count} měsíce", "{count} roky"),
            ),
            purchaseFailed = "Nákup se nepodařilo dokončit. Zkuste to znovu.",
            restoreFailed = "Nákupy se nepodařilo obnovit. Zkuste to znovu.",
            processing = "Zpracování",
            playVideo = "Přehrát video",
            pauseVideo = "Pozastavit video",
            surveySkip = "Přeskočit",
        )
        "hu" -> PaywallSdkStrings.translated(
            names = listOf("nap", "hét", "hónap", "év"),
            forms = PluralForms(
                language = "hu",
                other = listOf("{count} nap", "{count} hét", "{count} hónap", "{count} év"),
            ),
            purchaseFailed = "A vásárlást nem sikerült befejezni. Próbáld újra.",
            restoreFailed = "Nem sikerült visszaállítani a vásárlásaidat. Próbáld újra.",
            processing = "Feldolgozás",
            playVideo = "Videó lejátszása",
            pauseVideo = "Videó szüneteltetése",
            surveySkip = "Kihagyás",
        )
        "el" -> PaywallSdkStrings.translated(
            names = listOf("ημέρα", "εβδομάδα", "μήνας", "έτος"),
            forms = PluralForms(
                language = "el",
                other = listOf("{count} ημέρες", "{count} εβδομάδες", "{count} μήνες", "{count} έτη"),
            ),
            purchaseFailed = "Δεν ήταν δυνατή η ολοκλήρωση της αγοράς. Δοκιμάστε ξανά.",
            restoreFailed = "Δεν ήταν δυνατή η επαναφορά των αγορών σας. Δοκιμάστε ξανά.",
            processing = "Επεξεργασία",
            playVideo = "Αναπαραγωγή βίντεο",
            pauseVideo = "Παύση βίντεο",
            surveySkip = "Παράλειψη",
        )
        "bg" -> PaywallSdkStrings.translated(
            names = listOf("ден", "седмица", "месец", "година"),
            forms = PluralForms(
                language = "bg",
                other = listOf("{count} дни", "{count} седмици", "{count} месеца", "{count} години"),
            ),
            purchaseFailed = "Покупката не можа да бъде завършена. Опитайте отново.",
            restoreFailed = "Покупките ви не можаха да бъдат възстановени. Опитайте отново.",
            processing = "Обработва се",
            playVideo = "Пускане на видеото",
            pauseVideo = "Пауза на видеото",
            surveySkip = "Пропусни",
        )
        "sv" -> PaywallSdkStrings.translated(
            names = listOf("dag", "vecka", "månad", "år"),
            forms = PluralForms(
                language = "sv",
                other = listOf("{count} dagar", "{count} veckor", "{count} månader", "{count} år"),
            ),
            purchaseFailed = "Köpet kunde inte slutföras. Försök igen.",
            restoreFailed = "Det gick inte att återställa dina köp. Försök igen.",
            processing = "Bearbetar",
            playVideo = "Spela upp video",
            pauseVideo = "Pausa video",
            surveySkip = "Hoppa över",
        )
        "da" -> PaywallSdkStrings.translated(
            names = listOf("dag", "uge", "måned", "år"),
            forms = PluralForms(
                language = "da",
                other = listOf("{count} dage", "{count} uger", "{count} måneder", "{count} år"),
            ),
            purchaseFailed = "Købet kunne ikke gennemføres. Prøv igen.",
            restoreFailed = "Dine køb kunne ikke gendannes. Prøv igen.",
            processing = "Behandler",
            playVideo = "Afspil video",
            pauseVideo = "Sæt video på pause",
            surveySkip = "Spring over",
        )
        "nb" -> PaywallSdkStrings.translated(
            names = listOf("dag", "uke", "måned", "år"),
            forms = PluralForms(
                language = "nb",
                other = listOf("{count} dager", "{count} uker", "{count} måneder", "{count} år"),
            ),
            purchaseFailed = "Kjøpet kunne ikke fullføres. Prøv igjen.",
            restoreFailed = "Kunne ikke gjenopprette kjøpene dine. Prøv igjen.",
            processing = "Behandler",
            playVideo = "Spill av video",
            pauseVideo = "Sett video på pause",
            surveySkip = "Hopp over",
        )
        "fi" -> PaywallSdkStrings.translated(
            names = listOf("päivä", "viikko", "kuukausi", "vuosi"),
            forms = PluralForms(
                language = "fi",
                other = listOf("{count} päivää", "{count} viikkoa", "{count} kuukautta", "{count} vuotta"),
            ),
            purchaseFailed = "Ostoa ei voitu viimeistellä. Yritä uudelleen.",
            restoreFailed = "Ostoksiasi ei voitu palauttaa. Yritä uudelleen.",
            processing = "Käsitellään",
            playVideo = "Toista video",
            pauseVideo = "Keskeytä video",
            surveySkip = "Ohita",
        )
        "hi" -> PaywallSdkStrings.translated(
            names = listOf("दिन", "सप्ताह", "महीना", "साल"),
            forms = PluralForms(
                language = "hi",
                other = listOf("{count} दिन", "{count} सप्ताह", "{count} महीने", "{count} साल"),
            ),
            purchaseFailed = "ख़रीदारी पूरी नहीं हो सकी। कृपया फिर से कोशिश करें।",
            restoreFailed = "आपकी ख़रीदारियाँ पुनर्स्थापित नहीं हो सकीं। कृपया फिर से कोशिश करें।",
            processing = "प्रोसेस हो रहा है",
            playVideo = "वीडियो चलाएँ",
            pauseVideo = "वीडियो रोकें",
            surveySkip = "छोड़ें",
        )
        "id" -> PaywallSdkStrings.translated(
            names = listOf("hari", "minggu", "bulan", "tahun"),
            forms = PluralForms(
                language = "id",
                other = listOf("{count} hari", "{count} minggu", "{count} bulan", "{count} tahun"),
            ),
            purchaseFailed = "Pembelian tidak dapat diselesaikan. Silakan coba lagi.",
            restoreFailed = "Pembelian Anda tidak dapat dipulihkan. Silakan coba lagi.",
            processing = "Memproses",
            playVideo = "Putar video",
            pauseVideo = "Jeda video",
            surveySkip = "Lewati",
        )
        "vi" -> PaywallSdkStrings.translated(
            names = listOf("ngày", "tuần", "tháng", "năm"),
            forms = PluralForms(
                language = "vi",
                other = listOf("{count} ngày", "{count} tuần", "{count} tháng", "{count} năm"),
            ),
            purchaseFailed = "Không thể hoàn tất giao dịch mua. Vui lòng thử lại.",
            restoreFailed = "Không thể khôi phục giao dịch mua của bạn. Vui lòng thử lại.",
            processing = "Đang xử lý",
            playVideo = "Phát video",
            pauseVideo = "Tạm dừng video",
            surveySkip = "Bỏ qua",
        )
        "th" -> PaywallSdkStrings.translated(
            names = listOf("วัน", "สัปดาห์", "เดือน", "ปี"),
            forms = PluralForms(
                language = "th",
                other = listOf("{count} วัน", "{count} สัปดาห์", "{count} เดือน", "{count} ปี"),
            ),
            purchaseFailed = "ซื้อไม่สำเร็จ โปรดลองอีกครั้ง",
            restoreFailed = "กู้คืนรายการซื้อของคุณไม่ได้ โปรดลองอีกครั้ง",
            processing = "กำลังดำเนินการ",
            playVideo = "เล่นวิดีโอ",
            pauseVideo = "หยุดวิดีโอชั่วคราว",
            surveySkip = "ข้าม",
        )
        "az" -> PaywallSdkStrings.translated(
            names = listOf("gün", "həftə", "ay", "il"),
            forms = PluralForms(
                language = "az",
                other = listOf("{count} gün", "{count} həftə", "{count} ay", "{count} il"),
            ),
            purchaseFailed = "Satınalma tamamlanmadı. Yenidən cəhd edin.",
            restoreFailed = "Satınalmalarınız bərpa edilmədi. Yenidən cəhd edin.",
            processing = "Emal olunur",
            playVideo = "Videonu oxut",
            pauseVideo = "Videonu dayandır",
            surveySkip = "Keç",
        )
        else -> null
    }
}
