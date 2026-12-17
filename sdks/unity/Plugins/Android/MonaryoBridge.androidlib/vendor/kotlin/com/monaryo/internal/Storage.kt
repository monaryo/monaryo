package com.monaryo.internal

import android.content.Context
import android.content.SharedPreferences
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.os.Build
import android.util.Log
import com.monaryo.CustomerInfo
import com.monaryo.LogLevel
import com.monaryo.MonaryoException
import com.monaryo.VerificationResult
import java.util.Locale
import java.util.UUID
import org.json.JSONArray
import org.json.JSONException

/** Kalıcı anahtar-değer deposu; Android'de SharedPreferences, testlerde bellek içi uygulama. */
internal interface KeyValueStore {
    fun getString(key: String): String?
    fun putString(key: String, value: String)
    fun getLong(key: String): Long?
    fun putLong(key: String, value: Long)
    fun remove(vararg keys: String)
}

internal class SharedPreferencesStore(context: Context) : KeyValueStore {
    private val prefs: SharedPreferences =
        context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    override fun getString(key: String): String? = prefs.getString(key, null)

    override fun putString(key: String, value: String) {
        prefs.edit().putString(key, value).apply()
    }

    override fun getLong(key: String): Long? = if (prefs.contains(key)) prefs.getLong(key, 0L) else null

    override fun putLong(key: String, value: Long) {
        prefs.edit().putLong(key, value).apply()
    }

    override fun remove(vararg keys: String) {
        val editor = prefs.edit()
        keys.forEach { editor.remove(it) }
        editor.apply()
    }

    private companion object {
        const val PREFS_NAME = "com.monaryo.sdk"
    }
}

/** Basit günlükleme soyutlaması; gizli değerler asla günlüğe yazılmaz. */
internal interface Logger {
    fun debug(message: String)
    fun info(message: String)
    fun warn(message: String, error: Throwable? = null)
    fun error(message: String, error: Throwable? = null)
}

/** Düzey süzgecinden geçen satırların yazıldığı yer; testlerde değiştirilir. */
internal fun interface LogSink {
    fun write(level: LogLevel, message: String, error: Throwable?)
}

/** `Monaryo` etiketiyle Logcat'e yazar; [level] düzeyinden ayrıntılı satırlar atlanır. */
internal object AndroidLogger : Logger {
    private const val TAG = "Monaryo"

    @Volatile
    var level: LogLevel = LogLevel.WARN

    @Volatile
    var sink: LogSink = Logcat

    override fun debug(message: String) = write(LogLevel.DEBUG, message, null)

    override fun info(message: String) = write(LogLevel.INFO, message, null)

    override fun warn(message: String, error: Throwable?) = write(LogLevel.WARN, message, error)

    override fun error(message: String, error: Throwable?) = write(LogLevel.ERROR, message, error)

    private fun write(messageLevel: LogLevel, message: String, error: Throwable?) {
        // Düzeyler önem sırasına göre bildirilmiştir; NONE hiçbir satırı geçirmez.
        if (messageLevel.ordinal <= level.ordinal) sink.write(messageLevel, message, error)
    }

    private object Logcat : LogSink {
        override fun write(level: LogLevel, message: String, error: Throwable?) {
            when (level) {
                LogLevel.DEBUG -> Log.d(TAG, message, error)
                LogLevel.INFO -> Log.i(TAG, message, error)
                LogLevel.WARN -> Log.w(TAG, message, error)
                LogLevel.ERROR -> Log.e(TAG, message, error)
                LogLevel.NONE -> Unit
            }
        }
    }
}

/** Geçerli `appUserId`'yi yönetir ve kalıcı saklar. */
internal class IdentityManager(private val store: KeyValueStore) {

    @Volatile
    var currentAppUserId: String = ""
        private set

    /** Yapılandırmada verilen kimliği ya da saklı/yeni anonim kimliği etkinleştirir. */
    fun configure(appUserId: String?) {
        currentAppUserId = if (appUserId != null) {
            validate(appUserId)
            appUserId
        } else {
            store.getString(KEY_APP_USER_ID) ?: generateAnonymousId()
        }
        store.putString(KEY_APP_USER_ID, currentAppUserId)
    }

    fun switchTo(appUserId: String) {
        currentAppUserId = appUserId
        store.putString(KEY_APP_USER_ID, appUserId)
    }

    /** Yeni bir anonim kimlik üretip etkinleştirir. */
    fun resetToAnonymous(): String {
        val id = generateAnonymousId()
        switchTo(id)
        return id
    }

