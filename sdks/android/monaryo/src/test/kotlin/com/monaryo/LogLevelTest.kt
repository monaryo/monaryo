@file:OptIn(InternalMonaryoApi::class)

package com.monaryo

import com.monaryo.amazon.InternalMonaryoApi
import com.monaryo.internal.AndroidLogger
import com.monaryo.internal.LogSink
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class LogLevelTest {
    private val lines = mutableListOf<Pair<LogLevel, String>>()
    private val originalSink = AndroidLogger.sink
    private val originalLevel = Monaryo.logLevel

    @Before
    fun setUp() {
        AndroidLogger.sink = LogSink { level, message, _ -> lines += level to message }
    }

    @After
    fun tearDown() {
        AndroidLogger.sink = originalSink
        Monaryo.logLevel = originalLevel
    }

    private fun logAll() {
        lines.clear()
        AndroidLogger.debug("d")
        AndroidLogger.info("i")
        AndroidLogger.warn("w")
        AndroidLogger.error("e")
    }

    @Test
    fun `varsayilan duzey warn dir`() {
        assertEquals(LogLevel.WARN, originalLevel)
        logAll()
        assertEquals(listOf(LogLevel.WARN to "w", LogLevel.ERROR to "e"), lines)
    }

    @Test
    fun `her duzey kendinden onemli satirlari da yazar`() {
        val expected = mapOf(
            LogLevel.NONE to emptyList(),
            LogLevel.ERROR to listOf("e"),
            LogLevel.WARN to listOf("w", "e"),
            LogLevel.INFO to listOf("i", "w", "e"),
            LogLevel.DEBUG to listOf("d", "i", "w", "e"),
        )
        assertEquals(LogLevel.entries.toSet(), expected.keys)
        for ((level, messages) in expected) {
            Monaryo.logLevel = level
            assertEquals(level, Monaryo.logLevel)
            logAll()
            assertEquals(level.value, messages, lines.map { it.second })
        }
    }

    @Test
    fun `duzey adindan bulunur`() {
        assertEquals(listOf("none", "error", "warn", "info", "debug"), LogLevel.entries.map { it.value })
        assertEquals(LogLevel.DEBUG, LogLevel.fromValue(" Debug "))
        assertEquals(LogLevel.NONE, LogLevel.fromValue("none"))
        assertNull(LogLevel.fromValue("verbose"))
        assertNull(LogLevel.fromValue(null))
    }

    @Test
    fun `gunluk satirlari jeton ve kimlik icermez`() {
        Monaryo.logLevel = LogLevel.DEBUG
        lines.clear()
        // Gerçek günlükleyiciyle çalışan bir SDK: ağ hatasında satın alma bildirilemez ve yeniden denenir.
        val env = TestEnv()
        env.billing.purchasesByType = mapOf(
            com.monaryo.internal.ProductType.SUBS to listOf(PlayObjects.purchase("premium_annual", "gizli-jeton-123")),
        )
        env.http.fallback = { throw java.io.IOException("bağlantı yok") }
        val monaryo = Monaryo(
            apiKey = "mpk_test_gizli",
            appUserId = "user_42",
            baseUrl = "https://api.test.monaryo.com",
            consumableProductIds = emptySet(),
            httpClient = env.http,
            billing = env.billing,
            store = env.store,
            logger = AndroidLogger,
            clock = { env.now },
            sleeper = {},
            scope = kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.Dispatchers.Unconfined),
            syncPendingPurchasesOnStart = true,
        )
        kotlinx.coroutines.runBlocking { monaryo.syncInBackground() }
        assertTrue(lines.isNotEmpty())
        assertTrue(lines.none { (_, message) -> "gizli-jeton-123" in message || "mpk_test_gizli" in message || "user_42" in message })
    }
}
