package com.monaryo

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Test

class PresentationRegistryTest {

    @Test
    fun `sonuc dinleyiciye bir kez iletilir ve istek kapanir`() {
        val results = mutableListOf<PresentationResult>()
        val id = PresentationRegistry.register(
            PresentationRegistry.Request.CustomerCenter(CustomerCenterOptions(supportEmail = "a@b.c")) { results += it },
        )
        assertNotNull(PresentationRegistry.get(id))
        PresentationRegistry.complete(id, PresentationResult.Cancelled)
        PresentationRegistry.complete(id, PresentationResult.Error(MonaryoException(MonaryoException.UNKNOWN_ERROR, "x")))
        assertEquals(listOf<PresentationResult>(PresentationResult.Cancelled), results)
        assertNull(PresentationRegistry.get(id))
    }

    @Test
    fun `paywall istegi teklifi ve dinleyiciyi tasir`() {
        val listener = PresentationResultListener { }
        val id = PresentationRegistry.register(PresentationRegistry.Request.Paywall(null, listener))
        val request = PresentationRegistry.get(id) as PresentationRegistry.Request.Paywall
        assertNull(request.offering)
        assertSame(listener, request.listener)
        PresentationRegistry.complete(id, PresentationResult.Cancelled)
    }
}