    val isAnonymous: Boolean get() = isAnonymous(currentAppUserId)

    companion object {
        const val KEY_APP_USER_ID: String = "monaryo.appUserId"
        const val ANONYMOUS_PREFIX: String = "\$anon:"
        private val VALID_ID = Regex("^[A-Za-z0-9._:@-]{1,128}$")

        fun isAnonymous(appUserId: String): Boolean = appUserId.startsWith(ANONYMOUS_PREFIX)

        fun generateAnonymousId(): String = ANONYMOUS_PREFIX + UUID.randomUUID().toString()

        /** Sözleşme bölüm 2: 1–128 karakter, `[A-Za-z0-9._:@-]`. */
        fun validate(appUserId: String) {
            if (!VALID_ID.matches(appUserId)) {
                throw MonaryoException(
                    code = MonaryoException.INVALID_APP_USER_ID,
                    message = "appUserId 1–128 karakter olmalı ve yalnız [A-Za-z0-9._:@-] içermelidir.",
                )
            }
        }
    }
}

internal data class CachedCustomerInfo(val info: CustomerInfo, val fetchedAtMillis: Long)

/** Son başarılı abone yanıtını cihazda saklar. */
internal class CustomerInfoCache(
    private val store: KeyValueStore,
    private val clock: () -> Long,
    private val logger: Logger,
) {
    /** Yanıtı, alındığı andaki imza doğrulama sonucuyla birlikte saklar (sözleşme 3.7.3 madde 5). */
    fun save(appUserId: String, rawJson: String, verification: VerificationResult = VerificationResult.NOT_REQUESTED) {
        store.putString(KEY_USER, appUserId)
        store.putString(KEY_JSON, rawJson)
        store.putString(KEY_VERIFICATION, verification.value)
        store.putLong(KEY_FETCHED_AT, clock())
    }

    /**
     * Verilen kullanıcıya ait önbelleği döndürür; başka kullanıcının kaydı ya da bozuk kayıt `null` döner.
     * Doğrulama sonucu saklanmamış eski kayıtlar [VerificationResult.NOT_REQUESTED] taşır.
     */
    fun load(appUserId: String): CachedCustomerInfo? {
        if (store.getString(KEY_USER) != appUserId) return null
        val json = store.getString(KEY_JSON) ?: return null
        val fetchedAt = store.getLong(KEY_FETCHED_AT) ?: return null
        val verification = VerificationResult.fromValue(store.getString(KEY_VERIFICATION))
        return try {
            val info = JsonParser.parseSubscriberResponse(json).first.copy(verification = verification)
            CachedCustomerInfo(current(info, fetchedAt), fetchedAt)
        } catch (e: MonaryoException) {
            logger.warn("Bozuk CustomerInfo önbelleği silindi.", e)
            clear()
            null
        }
    }

    /**
     * Kayıt üç günden eskiyse süresi dolmuş haklar etkin sayılmaz; aksi halde ağa hiç çıkmayan cihazda bitmiş bir
     * abonelik süresiz açık kalır. Daha yeni kayıtta sunucunun hesabı geçerlidir.
     */
    private fun current(info: CustomerInfo, fetchedAt: Long): CustomerInfo {
        val now = clock()
        if (now - fetchedAt <= ENTITLEMENT_GRACE_MILLIS) return info
        return info.copy(
            entitlements = info.entitlements.mapValues { (_, e) ->
                val expiresAt = e.expiresAt
                if (e.isActive && expiresAt != null && expiresAt.time <= now) e.copy(isActive = false) else e
            },
        )
    }

    fun isFresh(entry: CachedCustomerInfo): Boolean {
        val age = clock() - entry.fetchedAtMillis
        return age in 0 until TTL_MILLIS
    }

    fun clear() {
        store.remove(KEY_USER, KEY_JSON, KEY_FETCHED_AT, KEY_VERIFICATION)
    }

    companion object {
        /** Sözleşme bölüm 7: önbellek ömrü 5 dakika. */
        const val TTL_MILLIS: Long = 5 * 60 * 1000L

        /** Bu süreden eski kayıtta hakların bitiş zamanı cihaz saatiyle denetlenir: 3 gün (sözleşme bölüm 7). */
        const val ENTITLEMENT_GRACE_MILLIS: Long = 3 * 24 * 60 * 60 * 1000L
        private const val KEY_USER = "monaryo.customerInfo.appUserId"
        private const val KEY_JSON = "monaryo.customerInfo.json"
        private const val KEY_FETCHED_AT = "monaryo.customerInfo.fetchedAt"
        private const val KEY_VERIFICATION = "monaryo.customerInfo.verification"
    }
}

