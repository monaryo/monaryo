package com.monaryo.kmp.internal

import com.monaryo.kmp.MonaryoErrorCode
import com.monaryo.kmp.MonaryoException
import kotlin.io.encoding.Base64
import kotlin.io.encoding.ExperimentalEncodingApi

/**
 * İstemci tarafı doğrulamalar (sözleşme bölüm 1, 2, 3.5). Kurallar Unity, React Native ve Capacitor
 * sarmalayıcılarıyla aynıdır; hata yerel köprüye ya da ağa gitmeden tek tip kodla döner.
 */
internal object Validation {
    private val CURRENCY = Regex("[A-Z]{3}")
    /** İstemcinin gönderebileceği rezerve anahtarlar. `$ip` bilinçli olarak yoktur. */
    val reservedAttributeKeys: Set<String> = setOf(
        "\$email", "\$displayName", "\$phoneNumber", "\$apnsTokens", "\$fcmTokens", "\$idfa", "\$idfv", "\$gpsAdId",
        "\$attConsentStatus", "\$refundDataConsent",
    )

    const val ANONYMOUS_PREFIX: String = "\$anon:"
    const val MAX_ATTRIBUTE_VALUE_LENGTH: Int = 500
    const val MAX_ATTRIBUTES_PER_REQUEST: Int = 50
    private const val SIGNING_PUBLIC_KEY_LENGTH = 32

    private val customAttributeKey = Regex("^[A-Za-z][A-Za-z0-9_.-]{0,39}$")
    private val appUserIdPattern = Regex("^[A-Za-z0-9._:@-]{1,128}$")
    private val flowIdPattern = Regex("^[a-z][a-z0-9-]{1,62}$")
    private val baseUrlPattern = Regex("^https?://[^\\s/?#]+[^\\s]*$", RegexOption.IGNORE_CASE)

    fun apiKey(apiKey: String): String {
        if (apiKey.isBlank()) throw configuration(MonaryoErrorCode.CONFIGURATION_ERROR, "apiKey zorunludur.")
        if (apiKey.trim().startsWith("msk_")) {
            throw configuration(
                MonaryoErrorCode.SECRET_KEY_NOT_ALLOWED,
                "gizli anahtar (msk_) mobil uygulamada kullanılamaz; herkese açık anahtar (mpk_) kullanın.",
            )
        }
        if (apiKey != apiKey.trim() || !apiKey.startsWith("mpk_") || apiKey.length <= 4) {
            throw configuration(
                MonaryoErrorCode.INVALID_API_KEY,
                "geçersiz API anahtarı; 'mpk_' ile başlayan herkese açık anahtar bekleniyor.",
            )
        }
        return apiKey
    }

    /** Akış kimliğini doğrular (sözleşme 3.13: küçük harfle başlar; küçük harf, rakam ve tire; 2-63 karakter). */
    fun flowId(flowId: String): String {
        if (!flowIdPattern.matches(flowId)) {
            throw MonaryoException(
                MonaryoErrorCode.VALIDATION_FAILED,
                "Monaryo: akış kimliği geçersiz (küçük harfle başlamalı; küçük harf, rakam ve tire içerebilir).",
                fields = mapOf("flowId" to "invalid"),
            )
        }
        return flowId
    }

    /** Yerleşim anahtarını doğrular; `null` yerleşimsiz istek demektir. */
    fun placement(placement: String?): String? {
        if (placement != null && placement.isBlank()) {
            throw MonaryoException(
                MonaryoErrorCode.VALIDATION_FAILED,
                "Monaryo: yerleşim anahtarı boş olamaz.",
                fields = mapOf("placement" to "required"),
            )
        }
        return placement
    }

    private val webRedemptionParameter = Regex("[?&#]monaryo_code=([^&#]*)")

    /** Elle yazılan kodu olduğu gibi, uygulamayı açan adresten `monaryo_code` değerini alır; biçimini sunucu doğrular (3.16). */
    fun webRedemptionCode(codeOrUrl: String): String {
        val text = codeOrUrl.trim()
        val code = webRedemptionParameter.find(text)?.groupValues?.get(1) ?: if ("://" in text) "" else text
        if (code.isEmpty()) {
            throw MonaryoException(
                MonaryoErrorCode.VALIDATION_FAILED,
                "Monaryo: kullanma kodu bulunamadı.",
                fields = mapOf("code" to "required"),
            )
        }
        return code
    }

