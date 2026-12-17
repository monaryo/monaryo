@file:OptIn(InternalMonaryoApi::class)

package com.monaryo

import android.app.Activity
import com.android.billingclient.api.ProductDetails
import com.android.billingclient.api.Purchase
import com.monaryo.amazon.AmazonBillingClient
import com.monaryo.amazon.AmazonBillingException
import com.monaryo.amazon.AmazonProduct
import com.monaryo.amazon.AmazonProductType
import com.monaryo.amazon.AmazonPurchaseFailure
import com.monaryo.amazon.AmazonPurchaseOutcome
import com.monaryo.amazon.AmazonPurchases
import com.monaryo.amazon.AmazonReceipt
import com.monaryo.amazon.AmazonUser
import com.monaryo.amazon.InternalMonaryoApi
import com.monaryo.internal.BillingGateway
import com.monaryo.internal.DeviceInfo
import com.monaryo.internal.HttpClient
import com.monaryo.internal.HttpRequest
import com.monaryo.internal.HttpResponse
import com.monaryo.internal.InAppMessageResponse
import com.monaryo.internal.KeyValueStore
import com.monaryo.internal.Logger
import com.monaryo.internal.ProductType
import com.monaryo.internal.PurchaseFlowResult
import com.monaryo.internal.SubscriptionReplacement
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.SharedFlow
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.util.Collections

/** Sözleşmedeki örnek gövdeler. */
internal object Fixtures {
    val SUBSCRIBER = """
        {
          "subscriber": {
            "appUserId": "user_42",
            "originalAppUserId": "${'$'}anon:3f1c",
            "firstSeenAt": "2026-12-01T10:00:00Z",
            "requestedAt": "2026-12-12T09:30:00Z",
            "managementUrl": "https://apps.apple.com/account/subscriptions",
            "entitlements": {
              "premium": {
                "identifier": "premium",
                "isActive": true,
                "productId": "com.acme.premium.annual",
                "store": "apple",
                "periodType": "normal",
                "purchasedAt": "2026-12-01T10:05:00Z",
                "expiresAt": "2027-12-01T10:05:00Z",
                "willRenew": true,
                "isSandbox": false,
                "billingIssueDetectedAt": null,
                "unsubscribeDetectedAt": null
              }
            },
            "subscriptions": [
              {
                "productId": "com.acme.premium.annual",
                "store": "apple",
                "status": "active",
                "periodType": "normal",
                "purchasedAt": "2026-12-01T10:05:00Z",
                "originalPurchasedAt": "2026-12-01T10:05:00Z",
                "expiresAt": "2027-12-01T10:05:00Z",
                "willRenew": true,
                "isSandbox": false,
                "priceMicros": 59990000,
                "currency": "USD"
              }
            ],
            "nonSubscriptions": [
              { "productId": "com.acme.coins.100", "store": "google", "purchasedAt": "2026-12-03T08:00:00Z", "transactionId": "GPA.1234-5678", "isSandbox": false }
            ]
          }
        }
    """.trimIndent()

    val OFFERINGS = """
        {
          "currentOfferingId": "default",
          "offerings": [
            {
              "identifier": "default",
              "description": "Standart teklif",
              "metadata": {},
              "packages": [
                { "identifier": "${'$'}annual", "platformProductIds": { "apple": "com.acme.premium.annual", "google": "premium_annual:annual-base" } },
                { "identifier": "${'$'}monthly", "platformProductIds": { "apple": "com.acme.premium.monthly", "google": "premium_monthly:monthly-base" } }
              ]
            }
          ]
        }
    """.trimIndent()

    val ERROR_422 = """
        { "status": 422, "code": "validation_failed", "title": "Unprocessable Entity", "detail": "", "fields": { "appUserId": "required" }, "trace_id": "6a94abc" }
    """.trimIndent()