/**
 * Son başarılı `/offerings` yanıtını (paywall belgesiyle) yerleşim başına cihazda saklar (sözleşme 3.4.1). Deney
 * ataması kullanıcıya özgü olduğundan kayıt yalnız aynı kullanıcıya döndürülür.
 */
internal class OfferingsCache(
    private val store: KeyValueStore,
    private val logger: Logger,
) {
    fun save(appUserId: String, rawJson: String, placement: String? = null) {
        store.putString(key(KEY_USER, placement), appUserId)
        store.putString(key(KEY_JSON, placement), rawJson)
        if (placement == null) return
        val known = placements().filter { it != placement } + placement
        // En uzun süredir yenilenmeyen yerleşimler düşer; önbellek sınırsız büyümez.
        known.dropLast(MAX_PLACEMENTS).forEach(::remove)
        store.putString(KEY_PLACEMENTS, JSONArray(known.takeLast(MAX_PLACEMENTS)).toString())
    }

    fun load(appUserId: String, placement: String? = null): RawOfferings? {
        if (store.getString(key(KEY_USER, placement)) != appUserId) return null
        val json = store.getString(key(KEY_JSON, placement)) ?: return null
        return try {
            JsonParser.parseOfferings(json, logger)
        } catch (e: MonaryoException) {
            logger.warn("Bozuk teklif önbelleği silindi.", e)
            remove(placement)
            null
        }
    }

    fun clear() {
        placements().forEach(::remove)
        store.remove(KEY_PLACEMENTS)
        remove(null)
    }

    private fun remove(placement: String?) = store.remove(key(KEY_USER, placement), key(KEY_JSON, placement))

    /** Kaydı bulunan yerleşimler, en eskiden en yeniye. */
    private fun placements(): List<String> {
        val raw = store.getString(KEY_PLACEMENTS) ?: return emptyList()
        return try {
            val array = JSONArray(raw)
            (0 until array.length()).map(array::getString)
        } catch (e: JSONException) {
            logger.warn("Bozuk yerleşim listesi silindi.", e)
            store.remove(KEY_PLACEMENTS)
            emptyList()
        }
    }

    private fun key(base: String, placement: String?): String = placement?.let { "$base.placement.$it" } ?: base

    internal companion object {
        const val MAX_PLACEMENTS = 20
        private const val KEY_USER = "monaryo.offerings.appUserId"
        private const val KEY_JSON = "monaryo.offerings.json"
        private const val KEY_PLACEMENTS = "monaryo.offerings.placements"
    }
}

/** Deney hedef kitlesi için cihaz bilgisi; testlerde sabit değerlerle değiştirilir. */
internal interface DeviceInfo {
    /** Cihaz bölgesi (ISO 3166-1 alpha-2, büyük harf); bilinmiyorsa `null`. */
    val country: String?

    /** Uygulama sürümü (`versionName`); bilinmiyorsa `null`. */
    val appVersion: String?

    /** Geliştirme (debuggable) derlemesi mi? */
    val isDebuggable: Boolean get() = false

    companion object {
        private val ALPHA2 = Regex("^[A-Z]{2}$")

        /** Bölge kodunu doğrular; sayısal (UN M.49) ya da boş bölgeler gönderilmez. */
        fun normalizeCountry(region: String?): String? =
            region?.trim()?.uppercase(Locale.ROOT)?.takeIf { ALPHA2.matches(it) }

        val NONE: DeviceInfo = object : DeviceInfo {
            override val country: String? = null
            override val appVersion: String? = null
        }
    }
}

internal class AndroidDeviceInfo(private val context: Context) : DeviceInfo {
    override val country: String?
        get() = DeviceInfo.normalizeCountry(Locale.getDefault().country)

    override val isDebuggable: Boolean
        get() = context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0

    override val appVersion: String? by lazy {
        try {
            val pm = context.packageManager
            val info = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.getPackageInfo(context.packageName, PackageManager.PackageInfoFlags.of(0))
            } else {
                @Suppress("DEPRECATION")
                pm.getPackageInfo(context.packageName, 0)
            }
            info.versionName?.takeIf { it.isNotBlank() }
        } catch (e: PackageManager.NameNotFoundException) {
            AndroidLogger.warn("Uygulama sürümü okunamadı.", e)
            null
        }
    }
}
