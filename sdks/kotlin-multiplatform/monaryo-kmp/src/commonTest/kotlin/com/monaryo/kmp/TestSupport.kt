package com.monaryo.kmp

import com.monaryo.kmp.internal.NativeBridge
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonObjectBuilder
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put
import kotlin.test.assertEquals
import kotlin.test.fail

/** Sahte köprünün bir çağrıya vereceği yanıt. */
internal sealed interface Reply {
    /** `{"value": …}` ile başarılı sonuç. */
    data class Value(val value: JsonElement) : Reply

    /** Ham hata yükü (`{code, message, …}`). */
    data class Failure(val payload: JsonObject) : Reply

    /** Ham, çözülmemiş yanıt metni (bozuk yük testleri). */
    data class Raw(val success: Boolean, val json: String) : Reply

    /** Yanıt verilmez; test [FakeNativeBridge.complete] ile sonradan tamamlar. */
    data object Pending : Reply

    /** Köprü çağrısı istisna fırlatır (yerel simge bulunamadı gibi). */
    data class Throw(val error: Throwable) : Reply
}

/** Yerel SDK yerine geçen, çağrıları kaydeden sahte köprü. */
internal class FakeNativeBridge(override val platformName: String = "ios") : NativeBridge {
    data class Call(val requestId: Int, val method: String, val args: JsonObject)

    val calls = mutableListOf<Call>()
    var responder: (Call) -> Reply = { call -> defaultReply(call) }
    private var onResult: ((Int, Boolean, String) -> Unit)? = null
    private var onCustomerInfo: ((String) -> Unit)? = null
    private var onFlowNotifications: ((String) -> Unit)? = null
    private var onPurchaseIntent: ((String) -> Unit)? = null

    /** App Store satın alma niyetlerini dinleyen var mı? */
    val handlesPurchaseIntents: Boolean get() = onPurchaseIntent != null

    override fun setPurchaseIntentHandler(handler: ((json: String) -> Unit)?) {
        onPurchaseIntent = handler
    }

    /** Yerel köprünün ertelediği App Store satın almasını (`PurchaseIntent`) taklit eder. */
    fun emitPurchaseIntent(json: String) {
        (onPurchaseIntent ?: fail("Köprüye satın alma niyeti geri çağrısı kaydedilmedi."))(json)
    }

    /** Akış bildirim izni isteklerini dinleyen var mı? */
    val handlesFlowNotifications: Boolean get() = onFlowNotifications != null

    override fun setFlowNotificationsHandler(handler: ((requestId: String) -> Unit)?) {
        onFlowNotifications = handler
    }

    /** Yerel akışın "bildirim izni iste" eylemini taklit eder. */
    fun requestFlowNotifications(requestId: String) {
        (onFlowNotifications ?: fail("Köprüye akış bildirim geri çağrısı kaydedilmedi."))(requestId)
    }

    override fun setHandlers(onResult: (requestId: Int, success: Boolean, json: String) -> Unit, onCustomerInfo: (json: String) -> Unit) {
        this.onResult = onResult
        this.onCustomerInfo = onCustomerInfo
    }

    override fun invoke(requestId: Int, method: String, argsJson: String) {
        val call = Call(requestId, method, Json.parseToJsonElement(argsJson).jsonObject)
        calls += call
        when (val reply = responder(call)) {
            is Reply.Value -> complete(requestId, reply)
            is Reply.Failure -> complete(requestId, reply)
            is Reply.Raw -> complete(requestId, reply)
            is Reply.Throw -> throw reply.error
            Reply.Pending -> Unit
        }
    }

    fun complete(requestId: Int, reply: Reply) {
        val handler = onResult ?: fail("Köprüye geri çağrı kaydedilmedi.")
        when (reply) {
            is Reply.Value -> handler(requestId, true, buildJsonObject { put("value", reply.value) }.toString())
            is Reply.Failure -> handler(requestId, false, reply.payload.toString())
            is Reply.Raw -> handler(requestId, reply.success, reply.json)
            else -> fail("Tamamlanamayan yanıt türü: $reply")
        }
    }

    /** Yerel `customerInfoStream` / `customerInfoFlow` bildirimini taklit eder. */
    fun emitCustomerInfo(json: String) {
        (onCustomerInfo ?: fail("Köprüye olay geri çağrısı kaydedilmedi."))(json)
    }