    /** Gözlemci kipi kaydı: iOS işlem kimliği, Android satın alma jetonu ister. */
    fun recordPurchase(platform: String, productId: String, transactionId: String?, purchaseToken: String?) {
        val fields = buildMap {
            if (productId.isBlank()) put("productId", "required")
            if (platform == "ios" && transactionId.isNullOrBlank()) put("transactionId", "required")
            if (platform == "android" && purchaseToken.isNullOrBlank()) put("purchaseToken", "required")
        }
        if (fields.isNotEmpty()) {
            throw MonaryoException(
                MonaryoErrorCode.VALIDATION_FAILED,
                "Monaryo: recordPurchase için eksik değer: ${fields.keys.joinToString()}",
                fields = fields,
            )
        }
    }

    /** Gözlemci kipindeki Amazon kaydı: fiyat ve para birimi birlikte verilir (sözleşme 3.12). */
    fun recordAmazonPurchase(receiptId: String, amazonUserId: String, priceMicros: Long?, currency: String?) {
        val fields = buildMap {
            if (receiptId.isBlank()) put("receiptId", "required")
            if (amazonUserId.isBlank()) put("amazonUserId", "required")
            if (priceMicros != null && priceMicros < 0) put("priceMicros", "invalid_value")
            if (priceMicros == null && currency != null) put("priceMicros", "required")
            if (currency != null && !CURRENCY.matches(currency)) put("currency", "invalid_value")
            if (currency == null && priceMicros != null) put("currency", "required")
        }
        if (fields.isNotEmpty()) {
            throw MonaryoException(
                MonaryoErrorCode.VALIDATION_FAILED,
                "Monaryo: recordAmazonPurchase için geçersiz değer: ${fields.keys.joinToString()}",
                fields = fields,
            )
        }
    }

    /** Temel adresi doğrular; yalnız http(s). Sondaki `/` kaldırılır. `null` varsayılan adres demektir. */
    fun baseUrl(baseUrl: String?): String? {
        if (baseUrl == null) return null
        val trimmed = baseUrl.trim()
        if (!baseUrlPattern.matches(trimmed)) {
            throw configuration(
                MonaryoErrorCode.CONFIGURATION_ERROR,
                "baseUrl http:// ya da https:// ile başlayan geçerli bir adres olmalıdır.",
            )
        }
        return trimmed.trimEnd('/')
    }

    /** Geliştiricinin verdiği kimliği doğrular. `$anon:` önekli kimlikler SDK'ya aittir. */
    fun appUserId(appUserId: String): String {
        if (appUserId.startsWith(ANONYMOUS_PREFIX)) {
            throw configuration(
                MonaryoErrorCode.INVALID_APP_USER_ID,
                "'\$anon:' önekli kimlikler SDK tarafından üretilir; logIn/configure ile verilemez.",
            )
        }
        if (!appUserIdPattern.matches(appUserId)) {
            throw configuration(
                MonaryoErrorCode.INVALID_APP_USER_ID,
                "appUserId 1–128 karakter olmalı ve yalnız [A-Za-z0-9._:@-] içermelidir.",
            )
        }
        return appUserId
    }

    fun productIds(ids: Collection<String>): List<String> {
        if (ids.any { it.isBlank() }) {
            throw configuration(
                MonaryoErrorCode.CONFIGURATION_ERROR,
                "androidConsumableProductIds boş olmayan metinlerden oluşmalıdır.",
            )
        }
        return ids.distinct()
    }

    /**
     * Gömülü Ed25519 açık anahtarlarını doğrular: her biri 32 baytlık anahtarın standart base64 biçimi olmalıdır.
     * Boşluklar kırpılır, yinelenenler atılır.
     */
    @OptIn(ExperimentalEncodingApi::class)
    fun signingPublicKeys(keys: Collection<String>): List<String> {
        val result = LinkedHashSet<String>()
        for (key in keys) {
            val trimmed = key.trim()
            val decoded = try {
                Base64.Default.decode(trimmed)
            } catch (_: IllegalArgumentException) {
                null
            }
            if (decoded?.size != SIGNING_PUBLIC_KEY_LENGTH) {
                throw configuration(
                    MonaryoErrorCode.CONFIGURATION_ERROR,
                    "signingPublicKeys: her anahtar 32 baytlık Ed25519 açık anahtarının standart base64 biçimi olmalıdır.",
                )
            }
            result.add(trimmed)
        }
        return result.toList()
    }

