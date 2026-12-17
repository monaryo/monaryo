package com.monaryo

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import com.monaryo.internal.CustomerCenterStrings
import com.monaryo.internal.FlowSession
import kotlinx.coroutines.CancellationException
import java.util.Locale
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

/** [Monaryo.presentPaywall] ve [Monaryo.presentCustomerCenter] modal sunumlarının sonucu. */
public sealed class PresentationResult {
    /** Satın alma Monaryo'da doğrulandı. */
    public class Purchased internal constructor(public val purchaseResult: PurchaseResult) : PresentationResult() {
        public val customerInfo: CustomerInfo get() = purchaseResult.customerInfo
    }

    /** Satın alımlar geri yüklendi; hakların durumu [customerInfo] ile denetlenmelidir. */
    public class Restored internal constructor(public val customerInfo: CustomerInfo) : PresentationResult()

    /** Kullanıcı ekranı satın almadan kapattı (kapatma düğmesi ya da geri tuşu). */
    public data object Cancelled : PresentationResult()

    /** Ekran gösterilemedi (örn. teklifte paywall yok, SDK yapılandırılmamış). */
    public class Error internal constructor(public val error: MonaryoException) : PresentationResult()
}

/** Modal sunum sonucu dinleyicisi; ana iş parçacığında bir kez çağrılır. */
public fun interface PresentationResultListener {
    public fun onResult(result: PresentationResult)
}

/** Bekleyen modal sunum istekleri; etkinlik yeniden kurulsa da (döndürme) istek sonuç verilene dek tutulur. */
internal object PresentationRegistry {
    sealed class Request(val listener: PresentationResultListener?) {
        class Paywall(
            val offering: Offering?,
            listener: PresentationResultListener?,
            val placement: String? = null,
        ) : Request(listener)

        class CustomerCenter(val options: CustomerCenterOptions, listener: PresentationResultListener?) : Request(listener)

        class Flow(val flowId: String, val options: FlowOptions, private val flowListener: FlowPresentationListener?) :
            Request(null) {
            /** Yüklenen akışın gösterimi; etkinlik yeniden kurulunca (döndürme) kaldığı yerden sürer. */
            var session: FlowSession? = null

            // Hata dışındaki her kapanışın sonucu oturumdadır; süren oturum burada kapatılır.
            override fun deliver(result: PresentationResult) {
                val outcome = if (result is PresentationResult.Error) {
                    FlowPresentationResult.Error(result.error)
                } else {
                    FlowPresentationResult.Finished(session?.end() ?: FlowResult(FlowStatus.DISMISSED, emptyMap(), null))
                }
                flowListener?.onResult(outcome)
            }
        }

        open fun deliver(result: PresentationResult) {
            listener?.onResult(result)
        }
    }

    private val requests = ConcurrentHashMap<String, Request>()

    fun register(request: Request): String = UUID.randomUUID().toString().also { requests[it] = request }

    fun get(id: String): Request? = requests[id]

    /** İsteği kapatır ve dinleyiciyi bir kez çağırır; istek zaten kapandıysa hiçbir şey yapmaz. */
    fun complete(id: String, result: PresentationResult) {
        requests.remove(id)?.deliver(result)
    }
}

/**
 * Paywall'u, Customer Center'ı ya da karşılama akışını tam ekran modal gösteren etkinlik. Köprüler (React Native, Capacitor, Unity)
 * ve Compose kullanmayan ekranlar [Monaryo.presentPaywall] / [Monaryo.presentCustomerCenter] / [Monaryo.presentFlow] üzerinden kullanır.
 */
internal class MonaryoPresentationActivity : ComponentActivity() {

    private var requestId: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        val id = intent.getStringExtra(EXTRA_REQUEST_ID)
        val request = id?.let(PresentationRegistry::get)
        if (request == null) {
            // Süreç yeniden başlatıldıysa bekleyen istek yoktur; sonuç verilecek dinleyici de kalmamıştır.
            finish()
            return
        }
        if (!Monaryo.isConfigured) {
            PresentationRegistry.complete(
                id,
                PresentationResult.Error(
                    MonaryoException(MonaryoException.UNKNOWN_ERROR, "Monaryo yapılandırılmadı; önce Monaryo.configure çağırın."),
                ),
            )
            finish()
            return
        }
        requestId = id
        setContent {
            when (request) {
                is PresentationRegistry.Request.Paywall -> PresentedPaywall(request.offering, request.placement, ::finishWith)
                is PresentationRegistry.Request.CustomerCenter -> CustomerCenterHost(
                    modifier = Modifier,
                    options = request.options,
                    edgeToEdge = true,
                    onDismiss = { finishWith(lastRestore?.let { PresentationResult.Restored(it) } ?: PresentationResult.Cancelled) },
                    onRestoreCompleted = { lastRestore = it },
                    onError = {},
                )
                is PresentationRegistry.Request.Flow -> PresentedFlow(request, ::finishWith)
            }
        }
    }

    /** Customer Center'da yapılan son başarılı geri yükleme; kapanışta `Restored` sonucu olarak bildirilir. */
    private var lastRestore: CustomerInfo? = null

    private fun finishWith(result: PresentationResult) {
        requestId?.let { PresentationRegistry.complete(it, result) }
        requestId = null
        finish()
    }

    override fun onDestroy() {
        // Etkinlik sonuç verilmeden kalıcı olarak kapandıysa (örn. görev kaldırıldı) iptal bildirilir.
        if (isFinishing) {
            requestId?.let {
                PresentationRegistry.complete(
                    it,
                    lastRestore?.let { info -> PresentationResult.Restored(info) } ?: PresentationResult.Cancelled,
                )
            }
            requestId = null
        }
        super.onDestroy()
    }

    companion object {
        const val EXTRA_REQUEST_ID: String = "com.monaryo.presentation.REQUEST_ID"

        /** İsteği kaydedip etkinliği başlatır; başlatılamazsa dinleyiciye hata bildirilir. */
        fun start(activity: Activity, request: PresentationRegistry.Request) {
            val id = PresentationRegistry.register(request)
            val intent = Intent(activity, MonaryoPresentationActivity::class.java).putExtra(EXTRA_REQUEST_ID, id)
            try {
                activity.startActivity(intent)
            } catch (e: ActivityNotFoundException) {
                PresentationRegistry.complete(
                    id,
                    PresentationResult.Error(MonaryoException(MonaryoException.UNKNOWN_ERROR, "Sunum etkinliği başlatılamadı.", cause = e)),
                )
            }
        }
    }
}

