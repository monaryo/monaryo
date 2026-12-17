package com.monaryo.kmp.internal

import com.monaryo.CustomerInfo
import com.monaryo.EntitlementInfo
import com.monaryo.FlowResult
import com.monaryo.FlowStatus
import com.monaryo.LogLevel
import com.monaryo.LogInResult
import com.monaryo.NonSubscriptionTransaction
import com.monaryo.OfferKind
import com.monaryo.PeriodType
import com.monaryo.SetAttributesResult
import com.monaryo.Store
import com.monaryo.StoreOffer
import com.monaryo.SubscriptionInfo
import com.monaryo.SubscriptionStatus
import com.monaryo.VerificationResult
import com.monaryo.Wallet
import com.monaryo.WalletBalance
import com.monaryo.WalletOperation
import com.monaryo.WalletTransaction
import com.monaryo.WalletTransactionPage
import com.monaryo.kmp.Monaryo
import com.monaryo.kmp.MonaryoErrorCode
import com.monaryo.kmp.MonaryoException
import com.monaryo.kmp.PurchaseFailureReason
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import java.util.Date
import java.util.Locale
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue
import com.monaryo.Monaryo as NativeMonaryo
import com.monaryo.MonaryoException as NativeMonaryoException
import com.monaryo.kmp.FlowResult as KmpFlowResult
import com.monaryo.kmp.Store as KmpStore
import com.monaryo.kmp.StoreOfferKind as KmpOfferKind
import com.monaryo.kmp.SubscriptionStatus as KmpStatus
import com.monaryo.kmp.VerificationResult as KmpVerification

/** Android köprüsünün JVM'de (cihaz olmadan) sınanabilen kısmı: model → JSON → ortak model ve hata eşleme. */
class AndroidBridgeTest {
    @AfterTest
    fun tearDown() {
        Monaryo.resetForTests()
        NativeMonaryo.logLevel = LogLevel.WARN
    }

    @Test
    fun walletResponsesRoundTripToCommonModels() {
        val transaction = WalletTransaction(
            id = "t1", currency = "gems", amount = -50, reason = "season_bonus", balanceAfter = 9_007_199_254_740_993,
            reference = "sword", store = Store.GOOGLE, storeTransactionId = "GPA.1", createdAt = Date(1_797_067_800_000L),
        )
        val operation = ModelParser.parseWalletOperation(
            BridgeJson.walletOperation(WalletOperation("user_42", transaction, 300, VerificationResult.VERIFIED)).toString(),
        )
        assertEquals(300L, operation.balance)
        assertEquals("season_bonus", operation.transaction.reason)
        assertEquals(9_007_199_254_740_993, operation.transaction.balanceAfter)
        assertEquals(KmpStore.GOOGLE, operation.transaction.store)
        assertEquals(1_797_067_800_000L, operation.transaction.createdAtMillis)
        assertEquals(KmpVerification.VERIFIED, operation.verification)
        val page = ModelParser.parseWalletTransactionPage(
            BridgeJson.walletTransactionPage(WalletTransactionPage(listOf(transaction), nextCursor = "17")).toString(),
        )
        assertEquals("17", page.nextCursor)
        val wallet = ModelParser.parseWallet(BridgeJson.wallet(Wallet("user_42", listOf(WalletBalance("gems", "Gems", 0)))).toString())
        assertNull(wallet.balances.single().updatedAtMillis)
    }

    private fun nativeCustomerInfo(): CustomerInfo = CustomerInfo(
        appUserId = "user_42",
        originalAppUserId = null,
        firstSeenAt = Date(1_790_000_000_000L),
        requestedAt = Date(1_797_067_800_000L),
        managementUrl = "https://play.google.com/store/account/subscriptions",
        entitlements = mapOf(
            "premium" to EntitlementInfo(
                identifier = "premium",
                isActive = true,
                productId = "premium",
                store = Store.GOOGLE,
                periodType = PeriodType.TRIAL,
                purchasedAt = Date(1_796_000_000_000L),
                expiresAt = Date(1_799_000_000_000L),
                willRenew = true,
                isSandbox = true,
                billingIssueDetectedAt = null,
                unsubscribeDetectedAt = null,
                isProvisional = true,
            ),
        ),
        subscriptions = listOf(
            SubscriptionInfo(
                productId = "premium",
                store = Store.GOOGLE,
                status = SubscriptionStatus.ACTIVE,
                periodType = PeriodType.NORMAL,
                purchasedAt = Date(1_796_000_000_000L),
                originalPurchasedAt = null,
                expiresAt = Date(1_799_000_000_000L),
                willRenew = true,
                isSandbox = true,
                priceMicros = 49_990_000L,
                currency = "TRY",
            ),
        ),
        nonSubscriptions = listOf(
            NonSubscriptionTransaction(
                productId = "coins_100",
                store = Store.GOOGLE,
                purchasedAt = null,
                transactionId = "GPA.1",
                isSandbox = false,
            ),
        ),
        verification = VerificationResult.VERIFIED,
    )

