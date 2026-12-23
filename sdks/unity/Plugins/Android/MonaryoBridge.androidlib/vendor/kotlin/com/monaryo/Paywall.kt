package com.monaryo

import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.IconButton
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.monaryo.internal.AndroidLogger
import com.monaryo.internal.CarouselPage
import com.monaryo.internal.CloseGlyph
import com.monaryo.internal.CountdownState
import com.monaryo.internal.FeatureIconGlyph
import com.monaryo.internal.PaywallCarousel
import com.monaryo.internal.PaywallImage
import com.monaryo.internal.PaywallInputs
import com.monaryo.internal.PaywallRenderModel
import com.monaryo.internal.PaywallSurveyModel
import com.monaryo.internal.PaywallVideo
import com.monaryo.internal.countdown
import com.monaryo.internal.formatCountdown
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import java.util.Locale

/**
 * Teklife bağlı paywall'u (sözleşme 7.1) yerel Compose bileşenleriyle çizer.
 *
 * - CTA [Monaryo.purchase], "Satın alımları geri yükle" [Monaryo.restorePurchases] akışını çağırır.
 * - Görününce `paywall_impression`, satın almadan kapanınca `paywall_close`, CTA'da `purchase_started` olayı gönderilir.
 * - Paywall çizilemezse (teklifte paywall yok, desteklenmeyen şema, mağazada hiç paket yok) hiçbir şey çizilmez
 *   ve [onError] çağrılır.
 * - [onDismiss] verildiyse sistem geri tuşu/hareketi de kapatma düğmesi gibi davranır (`paywall_close` + [onDismiss]).
 *   [onDismiss] verilmezse geri tuşu uygulamanın kendi gezinmesine bırakılır. Satın alma ya da geri yükleme
 *   sürerken geri tuşu yok sayılır (işlem yarıda bırakılmaz).
 * - Ücretsiz deneme ve `{{trialDays}}`, paketin seçili teklifindeki fiyatı sıfır olan fazdan okunur
 *   ([Package.freeTrialPeriod]); CTA satın almada aynı teklif jetonunu ([Package.offerToken]) kullanır.
 *
 * [Monaryo.configure] çağrılmış olmalıdır. Köprülerden (React Native, Capacitor, Unity) ya da Compose kullanmayan
 * ekranlardan modal göstermek için [Monaryo.presentPaywall] kullanılabilir.
 *
 * Paywall'a konsolda çıkış teklifi tanımlandıysa kullanıcı satın almadan kapatınca (düğme ya da geri tuşu) paywall yerinde o
 * ekranla değişir ve [onDismiss] ikinci ekran kapatılınca çağrılır.
 *
 * Belgede çıkış anketi (`exitSurvey`, 1.5.0) varsa ve sıklık ile örnekleme izin veriyorsa satın almadan kapatınca (varsa çıkış
 * teklifi de satın alınmadan kapandıktan sonra) "neden?" sorusu alt sayfada sorulur. Seçilen yanıt `paywall_survey_response`
 * olayıyla gönderilir, "Geç" olay üretmez; [onDismiss] anket kapanınca bir kez çağrılır.
 *
 * @param onPurchaseCompleted Satın alma Monaryo'da doğrulandığında.
 * @param onRestoreCompleted Geri yükleme tamamlandığında; hakların durumu [CustomerInfo] ile denetlenmelidir.
 * @param onDismiss Kullanıcı kapatma düğmesine ya da geri tuşuna bastığında.
 * @param onError Paywall çizilemediğinde ya da satın alma/geri yükleme başarısız olduğunda (kullanıcı iptali hariç).
 */
@Composable
public fun Paywall(
    offering: Offering,
    modifier: Modifier = Modifier,
    onPurchaseCompleted: (PurchaseResult) -> Unit = {},
    onRestoreCompleted: (CustomerInfo) -> Unit = {},
    onDismiss: () -> Unit = NoDismiss,
    onError: (MonaryoException) -> Unit = {},
) {
    PaywallHost(
        offering = offering,
        modifier = modifier,
        edgeToEdge = false,
        onPurchaseCompleted = onPurchaseCompleted,
        onRestoreCompleted = onRestoreCompleted,
        onDismiss = onDismiss,
        onError = onError,
    )
}