    /** Verilen kullanıcı ve haklarla basit bir abone gövdesi üretir. */
    fun subscriber(appUserId: String, activeEntitlement: String? = null, extra: String = ""): String {
        val entitlements = if (activeEntitlement == null) "{}" else """
            { "$activeEntitlement": { "identifier": "$activeEntitlement", "isActive": true, "productId": "p", "store": "google",
              "periodType": "normal", "purchasedAt": "2026-12-01T10:05:00Z", "expiresAt": null, "willRenew": false, "isSandbox": true } }
        """.trimIndent()
        return """{ "subscriber": { "appUserId": "$appUserId", "originalAppUserId": "$appUserId", "entitlements": $entitlements,
            "subscriptions": [], "nonSubscriptions": [] } $extra }"""
    }
}

/** Kayıtlı yanıtları sırayla döndüren sahte HTTP istemcisi. */
internal class FakeHttpClient(private val events: MutableList<String> = Collections.synchronizedList(mutableListOf())) :
    HttpClient {
    val requests: MutableList<HttpRequest> = Collections.synchronizedList(mutableListOf())
    private val handlers = ArrayDeque<(HttpRequest) -> HttpResponse>()
    var fallback: ((HttpRequest) -> HttpResponse)? = null

    /**
     * Doluysa `POST /sdk/v1/events` istekleri sıradaki yanıtları tüketmeden buraya gider ve [eventRequests] içinde
     * tutulur; böylece SDK'nın kendiliğinden gönderdiği satın alma olayları öteki isteklerin sırasını bozmaz.
     */
    var eventsResponder: ((HttpRequest) -> HttpResponse)? = null
    val eventRequests: MutableList<HttpRequest> = Collections.synchronizedList(mutableListOf())

    /** [eventRequests] içindeki bütün olaylar, gönderim sırasıyla. */
    fun sentEvents(): List<JSONObject> = eventRequests.toList().flatMap { request ->
        val array = JSONObject(request.body!!).getJSONArray("events")
        (0 until array.length()).map(array::getJSONObject)
    }

    fun enqueue(status: Int, body: String?, headers: Map<String, String> = emptyMap()) {
        handlers.addLast { HttpResponse(status, body, headers) }
    }

    fun enqueueIOException() {
        handlers.addLast { throw IOException("bağlantı yok") }
    }

    override suspend fun execute(request: HttpRequest): HttpResponse {
        val responder = eventsResponder
        if (responder != null && request.url.endsWith("/sdk/v1/events")) {
            eventRequests += request
            return responder(request)
        }
        requests += request
        events += "${request.method} ${request.url.substringAfter("://").substringAfter('/').let { "/$it" }}"
        val handler = synchronized(handlers) { handlers.removeFirstOrNull() } ?: fallback
            ?: error("Beklenmeyen istek: ${request.method} ${request.url}")
        return handler(request)
    }
}

/** Sahte Play Billing. */
internal class FakeBillingGateway(private val events: MutableList<String>) : BillingGateway {
    val updates = MutableSharedFlow<List<Purchase>>(extraBufferCapacity = 8)
    override val purchaseUpdates: SharedFlow<List<Purchase>> = updates

    var products: Map<ProductType, List<ProductDetails>> = emptyMap()
    var purchasesByType: Map<ProductType, List<Purchase>> = emptyMap()
    var nextFlowResult: PurchaseFlowResult = PurchaseFlowResult.Cancelled
    val consumed: MutableList<String> = mutableListOf()
    val productQueries: MutableList<Pair<ProductType, List<String>>> = mutableListOf()
    var launchedOfferToken: String? = null
    var launchedAccountId: String? = null
    var launchedReplacement: SubscriptionReplacement? = null
    var ended: Boolean = false
    var inAppMessageResponse = InAppMessageResponse(subscriptionStatusUpdated = false)
    var inAppMessageError: MonaryoException? = null
    var queryError: MonaryoException? = null

    /** Play satın alma ekranı açıkken çalışır (örn. etkinliğin öne gelmesini canlandırmak için). */
    var onLaunch: () -> Unit = {}

    override suspend fun queryProductDetails(productIds: List<String>, type: ProductType): List<ProductDetails> {
        productQueries += type to productIds
        return products[type].orEmpty().filter { it.productId in productIds }
    }

