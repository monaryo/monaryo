package com.monaryo

import android.content.ActivityNotFoundException
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.monaryo.internal.CloseGlyph
import com.monaryo.internal.CustomerCenterAction
import com.monaryo.internal.CustomerCenterActionType
import com.monaryo.internal.CustomerCenterController
import com.monaryo.internal.CustomerCenterFlowContent
import com.monaryo.internal.CustomerCenterFlowKind
import com.monaryo.internal.CustomerCenterRenderModel
import com.monaryo.internal.CustomerCenterRow
import com.monaryo.internal.CustomerCenterStrings
import com.monaryo.internal.CustomerCenterTarget
import com.monaryo.internal.PaywallRenderModel
import com.monaryo.internal.SdkLanguage
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import java.util.Locale

/**
 * [CustomerCenter] seçenekleri.
 *
 * Metin anahtarları ([strings] ile geçersiz kılınabilir): `title`, `loading`, `error.title`, `error.message`,
 * `retry`, `close`, `section.subscriptions`, `empty.title`, `empty.message`, `status.<durum>` (`active`,
 * `in_grace_period`, `in_billing_retry`, `paused`, `expired`, `revoked`, `unknown`), `renews` ve `expires`
 * (`{date}` yer tutuculu), `no_expiration`, `store.<mağaza>` (`apple`, `google`, `stripe`, `paddle`, `iyzico`,
 * `test`, `unknown`), `manage.web_notice`, `badge.sandbox`, `badge.test`, `action.manage`, `action.restore`, `action.support`, `restore.success`,
 * `restore.none`, `restore.failed`, `support.subject` (`{appUserId}` yer tutuculu). İptal ve iade akışında (sözleşme 3.14):
 * `action.cancel`, `action.refund`, `flow.*`, `reason.<akış>.<neden>` ve `offer.<tür>.<title|message|button>`; konsolda
 * yazılan metin bunlardan önce gelir.
 */
public data class CustomerCenterOptions @JvmOverloads constructor(
    /** Destek e-postası; verilirse "Destekle iletişime geç" konu satırında `appUserId` bulunan `mailto:` açar. */
    val supportEmail: String? = null,
    /** Destek adresi (https); e-posta verilmediyse kullanılır. İkisi de yoksa destek satırı gizlenir. */
    val supportUrl: String? = null,
    /** Metin dili ve tarih biçimi için yerel ayar; verilmezse cihazınki. SDK'da metni olmayan dil İngilizceye düşer. */
    val localeOverride: Locale? = null,
    /** Anahtar bazında metin geçersiz kılmaları. */
    val strings: Map<String, String> = emptyMap(),
)

/**
 * Hazır abonelik yönetim ekranı (Customer Center): etkin abonelikler ve haklar (durum, yenilenme/bitiş tarihi,
 * mağaza, Sandbox/Test rozeti), etkin abonelik yoksa boş durum, yükleniyor ve hata (tekrar dene) durumları;
 * "Aboneliği yönet" (Google Play abonelik sayfası ya da `managementUrl`), "Satın alımları geri yükle" ve
 * yapılandırılmışsa "Destekle iletişime geç" eylemleri. Açık/koyu tema cihazı izler.
 *
 * Konsolda iptal akışı açıksa "Aboneliği iptal et", iade akışı açıksa "İade iste" eylemi de görünür: neden anketi, nedene
 * uygun teklif ve mağazanın ekranı. Her adımda doğrudan mağazaya geçilebilir (sözleşme 3.14).
 *
 * [Monaryo.configure] çağrılmış olmalıdır. Modal göstermek için [Monaryo.presentCustomerCenter].
 *
 * @param onDismiss Verilirse kapatma düğmesi gösterilir ve geri tuşu da onu çağırır.
 * @param onRestoreCompleted Geri yükleme tamamlandığında.
 * @param onError Bilgiler yüklenemediğinde, geri yükleme başarısız olduğunda ya da bağlantı açılamadığında.
 */