/**
 * Bir yerleşimin (placement) teklifini [Monaryo.getOfferings] ile yükleyip paywall'unu [Paywall] ile çizer; yüklenirken
 * ilerleme göstergesi görünür. Yerleşimin hangi teklifi ve paywall'u göstereceği Monaryo konsolunda belirlenir.
 *
 * Yerleşim yüklenemezse ya da teklifi yoksa hiçbir şey çizilmez ve [onError] çağrılır. Öteki parametreler [Paywall] ile
 * aynıdır.
 *
 * @param placement Konsoldaki yerleşim anahtarı (örn. `onboarding`).
 */
@Composable
public fun PlacementPaywall(
    placement: String,
    modifier: Modifier = Modifier,
    onPurchaseCompleted: (PurchaseResult) -> Unit = {},
    onRestoreCompleted: (CustomerInfo) -> Unit = {},
    onDismiss: () -> Unit = NoDismiss,
    onError: (MonaryoException) -> Unit = {},
) {
    var offering by remember(placement) { mutableStateOf<Offering?>(null) }
    var failed by remember(placement) { mutableStateOf(false) }
    val current = offering
    when {
        current != null -> Paywall(
            offering = current,
            modifier = modifier,
            onPurchaseCompleted = onPurchaseCompleted,
            onRestoreCompleted = onRestoreCompleted,
            onDismiss = onDismiss,
            onError = onError,
        )
        !failed -> PaywallLoading(
            placement = placement,
            modifier = modifier,
            onLoaded = { offering = it },
            onError = {
                failed = true
                onError(it)
            },
        )
    }
}

/** Varsayılan kapatma işleyicisi: verilmediği anlaşılsın diye ayrı bir nesnedir (geri tuşu yakalanmaz). */
private val NoDismiss: () -> Unit = {}

/**
 * [Paywall] ve modal sunum etkinliğinin ortak gövdesi.
 *
 * @param edgeToEdge `true` ise arka plan sistem çubuklarının altına uzar, içerik güvenli alana çekilir.
 */
@Composable
internal fun PaywallHost(
    offering: Offering,
    modifier: Modifier,
    edgeToEdge: Boolean,
    onPurchaseCompleted: (PurchaseResult) -> Unit,
    onRestoreCompleted: (CustomerInfo) -> Unit,
    onDismiss: () -> Unit,
    onError: (MonaryoException) -> Unit,
) {
    val configuration = LocalConfiguration.current
    val locales = remember(configuration) {
        val list = configuration.locales
        (0 until list.size()).map { list.get(it) }
    }
    val monaryo = remember { Monaryo.shared }
    var showsExitOffer by rememberSaveable(offering.identifier) { mutableStateOf(false) }
    var showsSurvey by rememberSaveable(offering.identifier) { mutableStateOf(false) }
    // Anket olayı ana ekranın kapandığı andaki teklifle gönderilir (geri sayım bitince geçilen teklif olabilir). Yapılandırma
    // değişikliğinde kaybolursa ana teklif kullanılır.
    var surveyOffering by remember(offering.identifier) { mutableStateOf<Offering?>(null) }
    val exitOffer = offering.paywall?.exitOffer?.takeIf { showsExitOffer }
    key(exitOffer != null) {
        PaywallScreen(
            offering = exitOffer?.offering ?: offering,
            isExitOffer = exitOffer != null,
            locales = locales,
            monaryo = monaryo,
            modifier = modifier,
            edgeToEdge = edgeToEdge,
            handlesBack = onDismiss !== NoDismiss,
            onPurchaseCompleted = onPurchaseCompleted,
            onRestoreCompleted = onRestoreCompleted,
            onClose = { acquired, eventOffering ->
                if (exitOffer == null) surveyOffering = eventOffering
                when {
                    // Satın alan ya da alımını geri yükleyen kullanıcıya çıkış teklifi ve anket gösterilmez.
                    acquired -> onDismiss()
                    exitOffer == null && monaryo.claimExitOffer(offering, locales) -> showsExitOffer = true
                    monaryo.claimExitSurvey(offering) -> showsSurvey = true
                    else -> onDismiss()
                }
            },
            onError = onError,
        )
    }
    if (showsSurvey) {
        val survey = remember(offering, locales) { PaywallSurveyModel.create(offering, locales) }
        val closeSurvey = {
            showsSurvey = false
            onDismiss()
        }
        if (survey == null) {
            LaunchedEffect(Unit) { closeSurvey() }
        } else {
            val deviceLocaleTag = locales.firstOrNull()?.toLanguageTag() ?: Locale.getDefault().toLanguageTag()
            ExitSurveySheet(
                survey = survey,
                onAnswer = { optionId ->
                    monaryo.enqueuePaywallEvent(
                        PaywallEventType.PAYWALL_SURVEY_RESPONSE,
                        surveyOffering ?: offering,
                        locale = deviceLocaleTag,
                        surveyOption = optionId,
                    )
                },
                onClosed = closeSurvey,
            )
        }
    }
}

