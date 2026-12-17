package com.monaryo

/** Paywall olay türleri (sözleşme 3.6); [Monaryo.trackPaywallEvent]. */
public enum class PaywallEventType(
    /** API'deki adı. */
    public val value: String,
) {
    /** Paywall ekranda göründü. */
    PAYWALL_IMPRESSION("paywall_impression"),

    /** Kullanıcı satın almadan kapattı. */
    PAYWALL_CLOSE("paywall_close"),

    /** CTA ile satın alma akışı başladı; `packageId` zorunludur. */
    PURCHASE_STARTED("purchase_started");

    internal companion object {
        fun fromValue(value: String?): PaywallEventType? = entries.firstOrNull { it.value == value }
    }
}
