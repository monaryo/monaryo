package com.monaryo.kmp.internal

/** ISO 8601 zaman metnini (`2026-12-12T09:30:00Z`, kesirli saniye ve `±hh:mm` kaydırmasıyla) epoch milisaniyeye çevirir. */
internal object IsoDate {
    private val pattern = Regex(
        """^(\d{4})-(\d{2})-(\d{2})[Tt ](\d{2}):(\d{2}):(\d{2})(?:[.,](\d{1,9}))?(?:([Zz])|([+-])(\d{2}):?(\d{2}))$""",
    )

    /** Biçim geçersizse `null`. */
    fun parseMillis(text: String): Long? {
        val match = pattern.matchEntire(text.trim()) ?: return null
        val groups = match.groupValues
        val year = groups[1].toInt()
        val month = groups[2].toInt()
        val day = groups[3].toInt()
        val hour = groups[4].toInt()
        val minute = groups[5].toInt()
        val second = groups[6].toInt()
        if (month !in 1..12 || day !in 1..daysInMonth(year, month) || hour > 23 || minute > 59 || second > 60) return null
        val millis = groups[7].takeIf { it.isNotEmpty() }?.padEnd(3, '0')?.take(3)?.toInt() ?: 0
        var offsetMinutes = 0
        if (groups[8].isEmpty()) {
            val offsetHours = groups[10].toInt()
            val offsetRest = groups[11].toInt()
            if (offsetHours > 23 || offsetRest > 59) return null
            offsetMinutes = (offsetHours * 60 + offsetRest) * (if (groups[9] == "-") -1 else 1)
        }
        val seconds = daysFromCivil(year, month, day) * 86_400L + hour * 3_600L + minute * 60L + second - offsetMinutes * 60L
        return seconds * 1_000L + millis
    }

    private fun daysInMonth(year: Int, month: Int): Int = when (month) {
        2 -> if (year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)) 29 else 28
        4, 6, 9, 11 -> 30
        else -> 31
    }

    /** 1970-01-01'den itibaren gün sayısı (proleptik Gregoryen takvim; Howard Hinnant'ın algoritması). */
    private fun daysFromCivil(year: Int, month: Int, day: Int): Long {
        val y = (if (month <= 2) year - 1 else year).toLong()
        val era = (if (y >= 0) y else y - 399) / 400
        val yearOfEra = y - era * 400
        val dayOfYear = (153 * (month + (if (month > 2) -3 else 9)) + 2) / 5 + day - 1
        val dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }
}