    fun lastCall(method: String): Call = calls.lastOrNull { it.method == method } ?: fail("'$method' çağrılmadı: ${calls.map { it.method }}")

    fun count(method: String): Int = calls.count { it.method == method }

    companion object {
        /** Yöntemine göre geçerli bir varsayılan yanıt. */
        fun defaultReply(call: Call): Reply = when (call.method) {
            "configure", "presentOfferCodeRedemption", "resolveFlowNotifications", "setLogLevel", "showInAppMessages", "deferStoreMessages",
            "setPaywallVariables" ->
                Reply.Value(JsonNull)
            "getAppUserId" -> Reply.Value(JsonPrimitive("user_42"))
            "isAnonymous" -> Reply.Value(JsonPrimitive(false))
            "getCustomerInfo", "restorePurchases", "syncPurchases", "recordPurchase", "recordAmazonPurchase", "logOut",
            "redeemWebPurchase", "purchaseOnWeb" -> text(Fixtures.CUSTOMER_INFO)
            "isWebPurchaseAvailable" -> Reply.Value(JsonPrimitive(true))
            "getOfferings" -> text(Fixtures.OFFERINGS)
            "getOffers" -> text(Fixtures.OFFERS)
            "purchasePackage", "purchasePackageWithOffer", "changeSubscription", "purchaseIntent" -> text(Fixtures.PURCHASE)
            "logIn" -> text("""{"customerInfo":${Fixtures.CUSTOMER_INFO},"created":true}""")
            "setAttributes" -> text("""{"updated":1,"deleted":0,"ignored":[]}""")
            "collectAppleAdsAttribution" -> Reply.Value(JsonPrimitive("pending"))
            "getWallet" -> text(Fixtures.WALLET)
            "getWalletTransactions" -> text("""{"transactions":[],"verification":"verified"}""")
            "spendCurrency" -> text(Fixtures.WALLET_OPERATION)
            "presentPaywall" -> text("""{"type":"cancelled"}""")
            "presentCustomerCenter" -> text("""{"type":"dismissed"}""")
            "presentFlow" -> text(Fixtures.FLOW_COMPLETED)
            else -> Reply.Failure(buildJsonObject { put("code", "unknown_error"); put("message", "Bilinmeyen köprü yöntemi: ${call.method}") })
        }

        /** Model JSON'u köprülerde `value` içinde metin olarak taşınır. */
        fun text(json: String): Reply = Reply.Value(JsonPrimitive(json))

        fun failure(code: String, message: String = code, build: JsonObjectBuilder.() -> Unit = {}): Reply =
            Reply.Failure(buildJsonObject { put("code", code); put("message", message); build() })
    }
}

/** Örnek anahtar: gerçek değildir; yalnız biçim doğrulamasından geçer. */
internal const val SAMPLE_PUBLIC_KEY: String = "mpk_ornek_anahtar"

internal suspend fun assertMonaryoError(code: String, block: suspend () -> Unit): MonaryoException {
    try {
        block()
    } catch (error: MonaryoException) {
        assertEquals(code, error.code, "Beklenmeyen hata: $error")
        return error
    }
    fail("'$code' hatası bekleniyordu, hata fırlatılmadı.")
}

