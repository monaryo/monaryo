package com.monaryo.internal

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.IOException
import java.io.InputStream
import java.net.HttpURLConnection
import java.net.URL

internal data class HttpRequest(
    val method: String,
    val url: String,
    val headers: Map<String, String>,
    val body: String? = null,
)

internal class HttpResponse(
    val status: Int,
    val body: String?,
    val headers: Map<String, String> = emptyMap(),
    /** Gövdenin ağdan okunan ham baytları (imza özeti bunun üzerinden hesaplanır); yoksa [body] UTF-8 kodlanır. */
    private val bodyBytes: ByteArray? = null,
) {
    fun header(name: String): String? = headers.entries.firstOrNull { it.key.equals(name, ignoreCase = true) }?.value

    fun rawBody(): ByteArray = bodyBytes ?: body?.toByteArray(Charsets.UTF_8) ?: ByteArray(0)
}

/** HTTP taşıma katmanı; testlerde sahte uygulamayla değiştirilir. Ağ hatalarında [IOException] fırlatır. */
internal interface HttpClient {
    suspend fun execute(request: HttpRequest): HttpResponse
}

/** `HttpURLConnection` tabanlı varsayılan uygulama. */
internal class UrlConnectionHttpClient(
    private val timeoutMillis: Int = DEFAULT_TIMEOUT_MILLIS,
) : HttpClient {

    override suspend fun execute(request: HttpRequest): HttpResponse = withContext(Dispatchers.IO) {
        val connection = URL(request.url).openConnection() as HttpURLConnection
        try {
            connection.requestMethod = request.method
            connection.connectTimeout = timeoutMillis
            connection.readTimeout = timeoutMillis
            connection.useCaches = false
            connection.instanceFollowRedirects = false
            request.headers.forEach { (k, v) -> connection.setRequestProperty(k, v) }
            if (request.body != null) {
                val bytes = request.body.toByteArray(Charsets.UTF_8)
                connection.doOutput = true
                connection.setFixedLengthStreamingMode(bytes.size)
                connection.outputStream.use { it.write(bytes) }
            }
            val status = connection.responseCode
            val stream: InputStream? = if (status >= 400) connection.errorStream else connection.inputStream
            val bytes = stream?.use { it.readBytes() }
            val headers = connection.headerFields
                .filterKeys { it != null }
                .mapValues { (_, values) -> values.joinToString(",") }
            HttpResponse(status, bytes?.toString(Charsets.UTF_8), headers, bytes)
        } finally {
            connection.disconnect()
        }
    }

    companion object {
        /** Sözleşmenin önerdiği 15 sn zaman aşımı. */
        const val DEFAULT_TIMEOUT_MILLIS: Int = 15_000
    }
}