@Composable
public fun CustomerCenter(
    modifier: Modifier = Modifier,
    options: CustomerCenterOptions = CustomerCenterOptions(),
    onDismiss: (() -> Unit)? = null,
    onRestoreCompleted: (CustomerInfo) -> Unit = {},
    onError: (MonaryoException) -> Unit = {},
) {
    CustomerCenterHost(
        modifier = modifier,
        options = options,
        edgeToEdge = false,
        onDismiss = onDismiss,
        onRestoreCompleted = onRestoreCompleted,
        onError = onError,
    )
}

private sealed class CustomerCenterState {
    object Loading : CustomerCenterState()
    class Failed(val error: MonaryoException) : CustomerCenterState()
    class Loaded(val info: CustomerInfo) : CustomerCenterState()
}

/** [CustomerCenter] ve modal sunum etkinliğinin ortak gövdesi. */
@Composable
internal fun CustomerCenterHost(
    modifier: Modifier,
    options: CustomerCenterOptions,
    edgeToEdge: Boolean,
    onDismiss: (() -> Unit)?,
    onRestoreCompleted: (CustomerInfo) -> Unit,
    onError: (MonaryoException) -> Unit,
) {
    val monaryo = remember { Monaryo.shared }
    val context = LocalContext.current
    val uriHandler = LocalUriHandler.current
    val scope = rememberCoroutineScope()
    val locale = options.localeOverride ?: LocalConfiguration.current.locales.get(0) ?: Locale.getDefault()
    val strings = remember(locale, options.strings) { CustomerCenterStrings.create(locale, options.strings) }
    val currentOnError by rememberUpdatedState(onError)
    val currentOnRestore by rememberUpdatedState(onRestoreCompleted)

    var state by remember { mutableStateOf<CustomerCenterState>(CustomerCenterState.Loading) }
    var reloadToken by remember { mutableIntStateOf(0) }
    var restoring by remember { mutableStateOf(false) }
    var restoreMessage by remember { mutableStateOf<String?>(null) }
    val controller = remember(locale) {
        CustomerCenterController(monaryo.customerCenterActions({ context.findActivity() }, locale.toLanguageTag()))
    }
    val flow by controller.session.collectAsState()
    val flowBusy by controller.busy.collectAsState()
    val centerConfig by controller.config.collectAsState()

    LaunchedEffect(reloadToken) {
        state = CustomerCenterState.Loading
        state = try {
            CustomerCenterState.Loaded(monaryo.getCustomerInfo(forceRefresh = reloadToken > 0))
        } catch (e: CancellationException) {
            throw e
        } catch (e: MonaryoException) {
            currentOnError(e)
            CustomerCenterState.Failed(e)
        }
    }
    // Satın alma ya da geri yükleme gibi başka yollardan gelen güncellemeler ekrana yansır.
    LaunchedEffect(Unit) {
        monaryo.customerInfoFlow.collect { info ->
            if (info != null && state is CustomerCenterState.Loaded) state = CustomerCenterState.Loaded(info)
        }
    }
    val loadedInfo = (state as? CustomerCenterState.Loaded)?.info
    LaunchedEffect(loadedInfo, controller, flow == null) {
        // Akış sürerken ayar değişmez; kapandıktan sonra yeni oturum için yeniden okunur.
        if (loadedInfo != null && flow == null) {
            controller.prepare(CustomerCenterRenderModel.create(loadedInfo, options, locale, context.packageName).centerTarget)
        }
    }
    BackHandler(enabled = onDismiss != null) { onDismiss?.invoke() }
    BackHandler(enabled = flow != null) { controller.close() }

    fun open(url: String) {
        try {
            uriHandler.openUri(url)
        } catch (e: IllegalArgumentException) {
            currentOnError(MonaryoException(MonaryoException.STORE_PROBLEM, "Bağlantı açılamadı.", cause = e))
        } catch (e: ActivityNotFoundException) {
            currentOnError(MonaryoException(MonaryoException.STORE_PROBLEM, "Bağlantıyı açacak uygulama yok.", cause = e))
        }
    }

    fun restore() {
        restoring = true
        restoreMessage = null
        scope.launch {
            try {
                val info = monaryo.restorePurchases()
                state = CustomerCenterState.Loaded(info)
                restoreMessage = strings[if (info.activeEntitlements.isEmpty()) "restore.none" else "restore.success"]
                currentOnRestore(info)
            } catch (e: CancellationException) {
                throw e
            } catch (e: MonaryoException) {
                restoreMessage = strings["restore.failed"]
                currentOnError(e)
            } finally {
                restoring = false
            }
        }
    }

    fun handle(outcome: CustomerCenterController.Outcome) {
        val info = (state as? CustomerCenterState.Loaded)?.info
        when (outcome) {
            is CustomerCenterController.Outcome.None -> Unit
            is CustomerCenterController.Outcome.OpenUrl -> open(outcome.url)
            is CustomerCenterController.Outcome.OpenStore -> info?.let {
                val type = if (outcome.kind == CustomerCenterFlowKind.CANCEL) {
                    CustomerCenterActionType.CANCEL_SUBSCRIPTION
                } else {
                    CustomerCenterActionType.REQUEST_REFUND
                }
                CustomerCenterRenderModel.storeUrl(it, type, options, locale, context.packageName)?.let(::open)
            }
            is CustomerCenterController.Outcome.ContactSupport -> info?.let {
                CustomerCenterRenderModel.supportUrl(options, centerConfig, it.appUserId, strings)?.let(::open)
            }
            is CustomerCenterController.Outcome.Finished -> {
                outcome.info?.let { state = CustomerCenterState.Loaded(it) }
                restoreMessage = strings[outcome.messageKey]
            }
            is CustomerCenterController.Outcome.Failed -> {
                restoreMessage = strings[outcome.messageKey]
                currentOnError(outcome.error)
            }
        }
    }

    fun startFlow(kind: CustomerCenterFlowKind, target: CustomerCenterTarget) {
        restoreMessage = null
        scope.launch { handle(controller.start(kind, target)) }
    }

    // Metinlerin dili uygulamanınkinden farklı olabilir; dil SDK'da yoksa uygulamanın yönü korunur.
    val layoutDirection = SdkLanguage.match(locale.language)?.let(PaywallRenderModel::layoutDirectionFor)
        ?: LocalLayoutDirection.current
    val dark = isSystemInDarkTheme()
    MaterialTheme(colorScheme = if (dark) darkColorScheme() else lightColorScheme()) {
        CompositionLocalProvider(LocalLayoutDirection provides layoutDirection) {
            Surface(modifier = modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
                Column(
                    modifier = Modifier
                        .fillMaxSize()
                        .then(if (edgeToEdge) Modifier.windowInsetsPadding(WindowInsets.safeDrawing) else Modifier)
                        .verticalScroll(rememberScrollState())
                        .padding(horizontal = 20.dp, vertical = 16.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.fillMaxWidth()) {
                        Text(
                            text = strings["title"],
                            style = MaterialTheme.typography.headlineSmall,
                            fontWeight = FontWeight.Bold,
                            modifier = Modifier.weight(1f).semantics { heading() },
                        )
                        if (onDismiss != null) {
                            IconButton(
                                onClick = onDismiss,
                                modifier = Modifier.semantics { contentDescription = strings["close"] },
                            ) {
                                CloseGlyph(MaterialTheme.colorScheme.onSurfaceVariant)
                            }
                        }
                    }
                    when (val current = state) {
                        is CustomerCenterState.Loading -> Box(
                            contentAlignment = Alignment.Center,
                            modifier = Modifier.fillMaxWidth().padding(vertical = 48.dp),
                        ) {
                            CircularProgressIndicator(modifier = Modifier.semantics { contentDescription = strings["loading"] })
                        }
                        is CustomerCenterState.Failed -> Column(
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                            modifier = Modifier.fillMaxWidth().semantics { liveRegion = LiveRegionMode.Polite },
                        ) {
                            Text(strings["error.title"], style = MaterialTheme.typography.titleMedium)
                            Text(
                                strings["error.message"],
                                style = MaterialTheme.typography.bodyMedium,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                            Button(onClick = { reloadToken++ }, modifier = Modifier.heightIn(min = 48.dp)) {
                                Text(strings["retry"])
                            }
                        }
                        is CustomerCenterState.Loaded -> flow?.let { session ->
                            CustomerCenterFlowContent(
                                session = session,
                                strings = strings,
                                busy = flowBusy,
                                onAnswer = { reason, comment -> handle(controller.answer(reason, comment)) },
                                onAccept = {
                                    restoreMessage = null
                                    scope.launch { handle(controller.accept()) }
                                },
                                onContinue = { handle(controller.skip()) },
                                onBack = {
                                    restoreMessage = null
                                    controller.close()
                                },
                            )
                            restoreMessage?.let { StatusMessage(it) }
                        } ?: run {
                            val model = remember(current.info, strings, options, locale, centerConfig) {
                                CustomerCenterRenderModel.create(current.info, options, locale, context.packageName, config = centerConfig)
                            }
                            LoadedContent(
                                model = model,
                                restoring = restoring,
                                flowBusy = flowBusy,
                                restoreMessage = restoreMessage,
                                onAction = { action ->
                                    when (action.type) {
                                        CustomerCenterActionType.RESTORE_PURCHASES -> restore()
                                        CustomerCenterActionType.CANCEL_SUBSCRIPTION ->
                                            action.target?.let { startFlow(CustomerCenterFlowKind.CANCEL, it) }
                                        CustomerCenterActionType.REQUEST_REFUND ->
                                            action.target?.let { startFlow(CustomerCenterFlowKind.REFUND, it) }
                                        else -> action.url?.let(::open)
                                    }
                                },
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun LoadedContent(
    model: CustomerCenterRenderModel,
    restoring: Boolean,
    flowBusy: Boolean,
    restoreMessage: String?,
    onAction: (CustomerCenterAction) -> Unit,
) {
    if (model.isEmpty) {
        Column(verticalArrangement = Arrangement.spacedBy(6.dp), modifier = Modifier.fillMaxWidth()) {
            Text(model.strings["empty.title"], style = MaterialTheme.typography.titleMedium)
            Text(
                model.strings["empty.message"],
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    } else {
        Text(
            text = model.strings["section.subscriptions"],
            style = MaterialTheme.typography.titleSmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.semantics { heading() },
        )
        for (row in model.rows) SubscriptionRowView(row)
    }
    listOfNotNull(model.webManagementNotice, model.amazonManagementNotice).forEach { notice ->
        Text(
            text = notice,
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
    }
    Spacer(Modifier.size(4.dp))
    for (action in model.actions) {
        val isRestore = action.type == CustomerCenterActionType.RESTORE_PURCHASES
        OutlinedButton(
            onClick = { onAction(action) },
            enabled = !flowBusy && !(isRestore && restoring),
            modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp),
        ) {
            if (isRestore && restoring) {
                CircularProgressIndicator(
                    strokeWidth = 2.dp,
                    modifier = Modifier.size(20.dp).semantics { contentDescription = model.strings["loading"] },
                )
            } else {
                Text(action.label, textAlign = TextAlign.Center)
            }
        }
    }
    restoreMessage?.let { StatusMessage(it) }
}

@Composable
private fun StatusMessage(message: String) {
    Text(
        text = message,
        style = MaterialTheme.typography.bodyMedium,
        textAlign = TextAlign.Center,
        modifier = Modifier.fillMaxWidth().semantics { liveRegion = LiveRegionMode.Polite },
    )
}

@Composable
private fun SubscriptionRowView(row: CustomerCenterRow) {
    Surface(
        shape = RoundedCornerShape(12.dp),
        color = MaterialTheme.colorScheme.surfaceVariant,
        modifier = Modifier
            .fillMaxWidth()
            // Ekran okuyucu satırı tek parça okur.
            .clearAndSetSemantics { contentDescription = row.accessibilityLabel },
    ) {
        Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    text = row.title,
                    style = MaterialTheme.typography.titleMedium,
                    modifier = Modifier.weight(1f, fill = false),
                )
                row.badge?.let { badge ->
                    Spacer(Modifier.width(8.dp))
                    Text(
                        text = badge,
                        style = MaterialTheme.typography.labelSmall,
                        color = MaterialTheme.colorScheme.onTertiaryContainer,
                        modifier = Modifier
                            .background(MaterialTheme.colorScheme.tertiaryContainer, RoundedCornerShape(50))
                            .padding(horizontal = 8.dp, vertical = 2.dp),
                    )
                }
            }
            row.entitlements?.let {
                Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            Text(row.statusLabel, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold)
            row.dateLine?.let { Text(it, style = MaterialTheme.typography.bodyMedium) }
            Text(row.storeLabel, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}