/** Köprü yanıtlarının sözleşme biçimindeki örnekleri (Unity/React Native/Capacitor köprüleriyle aynı biçim). */
internal object Fixtures {
    const val CUSTOMER_INFO: String = """
    {
      "appUserId": "user_42",
      "originalAppUserId": "${'$'}anon:6f1c2b9e-1d3a-4f6b-8c2d-0a1b2c3d4e5f",
      "firstSeenAt": "2026-11-01T08:00:00Z",
      "requestedAt": "2026-12-12T09:30:00Z",
      "managementUrl": "https://apps.apple.com/account/subscriptions",
      "entitlements": {
        "premium": {
          "identifier": "premium", "isActive": true, "productId": "com.example.premium.annual", "store": "apple",
          "periodType": "trial", "purchasedAt": "2026-12-01T10:00:00Z", "expiresAt": "2027-12-01T10:00:00.500Z",
          "willRenew": true, "isSandbox": false, "billingIssueDetectedAt": null, "unsubscribeDetectedAt": null
        },
        "legacy": {
          "identifier": "legacy", "isActive": false, "productId": "com.example.legacy", "store": "galaxy",
          "periodType": "promo", "willRenew": false, "isSandbox": true
        }
      },
      "subscriptions": [
        {
          "productId": "com.example.premium.annual", "store": "apple", "status": "in_grace_period", "periodType": "normal",
          "purchasedAt": "2026-12-01T10:00:00Z", "originalPurchasedAt": "2025-12-01T13:00:00+03:00",
          "expiresAt": "2027-12-01T10:00:00Z", "willRenew": true, "isSandbox": false,
          "priceMicros": 599990000, "currency": "TRY"
        }
      ],
      "nonSubscriptions": [
        {"productId": "coins_100", "store": "google", "purchasedAt": "2026-10-10T00:00:00Z", "transactionId": "GPA.1", "isSandbox": true}
      ],
      "verification": "verified"
    }"""

    const val OFFERINGS: String = """
    {
      "currentOfferingId": "default",
      "offerings": [
        {
          "identifier": "default",
          "description": "Varsayılan teklif",
          "metadata": {"badge": "En popüler", "discount": 20, "ratio": 0.5, "flags": [true, null], "nested": {"k": "v"}},
          "availablePackages": [
            {"identifier": "${'$'}annual", "product": {
              "identifier": "com.example.premium.annual", "title": "Yıllık", "description": "Yıllık üyelik",
              "price": 599.99, "priceString": "₺599,99", "priceMicros": 599990000, "currencyCode": "TRY",
              "subscriptionPeriod": "P1Y", "basePlanId": "annual-base"}},
            {"identifier": "coins", "product": {
              "identifier": "coins_100", "price": 0, "priceString": "", "priceMicros": 0, "isTestStoreProduct": true}}
          ]
        },
        {"identifier": "winback", "metadata": {}, "availablePackages": []}
      ]
    }"""

    const val OFFERS: String = """
    {"offers": [
      {"store": "apple", "kind": "promotional", "productId": "com.example.premium.annual", "offerIdentifier": "promo50",
       "displayName": "%50 indirim", "eligible": true, "requiresSignature": true, "code": null, "redemptionUrl": null},
      {"store": "google", "kind": "offer_code", "productId": "premium", "offerIdentifier": "code1",
       "displayName": "Kod", "eligible": true, "requiresSignature": false, "code": "ABC123",
       "redemptionUrl": "https://play.google.com/redeem?code=ABC123"},
      {"store": "apple", "kind": "future_kind", "productId": "p", "offerIdentifier": "o"}
    ]}"""

    const val WALLET: String = """
    {"appUserId": "user_42", "verification": "verified", "balances": [
      {"currency": "coins", "name": "Coins", "balance": 0},
      {"currency": "gems", "name": "Gems", "balance": 9007199254740993, "updatedAt": "2026-12-12T09:30:00Z"}
    ]}"""

    const val WALLET_OPERATION: String = """
    {"appUserId": "user_42", "verification": "verified",
     "transaction": {"id": "t1", "currency": "gems", "amount": -50, "reason": "spend", "balanceAfter": 300,
       "reference": "sword", "createdAt": "2026-12-12T09:31:00Z"},
     "balance": {"currency": "gems", "balance": 300}}"""

    const val PURCHASE: String =
        """{"customerInfo":$CUSTOMER_INFO,"productIdentifier":"com.example.premium.annual","transactionIdentifier":"2000001"}"""

    const val FLOW_COMPLETED: String =
        """{"type":"completed","answers":{"goal":["work"],"topics":["notes","habits"]},"lastScreenId":"offer"}"""

    /** [CUSTOMER_INFO] ile aynı içerik, yalnız `requestedAt` farklı. */
    val CUSTOMER_INFO_LATER: String = CUSTOMER_INFO.replace("2026-12-12T09:30:00Z", "2026-12-12T09:45:00Z")

    /** Hakkı sona ermiş abone. */
    val CUSTOMER_INFO_EXPIRED: String = CUSTOMER_INFO.replace("\"isActive\": true", "\"isActive\": false")
}