    @Test
    fun nativeCustomerInfoRoundTripsIntoCommonModel() {
        val info = ModelParser.parseCustomerInfo(BridgeJson.customerInfo(nativeCustomerInfo()).toString())
        assertEquals("user_42", info.appUserId)
        assertEquals("user_42", info.originalAppUserId)
        assertEquals(1_790_000_000_000L, info.firstSeenAtMillis)
        assertEquals(1_797_067_800_000L, info.requestedAtMillis)
        assertEquals(KmpVerification.VERIFIED, info.verification)
        val premium = info.entitlements.getValue("premium")
        assertTrue(premium.isActive)
        assertEquals(KmpStore.GOOGLE, premium.store)
        assertEquals(com.monaryo.kmp.PeriodType.TRIAL, premium.periodType)
        assertEquals(1_799_000_000_000L, premium.expiresAtMillis)
        assertNull(premium.billingIssueDetectedAtMillis)
        val subscription = info.subscriptions.single()
        assertEquals(KmpStatus.ACTIVE, subscription.status)
        assertEquals(49_990_000L, subscription.priceMicros)
        assertNull(subscription.originalPurchasedAtMillis)
        assertEquals("GPA.1", info.nonSubscriptions.single().transactionId)
    }

    @Test
    fun logInAndAttributeResultsRoundTrip() {
        val logIn = ModelParser.parseLogInResult(BridgeJson.logInResult(LogInResult(nativeCustomerInfo(), created = true)).toString())
        assertTrue(logIn.created)
        assertEquals("user_42", logIn.customerInfo.appUserId)
        val attributes = ModelParser.parseSetAttributesResult(
            BridgeJson.setAttributesResult(SetAttributesResult(updated = 2, deleted = 1, ignored = listOf("\$ip"))).toString(),
        )
        assertEquals(com.monaryo.kmp.SetAttributesResult(2, 1, listOf("\$ip")), attributes)
    }

    @Test
    fun offersRoundTripInBothDirections() {
        val native = StoreOffer(
            store = Store.GOOGLE,
            kind = OfferKind.OFFER_CODE,
            productId = "premium",
            offerIdentifier = "code1",
            displayName = "Kod",
            isEligible = true,
            requiresSignature = false,
            code = "ABC123",
            redemptionUrl = "https://play.google.com/redeem?code=ABC123",
        )
        val common = ModelParser.parseOffers(BridgeJson.offers(listOf(native)).toString()).single()
        assertEquals(KmpStore.GOOGLE, common.store)
        assertEquals(KmpOfferKind.OFFER_CODE, common.kind)
        assertEquals("ABC123", common.code)
        // Ortak modelden köprüye dönen sözleşme nesnesi aynı yerel teklifi üretir.
        assertEquals(native, BridgeJson.offer(ModelParser.offerToJson(common)))

        val missing = assertFailsWith<BridgeFailure> { BridgeJson.offer(JsonObject(mapOf("productId" to JsonNull))) }
        assertEquals("validation_failed", missing.code)
    }