/** Çıkış anketi bu kapatmada sorulacaksa gösterildi diye işaretler (sıklık ve örnekleme cihazda; sözleşme 7.1). */
internal fun Monaryo.claimExitSurvey(offering: Offering): Boolean {
    val paywall = offering.paywall ?: return false
    val survey = paywall.document?.exitSurvey ?: return false
    return paywallState.claimExitSurvey(survey, paywall.id)
}

/**
 * Çıkış anketinin alt sayfası. Seçenek ya da "Geç" sayfayı kapatır; sürükleyerek, dışına dokunarak ya da geri tuşuyla
 * kapatmak "Geç" sayılır. [onAnswer] yalnız seçenek seçilince, [onClosed] sayfa kapanınca bir kez çağrılır.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ExitSurveySheet(
    survey: PaywallSurveyModel,
    onAnswer: (String) -> Unit,
    onClosed: () -> Unit,
) {
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val scope = rememberCoroutineScope()
    val colors = PaywallColors(survey.palette(isSystemInDarkTheme()))
    val currentOnAnswer by rememberUpdatedState(onAnswer)
    val currentOnClosed by rememberUpdatedState(onClosed)
    var closing by remember { mutableStateOf(false) }
    val questionFocus = remember { FocusRequester() }

    fun close(optionId: String?) {
        if (closing) return
        closing = true
        optionId?.let(currentOnAnswer)
        scope.launch { sheetState.hide() }.invokeOnCompletion { currentOnClosed() }
    }

    ModalBottomSheet(
        onDismissRequest = { close(null) },
        sheetState = sheetState,
        containerColor = colors.background,
        contentColor = colors.text,
    ) {
        CompositionLocalProvider(LocalLayoutDirection provides survey.layoutDirection) {
            Column(
                verticalArrangement = Arrangement.spacedBy(10.dp),
                modifier = Modifier
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .semantics { paneTitle = survey.question }
                    .padding(start = 20.dp, end = 20.dp, bottom = 16.dp),
            ) {
                Text(
                    text = survey.question,
                    color = colors.text,
                    fontSize = 20.sp,
                    lineHeight = 26.sp,
                    fontWeight = FontWeight.Bold,
                    textAlign = TextAlign.Center,
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(bottom = 6.dp)
                        .focusRequester(questionFocus)
                        .focusable()
                        .semantics { heading() },
                )
                for ((id, label) in survey.options) {
                    OutlinedButton(
                        onClick = { close(id) },
                        enabled = !closing,
                        border = BorderStroke(1.dp, colors.border),
                        colors = ButtonDefaults.outlinedButtonColors(
                            containerColor = colors.surface,
                            contentColor = colors.text,
                            disabledContainerColor = colors.surface,
                            disabledContentColor = colors.text,
                        ),
                        modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp),
                    ) {
                        Text(text = label, fontSize = 16.sp, textAlign = TextAlign.Center)
                    }
                }
                TextButton(
                    onClick = { close(null) },
                    enabled = !closing,
                    modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp),
                ) {
                    Text(text = survey.skip, color = colors.secondaryText, fontSize = 15.sp, textAlign = TextAlign.Center)
                }
            }
        }
    }
    // Sayfa açılınca odak soruya gelir; ekran okuyucu önce soruyu okur.
    LaunchedEffect(Unit) { runCatching { questionFocus.requestFocus() } }
}

/**
 * Çıkış teklifi şimdi gösterilebiliyorsa gösterildi diye işaretler. İkinci ekran çizilemiyorsa (ör. paketleri mağazada yok)
 * kullanıcı bekletilmez, paywall kapanır.
 */
internal fun Monaryo.claimExitOffer(offering: Offering, locales: List<Locale>): Boolean {
    val paywall = offering.paywall ?: return false
    val exitOffer = paywall.exitOffer ?: return false
    if (!paywallState.canShowExitOffer(exitOffer.frequency, paywall.id)) return false
    try {
        PaywallRenderModel.create(exitOffer.offering, locales)
    } catch (e: MonaryoException) {
        AndroidLogger.warn("Çıkış teklifi çizilemedi (${e.code}).", e)
        return false
    }
    paywallState.markExitOfferShown(paywall.id)
    return true
}