/** Paywall çizilemediğinde dönen hata kodları; satın alma hataları ise paywall açıkken gösterilir. */
private val PAYWALL_RENDER_ERRORS = setOf(
    MonaryoException.PAYWALL_NOT_AVAILABLE,
    MonaryoException.PAYWALL_NO_PACKAGES,
    MonaryoException.UNSUPPORTED_PAYWALL_SCHEMA,
    MonaryoException.INVALID_PAYWALL,
    MonaryoException.OBSERVER_MODE_ENABLED,
)

@Composable
private fun PresentedPaywall(offering: Offering?, placement: String?, onResult: (PresentationResult) -> Unit) {
    var resolved by remember { mutableStateOf(offering) }
    val current = resolved
    if (current == null) {
        PaywallLoading(
            placement = placement,
            modifier = Modifier
                .fillMaxSize()
                .background(if (isSystemInDarkTheme()) Color.Black else Color.White),
            onLoaded = { resolved = it },
            onError = { onResult(PresentationResult.Error(it)) },
        )
        return
    }
    PaywallHost(
        offering = current,
        modifier = Modifier,
        edgeToEdge = true,
        onPurchaseCompleted = { onResult(PresentationResult.Purchased(it)) },
        onRestoreCompleted = { onResult(PresentationResult.Restored(it)) },
        onDismiss = { onResult(PresentationResult.Cancelled) },
        onError = { e -> if (e.code in PAYWALL_RENDER_ERRORS) onResult(PresentationResult.Error(e)) },
    )
}

/** Akışı indirip [FlowHost] ile çizer; kapanış sonucu isteğin oturumundan okunur. */
@Composable
private fun PresentedFlow(request: PresentationRegistry.Request.Flow, onResult: (PresentationResult) -> Unit) {
    var session by remember { mutableStateOf(request.session) }
    val localeTag = LocalConfiguration.current.locales.get(0)?.toLanguageTag()
    val current = session
    if (current == null) {
        PresentationLoading(
            key = request.flowId,
            modifier = Modifier
                .fillMaxSize()
                .background(if (isSystemInDarkTheme()) Color.Black else Color.White),
            load = { Monaryo.shared.getFlow(request.flowId) },
            onLoaded = { flow ->
                session = Monaryo.shared.newFlowSession(flow, localeTag).also { request.session = it }
            },
            onError = { onResult(PresentationResult.Error(it)) },
        )
        return
    }
    FlowHost(
        session = current,
        options = request.options,
        modifier = Modifier,
        edgeToEdge = true,
        onFinish = { onResult(PresentationResult.Cancelled) },
    )
}

/** Geçerli teklifi ya da yerleşimin teklifini yüklerken ilerleme göstergesi çizer. */
@Composable
internal fun PaywallLoading(
    placement: String?,
    modifier: Modifier,
    onLoaded: (Offering) -> Unit,
    onError: (MonaryoException) -> Unit,
) {
    PresentationLoading(placement, modifier, { Monaryo.shared.loadPaywallOffering(placement) }, onLoaded, onError)
}

@Composable
private fun <T> PresentationLoading(
    key: Any?,
    modifier: Modifier,
    load: suspend () -> T,
    onLoaded: (T) -> Unit,
    onError: (MonaryoException) -> Unit,
) {
    LaunchedEffect(key) {
        try {
            onLoaded(load())
        } catch (e: CancellationException) {
            throw e
        } catch (e: MonaryoException) {
            onError(e)
        }
    }
    val locale = LocalConfiguration.current.locales.get(0) ?: Locale.getDefault()
    val loadingLabel = remember(locale) { CustomerCenterStrings.create(locale, emptyMap())["loading"] }
    Box(contentAlignment = Alignment.Center, modifier = modifier) {
        CircularProgressIndicator(modifier = Modifier.semantics { contentDescription = loadingLabel })
    }
}