    override suspend fun launchPurchaseFlow(
        activity: Activity,
        productDetails: ProductDetails,
        offerToken: String?,
        obfuscatedAccountId: String?,
        replacement: SubscriptionReplacement?,
    ): PurchaseFlowResult {
        events += "launch:${productDetails.productId}"
        onLaunch()
        launchedOfferToken = offerToken
        launchedAccountId = obfuscatedAccountId
        launchedReplacement = replacement
        return nextFlowResult
    }

    override suspend fun queryPurchases(type: ProductType): List<Purchase> {
        events += "query:${type.value}"
        queryError?.let { throw it }
        return purchasesByType[type].orEmpty()
    }

    override suspend fun showInAppMessages(activity: Activity): InAppMessageResponse {
        events += "inAppMessages"
        inAppMessageError?.let { throw it }
        return inAppMessageResponse
    }

    override suspend fun consume(purchaseToken: String) {
        events += "consume:$purchaseToken"
        consumed += purchaseToken
    }

    override fun endConnection() {
        ended = true
    }
}

/** Sahte Amazon istemcisi. */
internal class FakeAmazonClient(private val events: MutableList<String>) : AmazonBillingClient {
    var user = AmazonUser("amzn-user", "US")
    var products: List<AmazonProduct> = emptyList()
    var outcome: AmazonPurchaseOutcome = AmazonPurchaseOutcome.Failed(AmazonPurchaseFailure.FAILED)
    var unfulfilled: List<AmazonReceipt> = emptyList()
    var history: List<AmazonReceipt> = emptyList()
    var queryError: AmazonBillingException? = null

    override suspend fun getUser(): AmazonUser = user

    override suspend fun getProducts(skus: Set<String>): List<AmazonProduct> {
        queryError?.let { throw it }
        events += "products:${skus.sorted().joinToString(",")}"
        return products.filter { it.sku in skus }
    }

    override suspend fun purchase(sku: String): AmazonPurchaseOutcome {
        events += "purchase:$sku"
        return outcome
    }

    override suspend fun modifySubscription(sku: String, immediate: Boolean): AmazonPurchaseOutcome {
        events += "modify:$sku:$immediate"
        return outcome
    }

    override suspend fun getPurchases(all: Boolean): AmazonPurchases {
        queryError?.let { throw it }
        events += "updates:$all"
        return AmazonPurchases(user, if (all) history else unfulfilled)
    }

    override fun notifyFulfilled(receiptId: String) {
        events += "fulfilled:$receiptId"
    }

    companion object {
        fun subscription(sku: String, price: String, period: String? = "P1M", trial: String? = null) = AmazonProduct(
            sku, AmazonProductType.SUBSCRIPTION, "Başlık $sku", "Açıklama", price, period, trial, introductoryPrice = null,
        )

        fun receipt(id: String, termSku: String, canceled: Boolean = false) =
            AmazonReceipt(id, "parent", termSku, AmazonProductType.SUBSCRIPTION, canceled)
    }
}

internal class InMemoryStore : KeyValueStore {
    val values: MutableMap<String, Any> = mutableMapOf()
    override fun getString(key: String): String? = values[key] as? String
    override fun putString(key: String, value: String) {
        values[key] = value
    }

    override fun getLong(key: String): Long? = values[key] as? Long
    override fun putLong(key: String, value: Long) {
        values[key] = value
    }

    override fun remove(vararg keys: String) {
        keys.forEach { values.remove(it) }
    }
}

internal object NoopLogger : Logger {
    override fun debug(message: String) = Unit
    override fun info(message: String) = Unit
    override fun warn(message: String, error: Throwable?) = Unit
    override fun error(message: String, error: Throwable?) = Unit
}