/** Tek bir paywall ekranı: ana paywall ya da onun çıkış teklifi. */
@Composable
private fun PaywallScreen(
    offering: Offering,
    isExitOffer: Boolean,
    locales: List<Locale>,
    monaryo: Monaryo,
    modifier: Modifier,
    edgeToEdge: Boolean,
    handlesBack: Boolean,
    onPurchaseCompleted: (PurchaseResult) -> Unit,
    onRestoreCompleted: (CustomerInfo) -> Unit,
    onClose: (acquired: Boolean, eventOffering: Offering) -> Unit,
    onError: (MonaryoException) -> Unit,
) {
    val countdown = remember(offering) {
        val paywall = offering.paywall
        val component = paywall?.document?.countdown()
        val read = { component?.let { monaryo.paywallState.readCountdown(it, paywall.id) } }
        CountdownTimer(read)
    }
    LaunchedEffect(countdown) { countdown.run() }
    val countdownEnded by remember(countdown) { derivedStateOf { countdown.state?.ended == true } }
    var selectedTabId by rememberSaveable(offering.identifier) { mutableStateOf<String?>(null) }
    val inputs = PaywallInputs(
        selectedTabId = selectedTabId,
        countdownEnded = countdownEnded,
        variables = monaryo.paywallVariables,
        languageTag = locales.firstOrNull()?.toLanguageTag(),
        country = monaryo.paywallCountry,
    )
    val result = remember(offering, locales, inputs) {
        try {
            monaryo.requirePurchasesEnabled()
            Result.success(PaywallRenderModel.create(offering, locales, inputs))
        } catch (e: MonaryoException) {
            Result.failure(e)
        }
    }
    val currentOnError by rememberUpdatedState(onError)
    val model = result.getOrNull()
    if (model == null) {
        val error = result.exceptionOrNull() as MonaryoException
        LaunchedEffect(error) { currentOnError(error) }
        return
    }
    PaywallContent(
        offeringId = offering.identifier,
        model = model,
        countdown = countdown,
        isExitOffer = isExitOffer,
        monaryo = monaryo,
        modifier = modifier,
        edgeToEdge = edgeToEdge,
        handlesBack = handlesBack,
        onSelectTab = { selectedTabId = it },
        onPurchaseCompleted = onPurchaseCompleted,
        onRestoreCompleted = onRestoreCompleted,
        onClose = onClose,
        onError = onError,
    )
}

/** Ekrandaki geri sayım; saniye değişimi yalnız sayacı, bitişi bütün ekranı yeniden çizdirir. */
private class CountdownTimer(private val read: () -> CountdownState?) {
    var state by mutableStateOf(read())
        private set

    suspend fun run() {
        while (true) {
            val current = state
            if (current == null || current.ended) return
            delay(current.millisToNextTick)
            state = read()
        }
    }
}