    @Test
    fun attributesAndCustomerCenterOptionsAreDecoded() {
        assertEquals(mapOf("plan" to "pro", "eski" to null), BridgeJson.attributes("""{"plan":"pro","eski":null}"""))
        val invalid = assertFailsWith<BridgeFailure> { BridgeJson.attributes("""{"seviye":3}""") }
        assertEquals(mapOf("seviye" to "invalid_value"), invalid.fields)
        assertEquals("validation_failed", assertFailsWith<BridgeFailure> { BridgeJson.attributes("[]") }.code)

        val options = BridgeJson.customerCenterOptions(
            Json.parseToJsonElement(
                """{"supportEmail":"destek@example.com","supportUrl":"","localeOverride":"tr-TR","strings":{"title":"Aboneliğim","bad":1}}""",
            ).jsonObject,
        )
        assertEquals("destek@example.com", options.supportEmail)
        assertNull(options.supportUrl)
        assertEquals(Locale.forLanguageTag("tr-TR"), options.localeOverride)
        assertEquals(mapOf("title" to "Aboneliğim"), options.strings)
        assertNull(BridgeJson.customerCenterOptions(null).supportEmail)
    }

    @Test
    fun flowResultRoundTripsThroughTheSharedParser() {
        val completed = ModelParser.parseFlowResult(
            BridgeJson.flowResult(
                FlowResult(FlowStatus.COMPLETED, mapOf("goal" to listOf("work"), "topics" to listOf("notes", "habits")), "offer"),
            ).toString(),
        )
        assertEquals(
            KmpFlowResult.Completed(mapOf("goal" to listOf("work"), "topics" to listOf("notes", "habits")), "offer"),
            completed,
        )
        // Akış yüklenirken kapatıldıysa son ekran yoktur.
        val dismissed = BridgeJson.flowResult(FlowResult(FlowStatus.DISMISSED, emptyMap(), null))
        assertFalse(dismissed.containsKey("lastScreenId"))
        assertEquals(KmpFlowResult.Dismissed(emptyMap(), null), ModelParser.parseFlowResult(dismissed.toString()))

        val notFound = ModelParser.exceptionFromPayload(
            BridgeErrors.describe(
                NativeMonaryoException(code = NativeMonaryoException.FLOW_NOT_FOUND, message = "Akış yayında değil", status = 404),
            ).toJson(),
        )
        assertEquals(MonaryoErrorCode.FLOW_NOT_FOUND, notFound.code)
        assertEquals(404, notFound.status)
    }

    @Test
    fun nativeErrorsKeepCodeStatusAndFields() {
        val failure = BridgeErrors.describe(
            NativeMonaryoException(
                code = NativeMonaryoException.STORE_PROBLEM,
                message = "Play hatası",
                status = 503,
                traceId = "trace-9",
                fields = mapOf("a" to "b"),
            ),
        )
        val error = ModelParser.exceptionFromPayload(failure.toJson())
        assertEquals(MonaryoErrorCode.STORE_ERROR, error.code)
        assertEquals("store_problem", error.nativeCode)
        assertEquals(503, error.status)
        assertEquals("trace-9", error.traceId)
        assertEquals(mapOf("a" to "b"), error.fields)
        assertEquals("configuration_error", BridgeErrors.describe(IllegalArgumentException("baseUrl geçersiz")).code)
        assertEquals("unknown_error", BridgeErrors.describe(IllegalStateException("x")).code)
    }

    @Test
    fun nativeStoreFailuresCarryReasonAndStoreCode() {
        // Yerel SDK iptal ve bekleme hatalarına nedeni kendisi yazar; köprü `code` değerine dokunmadan iletir.
        val cancelled = ModelParser.exceptionFromPayload(BridgeErrors.describe(NativeMonaryoException.PurchaseCancelled()).toJson())
        assertEquals(MonaryoErrorCode.PURCHASE_CANCELLED, cancelled.code)
        assertEquals(PurchaseFailureReason.CANCELLED, cancelled.failureReason)
        assertNull(cancelled.storeCode)
        val pending = ModelParser.exceptionFromPayload(BridgeErrors.describe(NativeMonaryoException.PurchasePending()).toJson())
        assertEquals(MonaryoErrorCode.PAYMENT_PENDING, pending.code)
        assertEquals(PurchaseFailureReason.PENDING, pending.failureReason)

        val payload = BridgeFailure(
            code = NativeMonaryoException.STORE_PROBLEM,
            message = "Play hizmeti yanıt vermiyor",
            failureReason = com.monaryo.PurchaseFailureReason.STORE_UNAVAILABLE,
            storeCode = "SERVICE_UNAVAILABLE(2)",
        ).toJson()
        val store = ModelParser.exceptionFromPayload(payload)
        assertEquals(MonaryoErrorCode.STORE_ERROR, store.code)
        assertEquals(PurchaseFailureReason.STORE_UNAVAILABLE, store.failureReason)
        assertEquals("SERVICE_UNAVAILABLE(2)", store.storeCode)

        // Mağaza dışı hatada alanlar yüke hiç yazılmaz.
        val server = BridgeErrors.describe(NativeMonaryoException(code = NativeMonaryoException.RATE_LIMITED, message = "Yavaşlayın", status = 429))
        assertFalse(server.toJson().containsKey("failureReason"))
        assertFalse(server.toJson().containsKey("storeCode"))
    }