/** Test ortamını bir arada tutar. */
internal class TestEnv(
    val store: InMemoryStore = InMemoryStore(),
    var now: Long = 1_000_000L,
    /** `false` ise olay istekleri de öteki istekler gibi sıradaki yanıtları tüketir (olay kuyruğu testleri). */
    captureEvents: Boolean = true,
) {
    val events: MutableList<String> = Collections.synchronizedList(mutableListOf())
    val http = FakeHttpClient(events).apply {
        if (captureEvents) eventsResponder = { HttpResponse(200, """{ "accepted": 1, "duplicates": 0 }""") }
    }

    /** SDK'nın kaydettiği "uygulama öne geldi" geri çağrısı. */
    var onResume: (() -> Unit)? = null
    val billing = FakeBillingGateway(events)
    val amazon = FakeAmazonClient(events)
    var amazonClientCreated = false
    var unclaimedAmazonPurchase: () -> Unit = {}
    val sleeps: MutableList<Long> = mutableListOf()
    var country: String? = null
    var appVersion: String? = null
    var isDebuggable = false
    private val deviceInfo = object : DeviceInfo {
        override val country: String? get() = this@TestEnv.country
        override val appVersion: String? get() = this@TestEnv.appVersion
        override val isDebuggable: Boolean get() = this@TestEnv.isDebuggable
    }

    fun create(
        appUserId: String? = null,
        consumables: Set<String> = emptySet(),
        syncOnStart: Boolean = false,
        verification: EntitlementVerificationMode = EntitlementVerificationMode.INFORMATIONAL,
        signingKeys: List<String> = emptyList(),
        useTestStore: Boolean = false,
        observerMode: Boolean = false,
        billingStore: Store = Store.GOOGLE,
        offlinePurchaseAccess: Boolean? = null,
    ): Monaryo = Monaryo(
        apiKey = "mpk_test_123",
        appUserId = appUserId,
        baseUrl = "https://api.test.monaryo.com",
        consumableProductIds = consumables,
        httpClient = http,
        billing = billing,
        store = store,
        logger = NoopLogger,
        clock = { now },
        sleeper = { sleeps += it },
        scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined),
        syncPendingPurchasesOnStart = syncOnStart,
        deviceInfo = deviceInfo,
        entitlementVerification = verification,
        signingPublicKeys = com.monaryo.internal.ResponseSignature.parseEmbeddedKeys(signingKeys),
        useTestStore = useTestStore,
        observerMode = observerMode,
        billingStore = billingStore,
        amazonClientFactory = { onUnclaimed ->
            amazonClientCreated = true
            unclaimedAmazonPurchase = onUnclaimed
            amazon
        },
        startResumeObserver = { callback ->
            onResume = callback
            null
        },
        offlinePurchaseAccess = offlinePurchaseAccess,
        retriesProvisional = false,
    )
}

/** Play nesnelerini gerçek sınıflarla üretir (ProductDetails yapıcısı pakete özeldir). */
internal object PlayObjects {
    fun subscription(productId: String, vararg basePlans: Triple<String, String, Long>): ProductDetails =
        subscriptionWith(productId, basePlans.map { (id, formatted, micros) -> BasePlan(id, formatted, micros) })

    /** Temel plan tanımı; [freeTrialPeriod] verilirse fiyatı sıfır bir deneme fazı eklenir. */
    data class BasePlan(
        val basePlanId: String,
        val formattedPrice: String,
        val micros: Long,
        val billingPeriod: String = "P1Y",
        val freeTrialPeriod: String? = null,
        val currency: String = "TRY",
        val prepaid: Boolean = false,
    )

    fun subscriptionWith(productId: String, basePlans: List<BasePlan>, name: String = productId): ProductDetails {
        val offers = JSONArray()
        basePlans.forEach { plan ->
            val phases = JSONArray()
            plan.freeTrialPeriod?.let { trial ->
                phases.put(
                    JSONObject()
                        .put("priceAmountMicros", 0)
                        .put("priceCurrencyCode", plan.currency)
                        .put("formattedPrice", "Ücretsiz")
                        .put("billingPeriod", trial)
                        .put("recurrenceMode", 2)
                        .put("billingCycleCount", 1),
                )
            }
            phases.put(
                JSONObject()
                    .put("priceAmountMicros", plan.micros)
                    .put("priceCurrencyCode", plan.currency)
                    .put("formattedPrice", plan.formattedPrice)
                    .put("billingPeriod", plan.billingPeriod)
                    .put("recurrenceMode", if (plan.prepaid) 3 else 1)
                    .put("billingCycleCount", 0),
            )
            offers.put(
                JSONObject()
                    .put("basePlanId", plan.basePlanId)
                    .put("offerIdToken", "token-${plan.basePlanId}")
                    .put("offerTags", JSONArray())
                    .put("pricingPhases", phases),
            )
        }
        val json = JSONObject()
            .put("productId", productId)
            .put("type", "subs")
            .put("title", "$productId (Uygulama)")
            .put("name", name)
            .put("description", "Açıklama")
            .put("skuDetailsToken", "sku-token")
            .put("subscriptionOfferDetails", offers)
        return productDetails(json.toString())
    }

