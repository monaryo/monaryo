package com.monaryo

import com.monaryo.internal.IdentityManager
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class ConfigurationTest {

    private fun assertRejected(key: String) {
        try {
            Monaryo.validateApiKey(key)
            fail("'$key' reddedilmeliydi")
        } catch (e: MonaryoException) {
            assertEquals(MonaryoException.INVALID_API_KEY, e.code)
        }
    }

    @Test
    fun `gizli anahtar reddedilir`() {
        assertRejected("msk_live_123")
    }

    @Test
    fun `bos ya da bicimsiz anahtar reddedilir`() {
        assertRejected("")
        assertRejected("mpk_")
        assertRejected("abc123")
        assertRejected(" mpk_123")
    }

    @Test
    fun `herkese acik anahtar kabul edilir`() {
        Monaryo.validateApiKey("mpk_live_123")
    }

    @Test
    fun `configure gizli anahtarla cagrilinca hata verir ve ornek olusmaz`() {
        Monaryo.setSharedForTesting(null)
        try {
            Monaryo.configure(android.app.Application(), "msk_abc")
            fail("hata bekleniyordu")
        } catch (e: MonaryoException) {
            assertEquals(MonaryoException.INVALID_API_KEY, e.code)
        }
        assertEquals(false, Monaryo.isConfigured)
    }

    @Test
    fun `yapilandirilmadan shared erisimi acik hata verir`() {
        Monaryo.setSharedForTesting(null)
        try {
            Monaryo.shared
            fail("hata bekleniyordu")
        } catch (e: IllegalStateException) {
            assertTrue(e.message!!.contains("configure"))
        }
    }

    @Test
    fun `baseUrl dogrulanir ve sondaki egik cizgi atilir`() {
        assertEquals("http://localhost:8080", Monaryo.validateBaseUrl("http://localhost:8080/"))
        try {
            Monaryo.validateBaseUrl("ftp://x")
            fail("hata bekleniyordu")
        } catch (_: IllegalArgumentException) {
        }
    }

    @Test
    fun `appUserId kurallari uygulanir`() {
        IdentityManager.validate("user_42")
        IdentityManager.validate("a.b:c@d-e")
        IdentityManager.validate("x".repeat(128))
        listOf("", "x".repeat(129), "boşluk var", "\$anon:abc", "a/b").forEach { id ->
            try {
                IdentityManager.validate(id)
                fail("'$id' reddedilmeliydi")
            } catch (e: MonaryoException) {
                assertEquals(MonaryoException.INVALID_APP_USER_ID, e.code)
            }
        }
    }

    @Test
    fun `play hesap kimligi ham kimlik yerine ozet olarak gonderilir`() {
        val hash = Monaryo.obfuscate("user_42")
        assertEquals(64, hash.length)
        assertTrue(hash.matches(Regex("[0-9a-f]{64}")))
    }
}
