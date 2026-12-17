package com.monaryo.amazon

import java.math.BigDecimal
import java.util.Currency
import java.util.Locale

/**
 * Amazon fiyatı yalnız biçimlendirilmiş metin olarak verir. Metinden tutar ve para birimi çıkarılır; kesin değilse `null`
 * döner, böylece yanlış tutar gösterilmez ve Monaryo'ya bildirilmez.
 */
@InternalMonaryoApi
public data class AmazonPrice(
    /** Birim × 1.000.000. */
    val micros: Long,
    /** ISO 4217. */
    val currency: String,
) {
    public companion object {
        private const val MICROS = 1_000_000L
        private val DOLLARS = setOf("USD", "CAD", "AUD", "NZD", "SGD", "HKD", "TWD", "MXN", "CLP", "COP", "ARS")
        private val SYMBOLS = mapOf(
            "€" to "EUR", "£" to "GBP", "₹" to "INR", "₺" to "TRY", "₩" to "KRW", "₽" to "RUB", "zł" to "PLN", "R$" to "BRL",
            "₫" to "VND", "₪" to "ILS", "฿" to "THB", "₱" to "PHP",
        )
        private val ISO_CODE = Regex("(?<![A-Za-z])[A-Z]{3}(?![A-Za-z])")
        private val NUMBER = Regex("""\d(?:[\d.,'’\s  ]*\d)?""")

        /** @param marketplace Müşterinin pazarı (ISO 3166-1 alfa-2). */
        public fun parse(formatted: String?, marketplace: String?): AmazonPrice? {
            val text = formatted?.trim().orEmpty()
            val number = NUMBER.findAll(text).singleOrNull()?.value ?: return null
            val currency = currencyOf(text, marketplace) ?: return null
            val amount = amountOf(number, currency.defaultFractionDigits.coerceAtLeast(0)) ?: return null
            val micros = amount.multiply(BigDecimal(MICROS))
            return runCatching { AmazonPrice(micros.longValueExact(), currency.currencyCode) }.getOrNull()
        }

        private fun currencyOf(text: String, marketplace: String?): Currency? {
            ISO_CODE.find(text)?.let { match -> runCatching { Currency.getInstance(match.value) }.getOrNull()?.let { return it } }
            SYMBOLS.entries.firstOrNull { it.key in text }?.let { return Currency.getInstance(it.value) }
            val local = marketplace?.takeIf { it.length == 2 }
                ?.let { runCatching { Currency.getInstance(Locale("", it.uppercase(Locale.ROOT))) }.getOrNull() }
                ?: return null
            // "$" ve "¥" birden çok para biriminde kullanılır; yalnız pazarın para birimiyle uyumluysa kabul edilir.
            return when {
                '$' in text -> local.takeIf { it.currencyCode in DOLLARS }
                '¥' in text || '￥' in text -> local.takeIf { it.currencyCode == "JPY" || it.currencyCode == "CNY" }
                else -> null
            }
        }

        private fun amountOf(number: String, fractionDigits: Int): BigDecimal? {
            val separators = number.filter { it == '.' || it == ',' }
            val last = separators.lastOrNull()
            val decimals = if (last == null) 0 else number.length - number.lastIndexOf(last) - 1
            // Son ayraç yalnız bir kez geçiyor ve ardından para biriminin kuruş hanesi kadar rakam geliyorsa ondalıktır.
            val isDecimal = last != null && fractionDigits > 0 && decimals == fractionDigits && separators.count { it == last } == 1
            if (last != null && !isDecimal && decimals != 3) return null
            val digits = number.filter { it in '0'..'9' }
            val value = digits.toBigDecimalOrNull() ?: return null
            return if (isDecimal) value.movePointLeft(decimals) else value
        }
    }
}

/** Amazon'un dönem adlarını ISO 8601 süresine çevirir. */
@InternalMonaryoApi
public object AmazonPeriod {
    private val ISO = mapOf(
        "weekly" to "P1W", "biweekly" to "P2W", "monthly" to "P1M", "bimonthly" to "P2M", "quarterly" to "P3M",
        "semiannual" to "P6M", "annual" to "P1Y",
    )

    /** Tanınmayan dönemde `null`. */
    public fun toIso(period: String?): String? = period?.trim()?.lowercase(Locale.ROOT)?.let(ISO::get)
}
