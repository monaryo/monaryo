package com.monaryo

import com.monaryo.internal.JsonParser
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Uygulamadan web ödemesi (sözleşme 3.11.7): ayarın çözülmesi ve mağaza ülkesi kuralı. */
class WebCheckoutInAppTest {
    @Test
    fun countryRule() {
        val open = WebCheckoutInApp(enabled = true, countries = emptyList())
        val limited = WebCheckoutInApp(enabled = true, countries = listOf("US", "GB"))
        assertFalse(WebCheckoutInApp(enabled = false, countries = emptyList()).allows("US"))
        assertTrue(open.allows(null))
        assertTrue(limited.allows("us"))
        assertTrue(limited.allows("GB"))
        assertFalse(limited.allows("TR"))
        assertFalse(limited.allows(null))
    }

    @Test
    fun parsesSettingAndOldServer() {
        val json = JSONObject(Fixtures.OFFERINGS)
            .put("webCheckout", JSONObject().put("inApp", JSONObject().put("enabled", true).put("countries", org.json.JSONArray(listOf("US", "bozuk")))))
        val raw = JsonParser.parseOfferings(json.toString())
        assertEquals(WebCheckoutInApp(enabled = true, countries = listOf("US")), raw.webCheckoutInApp)
        assertNull(JsonParser.parseOfferings(Fixtures.OFFERINGS).webCheckoutInApp)
    }
}
