package com.monaryo.internal

import com.monaryo.CustomerInfo
import com.monaryo.EntitlementVerificationMode
import com.monaryo.MonaryoException
import com.monaryo.MonaryoFlow
import com.monaryo.SetAttributesResult
import com.monaryo.StoreOffer
import com.monaryo.VerificationResult
import com.monaryo.Wallet
import com.monaryo.WalletOperation
import com.monaryo.WalletTransactionPage
import kotlinx.coroutines.CancellationException
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.io.IOException
import java.net.URI
import java.net.URISyntaxException
import java.net.URLEncoder
import java.util.UUID
import kotlin.random.Random

/** Sunucudan gelen abone yanıtı; ham gövde önbelleğe yazılmak üzere saklanır. */
internal data class SubscriberResponse(
    val customerInfo: CustomerInfo,
    val rawJson: String,
    val created: Boolean?,
)

/** `/offerings` yanıtı: çözülmüş yapı ve önbellek için ham gövde. */
internal data class OfferingsResponse(val raw: RawOfferings, val rawJson: String, val verification: VerificationResult)

/** Web ödeme oturumu (sözleşme 3.11.2, 3.11.3); [subscriber] yalnız `completed` iken dolu. */
internal data class CheckoutState(val id: String, val status: String, val url: String?, val subscriber: SubscriberResponse?)

/** `POST /sdk/v1/test-store/purchases` yanıtı (sözleşme 3.9.1). */
internal data class TestStorePurchaseResponse(val subscriber: SubscriberResponse, val transactionId: String?)

/** `POST /sdk/v1/test-store/purchases` gövdesi. */
internal data class TestStorePurchaseRequest(
    val appUserId: String,
    val productId: String,
    val period: String?,
    val presentedOfferingId: String?,
) {
    fun toJson(): String = JSONObject().apply {
        put("appUserId", appUserId)
        put("productId", productId)
        period?.let { put("period", it) }
        presentedOfferingId?.let { put("presentedOfferingId", it) }
    }.toString()
}

/** Gönderilen isteğin yanıtı ve imza doğrulama sonucu. */
private class ApiResponse(val response: HttpResponse, val verification: VerificationResult)

/** `POST /sdk/v1/purchases` Google gövdesi. */
internal data class GooglePurchaseRequest(
    val appUserId: String,
    val productId: String,
    val purchaseToken: String,
    val isSubscription: Boolean,
    val presentedOfferingId: String? = null,
    val priceMicros: Long? = null,
    val currency: String? = null,
    val observerMode: Boolean = false,
) {
    fun toJson(): String = JSONObject().apply {
        put("appUserId", appUserId)
        put("store", "google")
        put("productId", productId)
        put("purchaseToken", purchaseToken)
        put("isSubscription", isSubscription)
        presentedOfferingId?.let { put("presentedOfferingId", it) }
        if (priceMicros != null && currency != null) {
            put("priceMicros", priceMicros)
            put("currency", currency)
        }
        // Yalnız gözlemci kipinde gönderilir: alanı tanımayan eski sunucu olağan satın almayı reddetmemeli.
        if (observerMode) put("observerMode", true)
    }.toString()
}

/** `POST /sdk/v1/purchases` Amazon gövdesi (sözleşme 3.12). */
internal data class AmazonPurchaseRequest(
    val appUserId: String,
    val receiptId: String,
    val amazonUserId: String,
    val presentedOfferingId: String? = null,
    val priceMicros: Long? = null,
    val currency: String? = null,
) {
    fun toJson(): String = JSONObject().apply {
        put("appUserId", appUserId)
        put("store", "amazon")
        put("receiptId", receiptId)
        put("amazonUserId", amazonUserId)
        presentedOfferingId?.let { put("presentedOfferingId", it) }
        if (priceMicros != null && currency != null) {
            put("priceMicros", priceMicros)
            put("currency", currency)
        }
    }.toString()
}

/**
 * Monaryo `/sdk/v1` uçlarının istemcisi: kimlik başlıkları, yeniden deneme, yanıt imzası doğrulaması
 * (sözleşme 3.7) ve hata çözümleme burada yapılır.
 */
