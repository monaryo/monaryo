package com.monaryo.internal

import com.google.crypto.tink.signature.Ed25519PublicKey
import com.google.crypto.tink.subtle.Base64
import com.google.crypto.tink.subtle.Ed25519Verify
import com.google.crypto.tink.util.Bytes
import com.monaryo.EntitlementVerificationMode
import com.monaryo.VerificationResult
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONException
import org.json.JSONObject
import java.security.GeneralSecurityException
import java.security.MessageDigest
import java.security.SecureRandom
import kotlin.math.abs

/** Yanıt imzası doğrulama anahtarı (sözleşme 3.7.1). */
internal class SigningKey(val keyId: String, val publicKey: ByteArray)

/** İmzalı yanıtların (sözleşme 3.7.2) ileti biçimi ve yardımcıları. */
internal object ResponseSignature {
    const val VERSION: String = "monaryo-sdk-signature-v1"
    const val HEADER_NONCE: String = "X-Monaryo-Nonce"
    const val HEADER_SIGNATURE: String = "X-Monaryo-Signature"
    const val HEADER_KEY_ID: String = "X-Monaryo-Signature-Key-Id"
    const val HEADER_TIMESTAMP: String = "X-Monaryo-Signature-Timestamp"
    const val KEYS_PATH: String = "/sdk/v1/keys"
    const val PUBLIC_KEY_LENGTH: Int = 32
    const val SIGNATURE_LENGTH: Int = 64

    /** Sözleşme 3.7.3: cihaz saati kayması toleransı. */
    const val MAX_CLOCK_SKEW_MILLIS: Long = 5 * 60 * 1000L

    private const val NONCE_BYTES = 16
    private val secureRandom = SecureRandom()

    /** Yedi satırlık imza iletisi; satırlar `\n` ile birleşir, sonda satır sonu yoktur. */
    fun message(
        keyId: String,
        nonce: String?,
        method: String,
        pathAndQuery: String,
        status: Int,
        timestamp: String,
        body: ByteArray,
    ): ByteArray = listOf(
        VERSION,
        keyId,
        nonce.orEmpty(),
        "${method.uppercase(java.util.Locale.ROOT)} $pathAndQuery",
        status.toString(),
        timestamp,
        sha256Hex(body),
    ).joinToString("\n").toByteArray(Charsets.UTF_8)

    fun sha256Hex(bytes: ByteArray): String = hex(MessageDigest.getInstance("SHA-256").digest(bytes))

    /** Anahtar kimliği: açık anahtarın SHA-256 özetinin ilk 8 baytı, küçük harf onaltılık. */
    fun keyId(publicKey: ByteArray): String =
        hex(MessageDigest.getInstance("SHA-256").digest(publicKey).copyOfRange(0, 8))

    /** En az 16 kriptografik rastgele bayt, standart base64 (sözleşme 3.7.2). */
    fun newNonce(): String {
        val bytes = ByteArray(NONCE_BYTES)
        secureRandom.nextBytes(bytes)
        return encodeBase64(bytes)
    }

    fun encodeBase64(bytes: ByteArray): String = Base64.encodeToString(bytes, Base64.NO_WRAP)

    /** Standart base64 çözümü; geçersiz girdide `null`. */
    fun decodeBase64(value: String): ByteArray? = try {
        Base64.decode(value.trim(), Base64.DEFAULT)
    } catch (_: IllegalArgumentException) {
        null
    }

    /**
     * Yapılandırmada verilen gömülü açık anahtarları çözer.
     *
     * @throws IllegalArgumentException anahtar base64 değilse ya da 32 bayt değilse.
     */
    fun parseEmbeddedKeys(keys: List<String>): List<SigningKey> = keys.map { encoded ->
        val raw = decodeBase64(encoded)
        require(raw != null && raw.size == PUBLIC_KEY_LENGTH) {
            "signingPublicKeys: her anahtar 32 baytlık Ed25519 açık anahtarının standart base64 biçimi olmalı."
        }
        SigningKey(keyId(raw), raw)
    }