@Composable
private fun PaywallContent(
    /** Gösterilen ekranın kendi teklifi; geri sayım bitince geçilen teklif [PaywallRenderModel.offering] olur. */
    offeringId: String,
    model: PaywallRenderModel,
    countdown: CountdownTimer,
    isExitOffer: Boolean,
    monaryo: Monaryo,
    modifier: Modifier,
    edgeToEdge: Boolean,
    handlesBack: Boolean,
    onSelectTab: (String) -> Unit,
    onPurchaseCompleted: (PurchaseResult) -> Unit,
    onRestoreCompleted: (CustomerInfo) -> Unit,
    /** Kullanıcı kapattı; çıkış teklifi, anket ya da kapanış kararı [PaywallHost]'tadır. */
    onClose: (acquired: Boolean, eventOffering: Offering) -> Unit,
    onError: (MonaryoException) -> Unit,
) {
    val context = LocalContext.current
    val activity = remember(context) { context.findActivity() }
    val uriHandler = LocalUriHandler.current
    val scope = rememberCoroutineScope()
    val palette = model.palette(isSystemInDarkTheme())
    val colors = remember(palette) { PaywallColors(palette) }
    val shape = RoundedCornerShape(model.document.theme.cornerRadius.dp)
    val deviceLocaleTag = LocalConfiguration.current.locales.get(0)?.toLanguageTag() ?: Locale.getDefault().toLanguageTag()

    var selectedId by rememberSaveable(offeringId) { mutableStateOf<String?>(null) }
    val selected = model.packages.firstOrNull { it.identifier == selectedId } ?: model.defaultPackage
    var inProgress by remember { mutableStateOf(false) }
    var errorMessage by remember { mutableStateOf<String?>(null) }
    var impressionSent by rememberSaveable(offeringId) { mutableStateOf(false) }
    var finished by rememberSaveable(offeringId) { mutableStateOf(false) }
    // Satın alan ya da alımını geri yükleyen kullanıcıya çıkış teklifi gösterilmez.
    var acquired by rememberSaveable(offeringId) { mutableStateOf(false) }

    val currentOnPurchase by rememberUpdatedState(onPurchaseCompleted)
    val currentOnRestore by rememberUpdatedState(onRestoreCompleted)
    val currentOnError by rememberUpdatedState(onError)
    val currentModel by rememberUpdatedState(model)

    fun track(type: PaywallEventType, packageId: String? = null) {
        monaryo.enqueuePaywallEvent(type, currentModel.offering, packageId, deviceLocaleTag, isExitOffer)
    }

    LaunchedEffect(offeringId) {
        if (!impressionSent) {
            impressionSent = true
            track(PaywallEventType.PAYWALL_IMPRESSION, selected.identifier)
        }
    }
    // Uygulama paywall'u kendi akışıyla (örn. geri tuşu) kaldırırsa da satın almadan kapanma bildirilir;
    // yapılandırma değişikliğinde (döndürme) bileşen yeniden kurulacağı için bildirilmez.
    DisposableEffect(offeringId) {
        onDispose {
            // Durum doğrudan okunur: kapatmayla aynı karede kaldırılan ekran bir daha çizilmez, kopyası eski kalırdı.
            if (!finished && activity?.isChangingConfigurations != true) track(PaywallEventType.PAYWALL_CLOSE)
        }
    }

    fun dismiss() {
        finished = true
        track(PaywallEventType.PAYWALL_CLOSE)
        onClose(acquired, currentModel.offering)
    }

    // İşlem sürerken geri tuşu tüketilir ve yok sayılır; aksi halde kapatma düğmesiyle aynı akış çalışır.
    BackHandler(enabled = handlesBack || inProgress) {
        if (!inProgress) dismiss()
    }

    fun purchase() {
        val pkg = selected
        errorMessage = null
        val host = activity
        if (host == null) {
            errorMessage = model.sdkStrings.purchaseFailed
            currentOnError(MonaryoException(MonaryoException.STORE_PROBLEM, "Paywall bir Activity içinde çizilmeli."))
            return
        }
        track(PaywallEventType.PURCHASE_STARTED, pkg.identifier)
        inProgress = true
        scope.launch {
            try {
                val purchaseResult = monaryo.purchaseFromPaywall(host, pkg, model.offering, deviceLocaleTag)
                finished = true
                acquired = true
                currentOnPurchase(purchaseResult)
            } catch (e: CancellationException) {
                throw e
            } catch (_: MonaryoException.PurchaseCancelled) {
                // Kullanıcı vazgeçti; paywall açık kalır.
            } catch (e: MonaryoException) {
                if (e !is MonaryoException.PurchasePending) errorMessage = model.sdkStrings.purchaseFailed
                currentOnError(e)
            } finally {
                inProgress = false
            }
        }
    }

    fun restore() {
        errorMessage = null
        inProgress = true
        scope.launch {
            try {
                val info = monaryo.restorePurchases()
                finished = true
                acquired = info.activeEntitlements.isNotEmpty()
                currentOnRestore(info)
            } catch (e: CancellationException) {
                throw e
            } catch (e: MonaryoException) {
                errorMessage = model.sdkStrings.restoreFailed
                currentOnError(e)
            } finally {
                inProgress = false
            }
        }
    }

    CompositionLocalProvider(LocalLayoutDirection provides model.layoutDirection) {
        // Ekran yerinde değiştiği için ekran okuyucuya yeni başlık duyurulur.
        val pane = if (isExitOffer) Modifier.semantics { paneTitle = model.title(selected) } else Modifier
        // Çıkış teklifi kullanıcıyı ekranda tutamaz: düğme belgede kapalı olsa da gösterilir.
        val showsClose = isExitOffer || model.document.closeButton
        Box(modifier = modifier.fillMaxSize().background(colors.background).then(pane)) {
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .then(if (edgeToEdge) Modifier.windowInsetsPadding(WindowInsets.safeDrawing) else Modifier)
                    .verticalScroll(rememberScrollState())
                    // Üst boşluk, uzun başlığın kapatma düğmesinin altına girmesini önler.
                    .padding(start = 20.dp, top = if (showsClose) 56.dp else 24.dp, end = 20.dp, bottom = 24.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                for ((index, component) in model.document.components.withIndex()) {
                    if (!model.isVisible(component, selected)) continue
                    // Gizlenen bileşen öbürlerinin durumunu (karusel sayfası, video) kaydırmaz.
                    key(index) {
                        when (component) {
                            is PaywallComponent.Image -> PaywallImage(
                                url = component.url,
                                aspectRatio = component.aspectRatio,
                                fit = component.fit,
                                contentDescription = model.altText(component.altKey, selected),
                                shape = shape,
                                placeholderColor = colors.surface,
                            )
                            is PaywallComponent.Title -> Text(
                                text = model.text(component.textKey, selected),
                                color = colors.text,
                                fontSize = 28.sp,
                                lineHeight = 34.sp,
                                fontWeight = FontWeight.Bold,
                                textAlign = TextAlign.Center,
                                modifier = Modifier.fillMaxWidth().semantics { heading() },
                            )
                            is PaywallComponent.Subtitle -> Text(
                                text = model.text(component.textKey, selected),
                                color = colors.secondaryText,
                                fontSize = 17.sp,
                                lineHeight = 23.sp,
                                textAlign = TextAlign.Center,
                                modifier = Modifier.fillMaxWidth(),
                            )
                            is PaywallComponent.Text -> Text(
                                text = model.text(component.textKey, selected),
                                color = colors.text,
                                fontSize = 15.sp,
                                lineHeight = 21.sp,
                                modifier = Modifier.fillMaxWidth(),
                            )
                            is PaywallComponent.Features -> Features(component, model, selected, colors)
                            is PaywallComponent.Packages -> Packages(
                                component = component,
                                model = model,
                                selected = selected,
                                enabled = !inProgress,
                                colors = colors,
                                shape = shape,
                                onSelect = { selectedId = it.identifier },
                            )
                            is PaywallComponent.Cta -> {
                                Button(
                                    onClick = ::purchase,
                                    enabled = !inProgress,
                                    shape = shape,
                                    colors = ButtonDefaults.buttonColors(
                                        containerColor = colors.accent,
                                        contentColor = colors.onAccent,
                                        disabledContainerColor = colors.accent.copy(alpha = 0.6f),
                                        disabledContentColor = colors.onAccent,
                                    ),
                                    modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp),
                                ) {
                                    if (inProgress) {
                                        CircularProgressIndicator(
                                            color = colors.onAccent,
                                            strokeWidth = 2.dp,
                                            modifier = Modifier
                                                .size(22.dp)
                                                .semantics { contentDescription = model.sdkStrings.processing },
                                        )
                                    } else {
                                        Text(
                                            text = model.ctaText(selected),
                                            fontSize = 17.sp,
                                            fontWeight = FontWeight.SemiBold,
                                            textAlign = TextAlign.Center,
                                        )
                                    }
                                }
                                errorMessage?.let { message ->
                                    Text(
                                        text = message,
                                        color = ERROR_COLOR,
                                        fontSize = 14.sp,
                                        textAlign = TextAlign.Center,
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .semantics { liveRegion = LiveRegionMode.Polite },
                                    )
                                }
                            }
                            is PaywallComponent.Legal -> Legal(
                                component = component,
                                model = model,
                                selected = selected,
                                colors = colors,
                                enabled = !inProgress,
                                onOpenUrl = { url -> runCatching { uriHandler.openUri(url) } },
                                onRestore = ::restore,
                            )
                            is PaywallComponent.Spacer -> Spacer(Modifier.height(component.size.dp))
                            is PaywallComponent.Countdown -> Countdown(component, model, countdown, selected, colors, shape)
                            is PaywallComponent.Video -> PaywallVideo(
                                component = component,
                                description = model.altText(component.altKey, selected),
                                strings = model.sdkStrings,
                                shape = shape,
                                colors = colors,
                            )
                            is PaywallComponent.Carousel -> PaywallCarousel(
                                component = component,
                                pages = component.pages.map { page ->
                                    CarouselPage(
                                        url = page.url,
                                        description = model.altText(page.altKey, selected),
                                        title = model.optionalText(page.titleKey, selected),
                                        text = model.optionalText(page.textKey, selected),
                                    )
                                },
                                shape = shape,
                                colors = colors,
                            )
                            is PaywallComponent.Tabs -> Tabs(
                                model = model,
                                enabled = !inProgress,
                                colors = colors,
                                shape = shape,
                                onSelect = { tab ->
                                    if (tab.id != model.selectedTab?.id) {
                                        // Her sekme kendi varsayılan paketiyle açılır.
                                        selectedId = null
                                        onSelectTab(tab.id)
                                    }
                                },
                            )
                        }
                    }
                }
            }
            if (showsClose) {
                IconButton(
                    onClick = ::dismiss,
                    enabled = !inProgress,
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .then(if (edgeToEdge) Modifier.windowInsetsPadding(WindowInsets.safeDrawing) else Modifier)
                        .padding(4.dp)
                        .semantics { contentDescription = model.rawString("close") },
                ) {
                    CloseGlyph(colors.secondaryText)
                }
            }
        }
    }
}

