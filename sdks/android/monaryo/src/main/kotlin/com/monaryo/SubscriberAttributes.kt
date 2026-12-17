package com.monaryo

/** Rezerve abone öznitelik anahtarları (sözleşme bölüm 3.5). */
public object SubscriberAttributeKeys {
    public const val EMAIL: String = "\$email"
    public const val DISPLAY_NAME: String = "\$displayName"
    public const val PHONE_NUMBER: String = "\$phoneNumber"
    public const val APNS_TOKENS: String = "\$apnsTokens"
    public const val FCM_TOKENS: String = "\$fcmTokens"
    public const val IDFA: String = "\$idfa"
    public const val IDFV: String = "\$idfv"
    public const val GPS_AD_ID: String = "\$gpsAdId"
    public const val ATT_CONSENT_STATUS: String = "\$attConsentStatus"
    /** Satın alma bilgisinin iade incelemesi için Apple ile paylaşılmasına izin: `"true"` ya da `"false"`. */
    public const val REFUND_DATA_CONSENT: String = "\$refundDataConsent"

    /** İstemcinin gönderebileceği bütün rezerve anahtarlar. `$ip` bu listede yoktur; SDK onu göndermez. */
    @JvmField
    public val RESERVED: Set<String> = setOf(
        EMAIL, DISPLAY_NAME, PHONE_NUMBER, APNS_TOKENS, FCM_TOKENS, IDFA, IDFV, GPS_AD_ID, ATT_CONSENT_STATUS,
        REFUND_DATA_CONSENT,
    )
}

/** `setAttributes` sonucu (`POST /sdk/v1/subscribers/{appUserId}/attributes` yanıtı). */
public data class SetAttributesResult(
    /** Yazılan (eklenen ya da değiştirilen) öznitelik sayısı. */
    val updated: Int,
    /** Silinen öznitelik sayısı. */
    val deleted: Int,
    /** Sunucunun saklamadığı anahtarlar (ör. `$ip`). */
    val ignored: List<String>,
)