    /**
     * `GET /sdk/v1/keys` gövdesini çözer. Algoritması Ed25519 olmayan, 32 bayt olmayan ya da `keyId` değeri
     * yeniden hesaplanan değerle eşleşmeyen anahtarlar atılır.
     */
    fun parseKeys(body: String, logger: Logger): List<SigningKey> {
        val root = try {
            JSONObject(body)
        } catch (e: JSONException) {
            logger.warn("İmza anahtarları yanıtı çözülemedi.", e)
            return emptyList()
        }
        return root.optJSONArray("keys").objects().mapNotNull { k ->
            val keyId = k.stringOrNull("keyId")
            val raw = k.stringOrNull("publicKey")?.let(::decodeBase64)
            when {
                k.stringOrNull("algorithm") != "Ed25519" -> null
                keyId == null || raw == null || raw.size != PUBLIC_KEY_LENGTH -> null
                keyId(raw) != keyId -> {
                    logger.warn("İmza anahtarı atıldı: keyId ($keyId) açık anahtarla eşleşmiyor.")
                    null
                }
                else -> SigningKey(keyId, raw)
            }
        }
    }

    private fun hex(bytes: ByteArray): String {
        val chars = CharArray(bytes.size * 2)
        bytes.forEachIndexed { i, b ->
            val v = b.toInt() and 0xFF
            chars[i * 2] = HEX[v ushr 4]
            chars[i * 2 + 1] = HEX[v and 0x0F]
        }
        return String(chars)
    }

    private val HEX = "0123456789abcdef".toCharArray()
}

/** Ed25519 imza doğrulayıcı; testlerde değiştirilebilir. */
internal fun interface Ed25519Verifier {
    fun verify(publicKey: ByteArray, message: ByteArray, signature: ByteArray): Boolean
}

/**
 * Google Tink ile Ed25519 doğrulaması. Tink, API 33+ cihazlarda platformun Conscrypt "Ed25519" uygulamasını
 * kullanır; daha eski cihazlarda (minSdk 24) ve JVM'de kendi saf Java uygulamasına düşer.
 */
internal object TinkEd25519Verifier : Ed25519Verifier {
    override fun verify(publicKey: ByteArray, message: ByteArray, signature: ByteArray): Boolean {
        if (publicKey.size != ResponseSignature.PUBLIC_KEY_LENGTH ||
            signature.size != ResponseSignature.SIGNATURE_LENGTH
        ) {
            return false
        }
        return try {
            Ed25519Verify.create(Ed25519PublicKey.create(Bytes.copyFrom(publicKey))).verify(signature, message)
            true
        } catch (_: GeneralSecurityException) {
            false
        }
    }
}

/** `keyId → açık anahtar` kalıcı önbelleği (TOFU, sözleşme 3.7.1). Anahtarlar uygulama düzeyindedir; çıkışta silinmez. */
internal class SigningKeyStore(private val store: KeyValueStore, private val logger: Logger) {

    fun load(): Map<String, ByteArray> {
        val json = store.getString(KEY) ?: return emptyMap()
        return try {
            val root = JSONObject(json)
            val result = LinkedHashMap<String, ByteArray>()
            val keys = root.keys()
            while (keys.hasNext()) {
                val id = keys.next()
                val raw = ResponseSignature.decodeBase64(root.optString(id))
                // Kayıt bozulmuş ya da değiştirilmişse anahtar kullanılmaz.
                if (raw != null && raw.size == ResponseSignature.PUBLIC_KEY_LENGTH && ResponseSignature.keyId(raw) == id) {
                    result[id] = raw
                }
            }
            result
        } catch (e: JSONException) {
            logger.warn("Bozuk imza anahtarı önbelleği silindi.", e)
            store.remove(KEY)
            emptyMap()
        }
    }

    fun save(keys: List<SigningKey>) {
        val root = JSONObject()
        keys.forEach { root.put(it.keyId, ResponseSignature.encodeBase64(it.publicKey)) }
        store.putString(KEY, root.toString())
    }

    private companion object {
        const val KEY = "monaryo.signingKeys"
    }
}

/**
 * Yanıt imzası doğrulaması (sözleşme 3.7.3).
 *
 * Gömülü anahtar ([embeddedKeys]) verilmişse yalnız onlar kullanılır. Verilmemişse kalıcı önbellekteki anahtarlar
 * kullanılır; yanıttaki `keyId` bilinmiyorsa [fetchKeys] ile `/sdk/v1/keys` yeniden okunur (aynı `keyId` için en
 * çok dakikada bir).
 */