/** Kalan süre ya da süre dolduysa bitiş metni; her saniye değişen değer ekran okuyucuya duyurulmaz. */
@Composable
private fun Countdown(
    component: PaywallComponent.Countdown,
    model: PaywallRenderModel,
    countdown: CountdownTimer,
    selected: Package,
    colors: PaywallColors,
    shape: Shape,
) {
    val state = countdown.state ?: return
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(2.dp),
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(colors.surface)
            .padding(horizontal = 14.dp, vertical = 10.dp)
            .semantics(mergeDescendants = true) {},
    ) {
        if (state.ended) {
            (component.onEnd as? CountdownEnd.Text)?.let {
                Text(
                    text = model.text(it.textKey, selected),
                    color = colors.text,
                    fontSize = 16.sp,
                    fontWeight = FontWeight.Bold,
                    textAlign = TextAlign.Center,
                )
            }
        } else {
            model.optionalText(component.labelKey, selected)?.let {
                Text(text = it, color = colors.secondaryText, fontSize = 14.sp, textAlign = TextAlign.Center)
            }
            Text(
                text = formatCountdown(state.remainingSeconds, model.sdkStrings),
                color = colors.text,
                fontSize = 22.sp,
                fontWeight = FontWeight.Bold,
                textAlign = TextAlign.Center,
                // Eş genişlikli rakamlar: metin her saniye yana kaymaz.
                style = TextStyle(fontFeatureSettings = "tnum"),
            )
        }
    }
}