    /**
     * Öznitelikleri doğrular. `null` değer silme demektir. Hatalı anahtarlar [MonaryoException.fields] içinde
     * `validation_failed` ile döner.
     */
    fun attributes(attributes: Map<String, String?>): Map<String, String?> {
        if (attributes.isEmpty()) throw invalid(mapOf("attributes" to "required"), "en az bir öznitelik gerekli.")
        if (attributes.size > MAX_ATTRIBUTES_PER_REQUEST) {
            throw invalid(
                mapOf("attributes" to "too_many"),
                "tek çağrıda en çok $MAX_ATTRIBUTES_PER_REQUEST öznitelik gönderilebilir.",
            )
        }
        val fields = LinkedHashMap<String, String>()
        for ((key, value) in attributes) {
            if (key.startsWith("$")) {
                if (key !in reservedAttributeKeys) fields[key] = "unknown_reserved_key"
            } else if (!customAttributeKey.matches(key)) {
                fields[key] = "invalid_key"
            }
            if (value != null && codePointLength(value) > MAX_ATTRIBUTE_VALUE_LENGTH && key !in fields) {
                fields[key] = "too_long"
            }
        }
        if (fields.isNotEmpty()) throw invalid(fields, "geçersiz öznitelik: " + fields.keys.joinToString(", "))
        return attributes
    }

    private const val MAX_WALLET_AMOUNT = 1_000_000_000L
    private const val MAX_WALLET_PAGE_SIZE = 200

    // Başlık değeri olarak taşınabilen ve sunucunun kabul ettiği anahtar: 1–200 yazdırılabilir ASCII, uçlarda boşluk yok.
    private fun isIdempotencyKey(key: String): Boolean =
        key.length in 1..200 && key.all { it in ' '..'~' } && key.first() != ' ' && key.last() != ' '

    /** Harcama girdisini doğrular (sözleşme 3.10.2). */
    fun spend(currency: String, amount: Long, idempotencyKey: String) {
        rejectInvalidWalletRequest(
            buildList {
                if (currency.isBlank()) add("currency")
                if (amount !in 1..MAX_WALLET_AMOUNT) add("amount")
                if (!isIdempotencyKey(idempotencyKey)) add("Idempotency-Key")
            },
        )
    }

    /** Cüzdan geçmişi süzgeçlerini doğrular (sözleşme 3.10.3). */
    fun walletPage(currency: String?, limit: Int?, cursor: String?) {
        rejectInvalidWalletRequest(
            buildList {
                if (currency != null && currency.isBlank()) add("currency")
                if (limit != null && limit !in 1..MAX_WALLET_PAGE_SIZE) add("limit")
                if (cursor != null && cursor.isBlank()) add("cursor")
            },
        )
    }

    private fun rejectInvalidWalletRequest(names: List<String>) {
        if (names.isNotEmpty()) {
            throw invalid(names.associateWith { "invalid" }, "geçersiz cüzdan isteği: " + names.joinToString(", "))
        }
    }

    /** Karakter sayısı UTF-16 birimi değil kod noktası olarak sayılır (sunucu ve diğer SDK'larla aynı). */
    private fun codePointLength(value: String): Int {
        var count = 0
        var index = 0
        while (index < value.length) {
            if (value[index].isHighSurrogate() && index + 1 < value.length && value[index + 1].isLowSurrogate()) index++
            index++
            count++
        }
        return count
    }

    private fun configuration(code: String, message: String): MonaryoException = MonaryoException(code, "Monaryo: $message")

    private fun invalid(fields: Map<String, String>, message: String): MonaryoException =
        MonaryoException(MonaryoErrorCode.VALIDATION_FAILED, "Monaryo: $message", fields = fields)
}
