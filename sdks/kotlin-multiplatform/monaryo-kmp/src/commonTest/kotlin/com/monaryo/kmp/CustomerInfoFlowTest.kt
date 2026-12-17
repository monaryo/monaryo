package com.monaryo.kmp

import com.monaryo.kmp.internal.MonaryoClient
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.take
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.runTest
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

@OptIn(ExperimentalCoroutinesApi::class)
class CustomerInfoFlowTest {
    private val bridge = FakeNativeBridge()

    private suspend fun configured() {
        Monaryo.bridgeOverride = { bridge }
        Monaryo.configure(SAMPLE_PUBLIC_KEY)
    }

    @AfterTest
    fun tearDown() = Monaryo.resetForTests()

    @Test
    fun flowEmitsFetchedCustomerInfoAndReplaysToNewCollectors() = runTest {
        configured()
        assertNull(Monaryo.cachedCustomerInfo)
        val waiting = async { Monaryo.customerInfoFlow.first() }
        val fetched = Monaryo.getCustomerInfo(forceRefresh = true)
        assertEquals(fetched, waiting.await())
        assertEquals(true, bridge.lastCall("getCustomerInfo").args["forceRefresh"]?.toString()?.toBoolean())
        assertEquals(fetched, Monaryo.cachedCustomerInfo)
        // Yeni toplayıcı bilinen değeri hemen alır.
        assertEquals(fetched, Monaryo.customerInfoFlow.first())
    }

    @Test
    fun flowEmitsNativeEventsAndSkipsUnchangedContent() = runTest(UnconfinedTestDispatcher()) {
        configured()
        val received = mutableListOf<CustomerInfo>()
        val job = launch { Monaryo.customerInfoFlow.toList(received) }

        bridge.emitCustomerInfo(Fixtures.CUSTOMER_INFO)
        assertEquals(1, received.size)
        assertTrue(received[0].isEntitlementActive("premium"))

        // Yalnız requestedAt değişti: yeni yayın yok, önbellek güncel.
        bridge.emitCustomerInfo(Fixtures.CUSTOMER_INFO_LATER)
        Monaryo.getCustomerInfo()
        assertEquals(1, received.size)
        assertEquals(1_797_067_800_000L, Monaryo.cachedCustomerInfo?.requestedAtMillis)

        // Bozuk ve boş bildirimler yok sayılır.
        bridge.emitCustomerInfo("bozuk {")
        bridge.emitCustomerInfo("")
        assertEquals(1, received.size)

        // İçerik değişti (hak sona erdi): yayılır.
        bridge.emitCustomerInfo(Fixtures.CUSTOMER_INFO_EXPIRED)
        assertEquals(2, received.size)
        assertFalse(received[1].isEntitlementActive("premium"))
        assertFalse(Monaryo.cachedCustomerInfo!!.isEntitlementActive("premium"))
        job.cancel()
    }

    @Test
    fun purchaseRestoreAndIdentityResultsFeedTheFlow() = runTest(UnconfinedTestDispatcher()) {
        configured()
        val received = mutableListOf<CustomerInfo>()
        val job = launch { Monaryo.customerInfoFlow.toList(received) }

        val offerings = Monaryo.getOfferings()
        Monaryo.purchase(offerings.current!!.annual!!)
        assertEquals(1, received.size)

        bridge.responder = { call ->
            if (call.method == "logOut") FakeNativeBridge.text("""{"appUserId":"${'$'}anon:1"}""") else FakeNativeBridge.defaultReply(call)
        }
        val anonymous = Monaryo.logOut()
        assertEquals("\$anon:1", anonymous.appUserId)
        assertEquals(listOf("user_42", "\$anon:1"), received.map { it.appUserId })

        val logIn = Monaryo.logIn("user_42")
        assertTrue(logIn.created)
        assertEquals("user_42", bridge.lastCall("logIn").args["appUserId"]?.toString()?.trim('"'))
        assertEquals(3, received.size)

        Monaryo.restorePurchases()
        Monaryo.syncPurchases()
        assertEquals(3, received.size, "Aynı içerik yeniden yayılmamalı.")
        assertEquals(1, bridge.count("restorePurchases"))
        assertEquals(1, bridge.count("syncPurchases"))
        job.cancel()
    }

    @Test
    fun reconfigureClearsStateAndSilencesThePreviousClient() = runTest(UnconfinedTestDispatcher()) {
        configured()
        Monaryo.getCustomerInfo()
        val second = FakeNativeBridge()
        Monaryo.bridgeOverride = { second }
        Monaryo.configure(SAMPLE_PUBLIC_KEY, appUserId = "user_7")
        assertNull(Monaryo.cachedCustomerInfo)

        val next = async { Monaryo.customerInfoFlow.take(1).toList() }
        // Eski köprüden geç gelen bildirim yayımlanmaz.
        bridge.emitCustomerInfo(Fixtures.CUSTOMER_INFO_EXPIRED)
        assertFalse(next.isCompleted)
        second.emitCustomerInfo(Fixtures.CUSTOMER_INFO)
        assertTrue(next.await().single().isEntitlementActive("premium"))
    }

    @Test
    fun invalidLogInIsRejectedBeforeTheBridge() = runTest {
        configured()
        assertMonaryoError(MonaryoErrorCode.INVALID_APP_USER_ID) { Monaryo.logIn("\$anon:abc") }
        assertMonaryoError(MonaryoErrorCode.INVALID_APP_USER_ID) { Monaryo.logIn("") }
        assertEquals(0, bridge.count("logIn"))
    }

    @Test
    fun clientNotifiesOnlyOnContentChange() = runTest {
        val changes = mutableListOf<CustomerInfo>()
        val client = MonaryoClient(bridge) { changes += it }
        client.configure(MonaryoClient.configureArgs(SAMPLE_PUBLIC_KEY, null, null, EntitlementVerificationMode.DISABLED, emptyList(), false, emptySet()))
        client.getCustomerInfo(false)
        client.getCustomerInfo(false)
        bridge.emitCustomerInfo(Fixtures.CUSTOMER_INFO_LATER)
        assertEquals(1, changes.size)
        assertEquals(0, client.pendingCallCount)
        client.detach()
        bridge.emitCustomerInfo(Fixtures.CUSTOMER_INFO_EXPIRED)
        assertEquals(1, changes.size)
    }
}