internal class MonaryoApi(
    private val apiKey: String,
    baseUrl: String,
    private val http: HttpClient,
    private val sleeper: suspend (Long) -> Unit,
    private val logger: Logger,
    private val random: Random = Random.Default,
    verification: ResponseVerifierFactory? = null,
) {
    private val baseUrl = baseUrl.trimEnd('/')

    /** Yanıt imzası doğrulayıcısı; verilmezse doğrulama yapılmaz (`disabled`). */
    private val verifier: ResponseVerifier? = verification?.create(::fetchSigningKeys)

    suspend fun getSubscriber(appUserId: String): SubscriberResponse =
        subscriber(request("GET", "/sdk/v1/subscribers/${encode(appUserId)}"))

    suspend fun postPurchase(body: GooglePurchaseRequest): SubscriberResponse =
        subscriber(request("POST", "/sdk/v1/purchases", body.toJson()))

    suspend fun postPurchase(body: AmazonPurchaseRequest): SubscriberResponse =
        subscriber(request("POST", "/sdk/v1/purchases", body.toJson()))

    suspend fun identify(appUserId: String, newAppUserId: String): SubscriberResponse {
        val body = JSONObject().put("newAppUserId", newAppUserId).toString()
        return subscriber(request("POST", "/sdk/v1/subscribers/${encode(appUserId)}/identify", body))
    }

    /** `POST /sdk/v1/subscribers/{appUserId}/attributes`; `null` değer JSON `null` olarak gider (silme). */
    suspend fun setAttributes(appUserId: String, attributes: Map<String, String?>): SetAttributesResult {
        val map = JSONObject()
        attributes.forEach { (key, value) -> map.put(key, value ?: JSONObject.NULL) }
        val body = JSONObject().put("attributes", map).toString()
        val response = send(request("POST", "/sdk/v1/subscribers/${encode(appUserId)}/attributes", body))
        return JsonParser.parseSetAttributesResult(response.response.body.orEmpty())
    }

    /**
     * `GET /sdk/v1/offerings`. [country] (ISO 3166-1 alpha-2) ve [appVersion] deney hedef kitlesi için isteğe
     * bağlı gönderilir (sözleşme 3.4.1). [placement] verilirse yerleşimin teklifi döner. Ham gövde önbelleğe yazılmak
     * üzere döndürülür.
     */
    suspend fun getOfferings(
        appUserId: String,
        country: String? = null,
        appVersion: String? = null,
        placement: String? = null,
    ): OfferingsResponse {
        val query = StringBuilder("appUserId=").append(encode(appUserId))
        country?.let { query.append("&country=").append(encode(it)) }
        appVersion?.let { query.append("&appVersion=").append(encode(it)) }
        placement?.let { query.append("&placement=").append(encode(it)) }
        val response = send(request("GET", "/sdk/v1/offerings?$query"))
        val body = response.response.body.orEmpty()
        return OfferingsResponse(JsonParser.parseOfferings(body, logger), body, response.verification)
    }

    /** `GET /sdk/v1/flows/{flowId}` (sözleşme 3.13.1); önbelleğe alınmaz. */
    suspend fun getFlow(flowId: String): MonaryoFlow {
        val response = send(request("GET", "/sdk/v1/flows/${encode(flowId)}"))
        return FlowParser.parseResponse(response.response.body.orEmpty())
    }

    /** `GET /sdk/v1/customer-center` (sözleşme 3.14.1). Önbelleğe alınmaz: teklif uygunluğu her istekte yeniden hesaplanır. */
    suspend fun getCustomerCenter(appUserId: String, target: CustomerCenterTarget, locale: String?, sessionId: String): CustomerCenterConfig {
        val query = StringBuilder("appUserId=").append(encode(appUserId))
            .append("&store=").append(encode(target.store))
            .append("&productId=").append(encode(target.productId))
            .append("&sessionId=").append(encode(sessionId))
        locale?.let { query.append("&locale=").append(encode(it)) }
        val response = send(request("GET", "/sdk/v1/customer-center?$query"))
        return try {
            CustomerCenterConfig.parse(response.response.body.orEmpty())
        } catch (e: JSONException) {
            throw MonaryoException(MonaryoException.INVALID_RESPONSE, "Müşteri merkezi yanıtı çözülemedi.", cause = e)
        }
    }

    /** İade yerine sunulan süreli erişimi ister (sözleşme 3.14.2). Aynı oturumun tekrarı yeni hak vermez. */
    suspend fun claimCustomerCenterAccess(appUserId: String, target: CustomerCenterTarget, offerId: String, sessionId: String) {
        val body = JSONObject()
            .put("appUserId", appUserId)
            .put("sessionId", sessionId)
            .put("offerId", offerId)
            .put("store", target.store)
            .put("productId", target.productId)
        send(request("POST", "/sdk/v1/customer-center/promotional-access", body.toString()))
    }

    /** `POST /sdk/v1/web-redemptions` (sözleşme 3.16). Aynı kullanıcı için tekrarı başarılıdır; yeniden deneme güvenlidir. */
    suspend fun redeemWebPurchase(appUserId: String, code: String): SubscriberResponse =
        subscriber(request("POST", "/sdk/v1/web-redemptions", JSONObject().put("appUserId", appUserId).put("code", code).toString()))

    /**
     * `POST /sdk/v1/checkouts` (sözleşme 3.11.2, 3.11.7). Dönüş adresi gönderilmez; ödeme sonunda Monaryo'nun "uygulamaya
     * dönebilirsiniz" sayfası açılır. Aynı [idempotencyKey] aynı oturumu döndürür.
     *
     * [couponCode] (1.5.0) boşlukları kırpılarak gönderilir, büyük harfe çevrilmez; boşsa alan hiç gönderilmez. Uygulanamayan
     * kupon `422` ve sunucunun `coupon_…` koduyla [MonaryoException] olur.
     */
    suspend fun createCheckout(
        appUserId: String,
        productId: String,
        offeringId: String?,
        locale: String?,
        storefrontCountry: String?,
        idempotencyKey: String,
        couponCode: String? = null,
    ): CheckoutState {
        val body = JSONObject().put("appUserId", appUserId).put("productId", productId)
        offeringId?.let { body.put("presentedOfferingId", it) }
        locale?.let { body.put("locale", it) }
        storefrontCountry?.let { body.put("storefrontCountry", it) }
        couponCode?.trim()?.takeIf { it.isNotEmpty() }?.let { body.put("couponCode", it) }
        return checkoutState(send(request("POST", "/sdk/v1/checkouts", body.toString(), idempotencyKey)))
    }

    /** `GET /sdk/v1/checkouts/{id}?appUserId=…` (sözleşme 3.11.3). */
    suspend fun getCheckout(id: String, appUserId: String): CheckoutState =
        checkoutState(send(request("GET", "/sdk/v1/checkouts/${encode(id)}?appUserId=${encode(appUserId)}")))

    private fun checkoutState(response: ApiResponse): CheckoutState {
        val text = response.response.body.orEmpty()
        val root = JSONObject(text)
        val checkout = root.getJSONObject("checkout")
        val subscriber = if (root.has("subscriber") && !root.isNull("subscriber")) {
            val (info, created) = JsonParser.parseSubscriberResponse(text)
            SubscriberResponse(info.copy(verification = response.verification), text, created)
        } else {
            null
        }
        return CheckoutState(
            checkout.getString("id"),
            checkout.getString("status"),
            checkout.optString("url").takeIf { it.isNotBlank() && !checkout.isNull("url") },
            subscriber,
        )
    }

    /** `GET /sdk/v1/offers?appUserId=…[&productId=…]` (sözleşme 3.8.1). */
    suspend fun getOffers(appUserId: String, productId: String?): List<StoreOffer> {
        val query = StringBuilder("appUserId=").append(encode(appUserId))
        productId?.let { query.append("&productId=").append(encode(it)) }
        val response = send(request("GET", "/sdk/v1/offers?$query"))
        return JsonParser.parseOffers(response.response.body.orEmpty())
    }

    /** `POST /sdk/v1/test-store/purchases` (sözleşme 3.9.1). */
    suspend fun postTestStorePurchase(body: TestStorePurchaseRequest): TestStorePurchaseResponse {
        val response = send(request("POST", "/sdk/v1/test-store/purchases", body.toJson()))
        val text = response.response.body.orEmpty()
        val (info, created) = JsonParser.parseSubscriberResponse(text)
        return TestStorePurchaseResponse(
            SubscriberResponse(info.copy(verification = response.verification), text, created),
            JsonParser.parseTestStoreTransactionId(text),
        )
    }

    /** `GET /sdk/v1/subscribers/{appUserId}/wallet` (sözleşme 3.10.1). */
    suspend fun getWallet(appUserId: String): Wallet {
        val response = send(request("GET", walletPath(appUserId)))
        return JsonParser.parseWallet(response.response.body.orEmpty()).copy(verification = response.verification)
    }

    /** `GET …/wallet/transactions?currency&limit&cursor` (sözleşme 3.10.3). */
    suspend fun getWalletTransactions(appUserId: String, currency: String?, limit: Int?, cursor: String?): WalletTransactionPage {
        val query = listOf("currency" to currency, "limit" to limit?.toString(), "cursor" to cursor)
            .mapNotNull { (name, value) -> value?.let { "$name=${encode(it)}" } }
            .joinToString("&")
        val path = "${walletPath(appUserId)}/transactions" + if (query.isEmpty()) "" else "?$query"
        val response = send(request("GET", path))
        return JsonParser.parseWalletPage(response.response.body.orEmpty()).copy(verification = response.verification)
    }

    /** `POST …/wallet/spend` (sözleşme 3.10.2). Bütün denemelerde [idempotencyKey] gider; hata da onu taşır. */
    suspend fun spendCurrency(
        appUserId: String,
        currency: String,
        amount: Long,
        reference: String?,
        idempotencyKey: String,
    ): WalletOperation {
        val body = JSONObject().put("currency", currency).put("amount", amount)
        reference?.let { body.put("reference", it) }
        try {
            val response = send(request("POST", "${walletPath(appUserId)}/spend", body.toString(), idempotencyKey))
            return JsonParser.parseWalletOperation(response.response.body.orEmpty()).copy(verification = response.verification)
        } catch (e: MonaryoException) {
            e.idempotencyKey = idempotencyKey
            throw e
        }
    }

    private fun walletPath(appUserId: String): String = "/sdk/v1/subscribers/${encode(appUserId)}/wallet"

    /**
     * `GET /sdk/v1/keys` (kimlik doğrulamasız ve imzasız uç). Ağ ya da sunucu hatasında `null` döner; doğrulama
     * bu durumda başarısız sayılır.
     */
    private suspend fun fetchSigningKeys(): List<SigningKey>? {
        val request = HttpRequest(
            method = "GET",
            url = baseUrl + ResponseSignature.KEYS_PATH,
            headers = linkedMapOf(
                "X-Monaryo-SDK" to SDK_HEADER,
                "X-Monaryo-Platform" to PLATFORM,
                "Accept" to "application/json",
            ),
        )
        val response = try {
            http.execute(request)
        } catch (e: CancellationException) {
            throw e
        } catch (e: IOException) {
            logger.warn("İmza anahtarları alınamadı (${e.javaClass.simpleName}).")
            return null
        }
        if (response.status !in 200..299) {
            logger.warn("İmza anahtarları alınamadı (HTTP ${response.status}).")
            return null
        }
        return ResponseSignature.parseKeys(response.body.orEmpty(), logger)
    }

    /** `POST /sdk/v1/events`; gövde `{ "events": [...] }`. Yanıttaki kabul sayısını döndürür. */
    suspend fun postEvents(events: List<QueuedEvent>): Int {
        val array = JSONArray()
        events.forEach { array.put(it.toJson()) }
        val body = JSONObject().put("events", array).toString()
        val response = send(request("POST", "/sdk/v1/events", body))
        return try {
            JSONObject(response.response.body.orEmpty()).optInt("accepted", events.size)
        } catch (_: JSONException) {
            events.size
        }
    }

    private suspend fun subscriber(request: HttpRequest): SubscriberResponse {
        val response = send(request)
        val body = response.response.body.orEmpty()
        val (info, created) = JsonParser.parseSubscriberResponse(body)
        return SubscriberResponse(info.copy(verification = response.verification), body, created)
    }

    private fun request(method: String, path: String, body: String? = null, idempotencyKey: String? = null): HttpRequest {
        val headers = linkedMapOf(
            "Authorization" to "Bearer $apiKey",
            "X-Monaryo-SDK" to SDK_HEADER,
            "X-Monaryo-Platform" to PLATFORM,
            "Accept" to "application/json",
        )
        if (body != null) {
            headers["Content-Type"] = "application/json; charset=utf-8"
            // Yeniden denemelerde aynı anahtar kullanılır; böylece sunucu işlemi bir kez uygular.
            headers["Idempotency-Key"] = idempotencyKey ?: UUID.randomUUID().toString()
        }
        return HttpRequest(method, baseUrl + path, headers, body)
    }

    /**
     * İsteği gönderir; 429/502/503/504 ve ağ hatalarında üstel geri çekilmeyle en çok [MAX_ATTEMPTS] deneme yapar.
     * Doğrulama açıksa her denemede yeni bir nonce gönderilir ve son yanıtın imzası doğrulanır; `enforced` kipinde
     * güvenilmez yanıt (hata yanıtları dahil) `signature_verification_failed` hatasına dönüşür; yalnız doğrulanamayan
     * 429/5xx, gövdesi okunmadan geçici sunucu hatası olur (sözleşme 3.7.3).
     */
    private suspend fun send(request: HttpRequest): ApiResponse {
        val pathAndQuery = pathAndQuery(request.url)
        // İmza kapsamı uç yoluna göre belirlenir; iletiye ise temel adresin yol öneki dahil tam yol girer.
        val signed = verifier != null && verifier.shouldSign(request.url.removePrefix(baseUrl))
        var attempt = 1
        while (true) {
            val nonce = if (signed) ResponseSignature.newNonce() else null
            val attemptRequest = if (nonce == null) {
                request
            } else {
                request.copy(headers = request.headers + (ResponseSignature.HEADER_NONCE to nonce))
            }
            val response: HttpResponse
            try {
                response = http.execute(attemptRequest)
            } catch (e: CancellationException) {
                throw e
            } catch (e: IOException) {
                if (attempt >= MAX_ATTEMPTS) throw MonaryoException.NetworkError(e)
                logger.debug("Ağ hatası (${e.javaClass.simpleName}); deneme $attempt/$MAX_ATTEMPTS")
                sleeper(backoffMillis(attempt, null))
                attempt++
                continue
            }
            if (response.status in RETRYABLE_STATUSES && attempt < MAX_ATTEMPTS) {
                logger.debug("HTTP ${response.status}; deneme $attempt/$MAX_ATTEMPTS")
                sleeper(backoffMillis(attempt, response.header("Retry-After")))
                attempt++
                continue
            }
            val verification = if (signed) {
                verifier!!.verify(request.method, pathAndQuery, nonce, response.status, response)
            } else {
                VerificationResult.NOT_REQUESTED
            }
            if (verifier?.mode == EntitlementVerificationMode.ENFORCED && signed &&
                verification != VerificationResult.VERIFIED
            ) {
                // Aradaki vekil sunucu imzasız 502/503 döndürebilir; gövdesine güvenilmez, yalnız durum kodu taşınır.
                if (response.status == 429 || response.status >= 500) throw JsonParser.parseError(response.status, null)
                throw MonaryoException(
                    code = MonaryoException.SIGNATURE_VERIFICATION_FAILED,
                    message = "Monaryo yanıtının imzası doğrulanamadı; yanıt güvenilmez sayıldı.",
                    status = response.status,
                )
            }
            if (response.status in 200..299) return ApiResponse(response, verification)
            throw JsonParser.parseError(response.status, response.body)
        }
    }

    /** İletiye giren yol ve sorgu: sunucunun gördüğü yüzde kodlu yol (temel adresin yol öneki dahil), `#` hariç. */
    private fun pathAndQuery(url: String): String = try {
        val uri = URI(url)
        val path = uri.rawPath.orEmpty().ifEmpty { "/" }
        if (uri.rawQuery.isNullOrEmpty()) path else "$path?${uri.rawQuery}"
    } catch (_: URISyntaxException) {
        url.substringAfter("://").substringAfter('/', "").let { "/" + it.substringBefore('#') }
    }

    private fun backoffMillis(attempt: Int, retryAfter: String?): Long {
        retryAfter?.trim()?.toLongOrNull()?.let { seconds ->
            return (seconds * 1000).coerceIn(0, MAX_BACKOFF_MILLIS)
        }
        val base = BASE_BACKOFF_MILLIS shl (attempt - 1)
        val jitter = random.nextLong(0, base / 2 + 1)
        return (base + jitter).coerceAtMost(MAX_BACKOFF_MILLIS)
    }

    private fun encode(value: String): String = URLEncoder.encode(value, "UTF-8").replace("+", "%20")

    companion object {
        const val SDK_VERSION: String = "1.5.0"
        const val SDK_HEADER: String = "kotlin/$SDK_VERSION"
        const val PLATFORM: String = "android"
        const val MAX_ATTEMPTS: Int = 3
        const val BASE_BACKOFF_MILLIS: Long = 500
        const val MAX_BACKOFF_MILLIS: Long = 10_000
        val RETRYABLE_STATUSES: Set<Int> = setOf(429, 502, 503, 504)
    }
}

/** [ResponseVerifier] kurucusu: anahtar okuma işlevi [MonaryoApi] tarafından sağlanır. */
internal fun interface ResponseVerifierFactory {
    fun create(fetchKeys: suspend () -> List<SigningKey>?): ResponseVerifier
}