    @Test
    fun failureReasonConstantsMatchTheNativeSdk() {
        assertEquals(
            listOf(
                com.monaryo.PurchaseFailureReason.CANCELLED, com.monaryo.PurchaseFailureReason.PENDING,
                com.monaryo.PurchaseFailureReason.NETWORK_ERROR, com.monaryo.PurchaseFailureReason.STORE_UNAVAILABLE,
                com.monaryo.PurchaseFailureReason.BILLING_UNAVAILABLE, com.monaryo.PurchaseFailureReason.INSUFFICIENT_FUNDS,
                com.monaryo.PurchaseFailureReason.FEATURE_NOT_SUPPORTED,
                com.monaryo.PurchaseFailureReason.PRODUCT_NOT_AVAILABLE, com.monaryo.PurchaseFailureReason.PRODUCT_ALREADY_OWNED,
                com.monaryo.PurchaseFailureReason.PRODUCT_NOT_OWNED, com.monaryo.PurchaseFailureReason.OFFER_NOT_ELIGIBLE,
                com.monaryo.PurchaseFailureReason.OFFER_INVALID, com.monaryo.PurchaseFailureReason.NOT_ENTITLED,
                com.monaryo.PurchaseFailureReason.DEVELOPER_ERROR, com.monaryo.PurchaseFailureReason.STORE_PROBLEM,
            ),
            listOf(
                PurchaseFailureReason.CANCELLED, PurchaseFailureReason.PENDING, PurchaseFailureReason.NETWORK_ERROR,
                PurchaseFailureReason.STORE_UNAVAILABLE, PurchaseFailureReason.BILLING_UNAVAILABLE,
                PurchaseFailureReason.INSUFFICIENT_FUNDS,
                PurchaseFailureReason.FEATURE_NOT_SUPPORTED, PurchaseFailureReason.PRODUCT_NOT_AVAILABLE,
                PurchaseFailureReason.PRODUCT_ALREADY_OWNED, PurchaseFailureReason.PRODUCT_NOT_OWNED,
                PurchaseFailureReason.OFFER_NOT_ELIGIBLE, PurchaseFailureReason.OFFER_INVALID, PurchaseFailureReason.NOT_ENTITLED,
                PurchaseFailureReason.DEVELOPER_ERROR, PurchaseFailureReason.STORE_PROBLEM,
            ),
        )
        // Ortak düzey adları yerel SDK'nın köprü adlarıyla aynıdır.
        assertEquals(LogLevel.entries.map { it.value }, com.monaryo.kmp.LogLevel.entries.map { it.value })
    }

    @Test
    fun accountIdentifiersMatchTheNativeSdk() {
        // Yerel SDK `obfuscatedAccountId` için JDK'nın SHA-256'sını kullanır; ortak saf gerçekleme aynı sonucu vermelidir.
        for (appUserId in listOf("user_42", "\$anon:6f1c2b9e-1d3a-4f6b-8c2d-0a1b2c3d4e5f", "kullanıcı_ş", "", "a".repeat(200))) {
            val expected = java.security.MessageDigest.getInstance("SHA-256").digest(appUserId.toByteArray(Charsets.UTF_8))
                .joinToString("") { "%02x".format(it) }
            assertEquals(expected, Monaryo.obfuscatedAccountId(appUserId))
            val token = Monaryo.appAccountToken(appUserId).replace("-", "")
            assertEquals(expected.substring(0, 12), token.substring(0, 12))
            assertEquals('5', token[12])
            assertEquals(expected.substring(13, 16), token.substring(13, 16))
            assertTrue(token[16] in "89ab")
            assertEquals(expected.substring(17, 32), token.substring(17, 32))
        }
    }