@Composable
private fun Tabs(
    model: PaywallRenderModel,
    enabled: Boolean,
    colors: PaywallColors,
    shape: Shape,
    onSelect: (PaywallTab) -> Unit,
) {
    Row(
        horizontalArrangement = Arrangement.spacedBy(4.dp),
        modifier = Modifier
            .fillMaxWidth()
            .height(IntrinsicSize.Min)
            .clip(shape)
            .background(colors.surface)
            .padding(4.dp)
            .selectableGroup(),
    ) {
        for (tab in model.tabs) {
            val isSelected = tab.id == model.selectedTab?.id
            Box(
                contentAlignment = Alignment.Center,
                modifier = Modifier
                    .weight(1f)
                    .fillMaxHeight()
                    .heightIn(min = 48.dp)
                    .clip(shape)
                    .background(if (isSelected) colors.accent else Color.Transparent)
                    .selectable(selected = isSelected, enabled = enabled, role = Role.Tab) { onSelect(tab) }
                    .padding(horizontal = 10.dp, vertical = 6.dp),
            ) {
                Text(
                    text = model.rawString(tab.labelKey),
                    color = if (isSelected) colors.onAccent else colors.text,
                    fontSize = 15.sp,
                    fontWeight = FontWeight.SemiBold,
                    textAlign = TextAlign.Center,
                )
            }
        }
    }
}

@Composable
private fun Features(
    component: PaywallComponent.Features,
    model: PaywallRenderModel,
    selected: Package,
    colors: PaywallColors,
) {
    Column(verticalArrangement = Arrangement.spacedBy(12.dp), modifier = Modifier.fillMaxWidth()) {
        for (item in component.items) {
            Row(verticalAlignment = Alignment.Top) {
                FeatureIconGlyph(item.icon, colors.accent)
                Spacer(Modifier.width(12.dp))
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = model.text(item.titleKey, selected),
                        color = colors.text,
                        fontSize = 16.sp,
                        fontWeight = FontWeight.SemiBold,
                    )
                    item.bodyKey?.let { key ->
                        Text(text = model.text(key, selected), color = colors.secondaryText, fontSize = 14.sp)
                    }
                }
            }
        }
    }
}