    /** Fiyat fazı tanımı (Play `PricingPhase`); [recurrenceMode] 1 sonsuz, 2 sınırlı. */
    data class Phase(
        val micros: Long,
        val formattedPrice: String,
        val billingPeriod: String,
        val recurrenceMode: Int = 2,
        val cycles: Int = 1,
        val currency: String = "TRY",
    )

    /** Temel plan teklifi: [offerId] `null` ise temel planın kendisi. */
    data class Offer(
        val basePlanId: String,
        val offerId: String?,
        val phases: List<Phase>,
        val tags: List<String> = emptyList(),
    ) {
        val token: String get() = "token-$basePlanId" + (offerId?.let { "-$it" } ?: "")
    }

    fun subscriptionWithOffers(productId: String, offers: List<Offer>, name: String = productId): ProductDetails {
        val array = JSONArray()
        offers.forEach { offer ->
            val phases = JSONArray()
            offer.phases.forEach { p ->
                phases.put(
                    JSONObject()
                        .put("priceAmountMicros", p.micros)
                        .put("priceCurrencyCode", p.currency)
                        .put("formattedPrice", p.formattedPrice)
                        .put("billingPeriod", p.billingPeriod)
                        .put("recurrenceMode", p.recurrenceMode)
                        .put("billingCycleCount", p.cycles),
                )
            }
            val json = JSONObject()
                .put("basePlanId", offer.basePlanId)
                .put("offerIdToken", offer.token)
                .put("offerTags", JSONArray(offer.tags))
                .put("pricingPhases", phases)
            offer.offerId?.let { json.put("offerId", it) }
            array.put(json)
        }
        val json = JSONObject()
            .put("productId", productId)
            .put("type", "subs")
            .put("title", "$productId (Uygulama)")
            .put("name", name)
            .put("description", "Açıklama")
            .put("skuDetailsToken", "sku-token")
            .put("subscriptionOfferDetails", array)
        return productDetails(json.toString())
    }

    fun inApp(productId: String, formatted: String, micros: Long): ProductDetails {
        val json = JSONObject()
            .put("productId", productId)
            .put("type", "inapp")
            .put("title", productId)
            .put("name", productId)
            .put("description", "Açıklama")
            .put("skuDetailsToken", "sku-token")
            .put(
                "oneTimePurchaseOfferDetails",
                JSONObject()
                    .put("priceAmountMicros", micros)
                    .put("priceCurrencyCode", "TRY")
                    .put("formattedPrice", formatted)
                    .put("offerIdToken", "inapp-token"),
            )
        return productDetails(json.toString())
    }

    fun purchase(
        productId: String,
        token: String,
        pending: Boolean = false,
        acknowledged: Boolean = false,
        purchaseTime: Long = 1_700_000_000_000L,
        obfuscatedAccountId: String? = null,
    ): Purchase {
        val json = JSONObject()
            .put("orderId", "GPA.$token")
            .put("packageName", "com.acme")
            .put("productId", productId)
            .put("purchaseTime", purchaseTime)
            .put("purchaseState", if (pending) 4 else 0)
            .put("purchaseToken", token)
            .put("acknowledged", acknowledged)
            .put("quantity", 1)
        obfuscatedAccountId?.let { json.put("obfuscatedAccountId", it) }
        return Purchase(json.toString(), "imza")
    }

    private fun productDetails(json: String): ProductDetails {
        val ctor = ProductDetails::class.java.getDeclaredConstructor(String::class.java)
        ctor.isAccessible = true
        return ctor.newInstance(json)
    }
}

/** Basit sahte Activity (JVM testlerinde Android sınıfları varsayılan değer döndürür). */
internal fun fakeActivity(): Activity = Activity()