internal class ResponseVerifier(
    val mode: EntitlementVerificationMode,
    private val embeddedKeys: List<SigningKey>,
    private val keyStore: SigningKeyStore,
    private val fetchKeys: suspend () -> List<SigningKey>?,
    private val clock: () -> Long,
    private val logger: Logger,
    private val ed25519: Ed25519Verifier = TinkEd25519Verifier,
) {
    private val refreshMutex = Mutex()
    private val lastFetchByKeyId = HashMap<String, Long>()

    /** İsteğe nonce eklenmeli mi: `disabled` dışında `/sdk/v1/keys` hariç tüm `/sdk/v1` istekleri. */
    fun shouldSign(path: String): Boolean =
        mode != EntitlementVerificationMode.DISABLED &&
            path.startsWith("/sdk/v1/") && !path.startsWith(ResponseSignature.KEYS_PATH)

    /**
     * Yanıtı doğrular.
     *
     * @param pathAndQuery İstek yolu ve ham sorgu, SDK'nın gönderdiği biçimde (temel adres ve `#` hariç).
     * @param nonce Bu istek için üretilen nonce; gönderilmediyse `null`.
     */
    suspend fun verify(
        method: String,
        pathAndQuery: String,
        nonce: String?,
        status: Int,
        response: HttpResponse,
    ): VerificationResult {
        if (mode == EntitlementVerificationMode.DISABLED) return VerificationResult.NOT_REQUESTED
        val signature = response.header(ResponseSignature.HEADER_SIGNATURE)?.let(ResponseSignature::decodeBase64)
        val keyId = response.header(ResponseSignature.HEADER_KEY_ID)?.trim()
        val timestamp = response.header(ResponseSignature.HEADER_TIMESTAMP)?.trim()
        if (signature == null || keyId.isNullOrEmpty() || timestamp.isNullOrEmpty()) {
            return failed("imza başlıkları eksik ($method $pathAndQuery)")
        }
        val signedAt = timestamp.toLongOrNull() ?: return failed("geçersiz imza zamanı")
        if (abs(clock() - signedAt) > ResponseSignature.MAX_CLOCK_SKEW_MILLIS) {
            return failed("imza zamanı cihaz saatinden 5 dakikadan fazla sapıyor")
        }
        val publicKey = resolveKey(keyId) ?: return failed("imza anahtarı bulunamadı ($keyId)")
        val message = ResponseSignature.message(keyId, nonce, method, pathAndQuery, status, timestamp, response.rawBody())
        return if (ed25519.verify(publicKey, message, signature)) {
            VerificationResult.VERIFIED
        } else {
            failed("imza geçersiz ($method $pathAndQuery)")
        }
    }

    private suspend fun resolveKey(keyId: String): ByteArray? {
        if (embeddedKeys.isNotEmpty()) return embeddedKeys.firstOrNull { it.keyId == keyId }?.publicKey
        keyStore.load()[keyId]?.let { return it }
        return refreshMutex.withLock {
            // Bekleme sırasında başka bir istek anahtarları yenilemiş olabilir.
            keyStore.load()[keyId]?.let { return@withLock it }
            val now = clock()
            val last = lastFetchByKeyId[keyId]
            if (last != null && now - last in 0 until KEY_REFRESH_INTERVAL_MILLIS) return@withLock null
            lastFetchByKeyId[keyId] = now
            val fetched = fetchKeys() ?: return@withLock null
            if (fetched.isNotEmpty()) keyStore.save(fetched)
            fetched.firstOrNull { it.keyId == keyId }?.publicKey
        }
    }

    private fun failed(reason: String): VerificationResult {
        logger.warn("Monaryo yanıt imzası doğrulanamadı: $reason.")
        return VerificationResult.FAILED
    }

    companion object {
        /** Aynı bilinmeyen `keyId` için `/sdk/v1/keys` en çok bu aralıkla yeniden okunur. */
        const val KEY_REFRESH_INTERVAL_MILLIS: Long = 60_000L
    }
}