    @Test
    fun logLevelAndPlatformOnlyCallsGoThroughTheProtocol() {
        val results = mutableListOf<Triple<Int, Boolean, String>>()
        AndroidNativeBridge.setHandlers({ id, success, json -> results += Triple(id, success, json) }, {})
        // Günlük düzeyi yapılandırmadan bağımsızdır ve yerel SDK'ya hemen yazılır.
        AndroidNativeBridge.invoke(1, "setLogLevel", """{"level":"debug"}""")
        assertTrue(results.last().second)
        assertEquals(LogLevel.DEBUG, NativeMonaryo.logLevel)
        AndroidNativeBridge.invoke(2, "setLogLevel", """{"level":"verbose"}""")
        AndroidNativeBridge.invoke(3, "setLogLevel", "{}")
        AndroidNativeBridge.invoke(4, "showInAppMessages", "{}")
        AndroidNativeBridge.invoke(5, "purchaseIntent", """{"productIdentifier":"coins_100"}""")
        val codes = results.drop(1).map { ModelParser.exceptionFromPayload(Json.parseToJsonElement(it.third).jsonObject).code }
        assertEquals(
            listOf(
                MonaryoErrorCode.VALIDATION_FAILED, MonaryoErrorCode.VALIDATION_FAILED, MonaryoErrorCode.NOT_CONFIGURED,
                MonaryoErrorCode.UNSUPPORTED_PLATFORM,
            ),
            codes,
        )
        // Geçersiz düzey var olan ayarı değiştirmez.
        assertEquals(LogLevel.DEBUG, NativeMonaryo.logLevel)
        // App Store niyeti Android'de yoktur; dinleyici kaydı zararsızdır.
        AndroidNativeBridge.setPurchaseIntentHandler { }
        AndroidNativeBridge.setPurchaseIntentHandler(null)
    }

    @Test
    fun bridgeReportsMissingContextAndUnconfiguredCallsThroughTheProtocol() = runTest {
        // JVM testinde ContentProvider çalışmaz: uygulama bağlamı yoktur ve yapılandırma açık bir hatayla döner.
        val error = assertFailsWith<MonaryoException> { Monaryo.configure(apiKey = "mpk_ornek_anahtar") }
        assertEquals(MonaryoErrorCode.CONFIGURATION_ERROR, error.code)
        assertTrue(error.message!!.contains("MonaryoKmpInitProvider"))

        val results = mutableListOf<Triple<Int, Boolean, String>>()
        AndroidNativeBridge.setHandlers({ id, success, json -> results += Triple(id, success, json) }, {})
        AndroidNativeBridge.invoke(1, "getAppUserId", "{}")
        AndroidNativeBridge.invoke(2, "presentPaywall", "{}")
        AndroidNativeBridge.invoke(3, "bilinmeyen", "{}")
        AndroidNativeBridge.invoke(4, "getOfferings", "[]")
        AndroidNativeBridge.invoke(5, "presentFlow", "{}")
        AndroidNativeBridge.invoke(6, "presentFlow", """{"flowId":"onboarding","handlesNotifications":true}""")
        AndroidNativeBridge.invoke(7, "resolveFlowNotifications", """{"granted":true}""")
        assertEquals(listOf(1, 2, 3, 4, 5, 6, 7), results.map { it.first })
        assertFalse(results.any { it.second })
        val codes = results.map { ModelParser.exceptionFromPayload(Json.parseToJsonElement(it.third).jsonObject).code }
        assertEquals(
            listOf(
                MonaryoErrorCode.NOT_CONFIGURED, MonaryoErrorCode.NOT_CONFIGURED, MonaryoErrorCode.UNKNOWN_ERROR,
                MonaryoErrorCode.VALIDATION_FAILED, MonaryoErrorCode.VALIDATION_FAILED, MonaryoErrorCode.NOT_CONFIGURED,
                MonaryoErrorCode.VALIDATION_FAILED,
            ),
            codes,
        )
        // Bilinmeyen istek kimliği yok sayılır; çağrı yine başarıyla sonuçlanır.
        AndroidNativeBridge.invoke(8, "resolveFlowNotifications", """{"requestId":"bilinmeyen","granted":true}""")
        assertTrue(results.last().second)
        assertEquals("android", AndroidNativeBridge.platformName)
    }
}