@Composable
private fun Packages(
    component: PaywallComponent.Packages,
    model: PaywallRenderModel,
    selected: Package,
    enabled: Boolean,
    colors: PaywallColors,
    shape: Shape,
    onSelect: (Package) -> Unit,
) {
    val content: @Composable (Package, Modifier) -> Unit = { pkg, itemModifier ->
        PackageOption(
            pkg = pkg,
            model = model,
            isSelected = pkg.identifier == selected.identifier,
            enabled = enabled,
            colors = colors,
            shape = shape,
            centered = component.style == PackagesStyle.CARDS,
            onClick = { onSelect(pkg) },
            modifier = itemModifier,
        )
    }
    if (component.style == PackagesStyle.CARDS) {
        Row(
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            modifier = Modifier.fillMaxWidth().selectableGroup(),
        ) {
            for (pkg in model.packages) content(pkg, Modifier.weight(1f))
        }
    } else {
        Column(
            verticalArrangement = Arrangement.spacedBy(8.dp),
            modifier = Modifier.fillMaxWidth().selectableGroup(),
        ) {
            for (pkg in model.packages) content(pkg, Modifier.fillMaxWidth())
        }
    }
}

@Composable
private fun PackageOption(
    pkg: Package,
    model: PaywallRenderModel,
    isSelected: Boolean,
    enabled: Boolean,
    colors: PaywallColors,
    shape: Shape,
    centered: Boolean,
    onClick: () -> Unit,
    modifier: Modifier,
) {
    val alignment = if (centered) Alignment.CenterHorizontally else Alignment.Start
    val textAlign = if (centered) TextAlign.Center else TextAlign.Start
    Column(
        horizontalAlignment = alignment,
        verticalArrangement = Arrangement.spacedBy(2.dp),
        modifier = modifier
            .clip(shape)
            .background(colors.surface)
            .border(BorderStroke(if (isSelected) 2.dp else 1.dp, if (isSelected) colors.accent else colors.border), shape)
            .selectable(selected = isSelected, enabled = enabled, role = Role.RadioButton, onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 12.dp),
    ) {
        model.badge(pkg)?.let { badge ->
            Text(
                text = badge,
                color = colors.onAccent,
                fontSize = 12.sp,
                fontWeight = FontWeight.SemiBold,
                modifier = Modifier
                    .clip(RoundedCornerShape(50))
                    .background(colors.accent)
                    .padding(horizontal = 8.dp, vertical = 2.dp),
            )
        }
        Text(
            text = model.packageTitle(pkg),
            color = colors.text,
            fontSize = 16.sp,
            fontWeight = FontWeight.SemiBold,
            textAlign = textAlign,
        )
        Text(text = model.priceLine(pkg), color = colors.text, fontSize = 15.sp, textAlign = textAlign)
        model.pricePerMonthLine(pkg)?.let {
            Text(text = it, color = colors.secondaryText, fontSize = 13.sp, textAlign = textAlign)
        }
    }
}

@Composable
private fun Legal(
    component: PaywallComponent.Legal,
    model: PaywallRenderModel,
    selected: Package,
    colors: PaywallColors,
    enabled: Boolean,
    onOpenUrl: (String) -> Unit,
    onRestore: () -> Unit,
) {
    Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.fillMaxWidth()) {
        component.footnoteKey?.let { key ->
            Text(
                text = model.text(key, selected),
                color = colors.secondaryText,
                fontSize = 12.sp,
                lineHeight = 16.sp,
                textAlign = TextAlign.Center,
                modifier = Modifier.fillMaxWidth(),
            )
        }
        Row(
            horizontalArrangement = Arrangement.Center,
            verticalAlignment = Alignment.CenterVertically,
            modifier = Modifier.fillMaxWidth(),
        ) {
            LegalButton(model.rawString("legal.terms"), colors, enabled = true) { onOpenUrl(component.termsUrl) }
            LegalButton(model.rawString("legal.restore"), colors, enabled = enabled, onClick = onRestore)
            LegalButton(model.rawString("legal.privacy"), colors, enabled = true) { onOpenUrl(component.privacyUrl) }
        }
    }
}

@Composable
private fun LegalButton(label: String, colors: PaywallColors, enabled: Boolean, onClick: () -> Unit) {
    TextButton(onClick = onClick, enabled = enabled) {
        Text(text = label, color = colors.secondaryText, fontSize = 12.sp, textAlign = TextAlign.Center)
    }
}

/** Belgedeki ARGB paletinin Compose renkleri. */
internal class PaywallColors(palette: PaywallPalette) {
    val background = Color(palette.background)
    val surface = Color(palette.surface)
    val text = Color(palette.text)
    val secondaryText = Color(palette.secondaryText)
    val accent = Color(palette.accent)
    val onAccent = Color(palette.onAccent)
    val border = Color(palette.border)
}

/** Belgede hata rengi bulunmaz; Material 3 varsayılan hata rengi kullanılır. */
private val ERROR_COLOR = Color(0xFFB3261E)

internal tailrec fun Context.findActivity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.findActivity()
    else -> null
}
