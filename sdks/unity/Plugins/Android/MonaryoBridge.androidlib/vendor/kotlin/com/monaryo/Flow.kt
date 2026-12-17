package com.monaryo

import android.app.Activity
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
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
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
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
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.monaryo.internal.BackGlyph
import com.monaryo.internal.CloseGlyph
import com.monaryo.internal.FeatureIconGlyph
import com.monaryo.internal.FlowEffect
import com.monaryo.internal.FlowParser
import com.monaryo.internal.FlowRenderModel
import com.monaryo.internal.FlowSession
import com.monaryo.internal.FlowSessions
import com.monaryo.internal.FlowState
import com.monaryo.internal.PaywallImage

/**
 * [Monaryo.getFlow] ile alınan karşılama akışını (sözleşme 7.4) yerel Compose bileşenleriyle çizer.
 *
 * Akış olayları kendiliğinden gönderilir. Sistem geri tuşu önceki ekrana döner, ilk ekranda (belge izin veriyorsa) akışı
 * kapatır. Döndürmede akış kaldığı yerden sürer. Bileşen akış bitmeden kaldırılırsa akış kapatılmış sayılır ve [onFinish]
 * çağrılmaz.
 *
 * [Monaryo.configure] çağrılmış olmalıdır. Modal göstermek için [Monaryo.presentFlow].
 *
 * Ad, `kotlinx.coroutines.flow.Flow` ile aynıdır; ikisini aynı dosyada kullanıyorsanız birini `import … as` ile adlandırın.
 *
 * @param onFinish Akış tamamlanınca ya da kapatılınca bir kez çağrılır; akışı ekrandan uygulama kaldırır.
 */
@Composable
public fun Flow(
    flow: MonaryoFlow,
    modifier: Modifier = Modifier,
    options: FlowOptions = FlowOptions(),
    onFinish: (FlowResult) -> Unit,
) {
    val context = LocalContext.current
    val activity = remember(context) { context.findActivity() }
    val deviceLocaleTag = LocalConfiguration.current.locales.get(0)?.toLanguageTag()
    key(flow.id, flow.version) {
        var sessionId by rememberSaveable { mutableStateOf<String?>(null) }
        val session = remember {
            FlowSessions.obtain(sessionId) { Monaryo.shared.newFlowSession(flow, deviceLocaleTag) }.also { sessionId = it.id }
        }
        DisposableEffect(session) {
            onDispose {
                // Döndürmede ya da sistem arka plandaki etkinliği geri aldığında bileşen yeniden kurulur; oturum korunur.
                val willReturn = activity != null && !activity.isFinishing &&
                    (activity.isChangingConfigurations || activity.isDestroyed)
                if (!willReturn) FlowSessions.release(session)
            }
        }
        FlowHost(session, options, modifier, edgeToEdge = false, onFinish = onFinish)
    }
}

/**
 * [Flow] ve modal sunum etkinliğinin ortak gövdesi.
 *
 * @param edgeToEdge `true` ise arka plan sistem çubuklarının altına uzar, içerik güvenli alana çekilir.
 */
@Composable
internal fun FlowHost(
    session: FlowSession,
    options: FlowOptions,
    modifier: Modifier,
    edgeToEdge: Boolean,
    onFinish: (FlowResult) -> Unit,
) {
    val context = LocalContext.current
    val activity = remember(context) { context.findActivity() }
    val uriHandler = LocalUriHandler.current
    val configuration = LocalConfiguration.current
    val document = session.flow.document
    val model = remember(session, configuration) {
        val locales = configuration.locales
        FlowRenderModel(document, (0 until locales.size()).map { locales.get(it) })
    }
    val palette = model.palette(isSystemInDarkTheme())
    val colors = remember(palette) { PaywallColors(palette) }
    val shape = RoundedCornerShape(document.theme.cornerRadius.dp)
    val state by session.state.collectAsState()
    val currentOnFinish by rememberUpdatedState(onFinish)

    LaunchedEffect(session) { session.attach() }
    LaunchedEffect(state.result) { session.takeResult()?.let { currentOnFinish(it) } }
    BackHandler(enabled = state.result == null) { session.systemBack() }

    val run: (FlowEffect?) -> Unit = { effect ->
        when (effect) {
            null -> Unit
            is FlowEffect.OpenUrl -> options.onOpenUrl?.invoke(effect.url) ?: runCatching { uriHandler.openUri(effect.url) }
            is FlowEffect.ShowPaywall -> showPaywall(activity, effect, session)
            is FlowEffect.RequestNotifications -> {
                val handler = options.onRequestNotifications
                if (handler == null || activity == null) {
                    session.resume(effect.token)
                } else {
                    handler(activity) { session.resume(effect.token) }
                }
            }
        }
    }

    CompositionLocalProvider(LocalLayoutDirection provides model.layoutDirection) {
        BoxWithConstraints(
            modifier = modifier
                .fillMaxSize()
                .background(colors.background)
                .then(if (edgeToEdge) Modifier.windowInsetsPadding(WindowInsets.safeDrawing) else Modifier),
        ) {
            val maxPinnedHeight = maxHeight / 2
            Column(modifier = Modifier.fillMaxSize()) {
                if (document.progressBar) ProgressBar(model.progress(state.screenIndex), colors)
                FlowHeader(session, state, model, colors)
                // Ekran değişince kaydırma konumu ve odak sıfırdan kurulur.
                key(state.visit) {
                    FlowScreenContent(
                        session = session,
                        state = state,
                        model = model,
                        colors = colors,
                        shape = shape,
                        onEffect = run,
                        modifier = Modifier.weight(1f),
                    )
                    val pinned = FlowRenderModel.pinnedButtons(session.screen(state))
                    if (pinned.isNotEmpty()) {
                        Column(
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                            // Çok büyük yazı boyutunda düğmeler içeriği tamamen örtmesin diye kendi içinde kayar.
                            modifier = Modifier
                                .fillMaxWidth()
                                .heightIn(max = maxPinnedHeight)
                                .verticalScroll(rememberScrollState())
                                .padding(horizontal = 20.dp, vertical = 12.dp),
                        ) {
                            for (button in pinned) FlowButton(button, session, state, model, colors, shape, run)
                        }
                    }
                }
            }
        }
    }
}

/** Yerleşimin paywall'unu akışın üzerinde açar; sonuç ne olursa olsun akış sürer. */
private fun showPaywall(activity: Activity?, effect: FlowEffect.ShowPaywall, session: FlowSession) {
    if (activity == null) {
        session.resume(effect.token)
        return
    }
    Monaryo.shared.presentPaywallForPlacement(activity, effect.placement) { session.resume(effect.token) }
}

@Composable
private fun ProgressBar(progress: Float, colors: PaywallColors) {
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .padding(start = 20.dp, end = 20.dp, top = 12.dp)
            .height(4.dp)
            .clip(CircleShape)
            .background(colors.border)
            .semantics { progressBarRangeInfo = ProgressBarRangeInfo(progress, 0f..1f) },
    ) {
        Box(Modifier.fillMaxWidth(progress).fillMaxHeight().background(colors.accent))
    }
}

/** Geri, atlama ve kapatma düğmeleri; ekranlar arasında içerik kaymasın diye satır boşken de yer tutar. */
@Composable
private fun FlowHeader(session: FlowSession, state: FlowState, model: FlowRenderModel, colors: PaywallColors) {
    val document = session.flow.document
    if (!document.backButton && !document.closeButton && document.screens.all { it.skip == null }) return
    val enabled = !state.busy && state.result == null
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp).padding(horizontal = 4.dp),
    ) {
        if (document.backButton && state.canGoBack) {
            IconButton(
                onClick = session::goBack,
                enabled = enabled,
                modifier = Modifier.semantics { contentDescription = model.text("flow.back") },
            ) {
                BackGlyph(colors.secondaryText)
            }
        }
        Row(horizontalArrangement = Arrangement.End, modifier = Modifier.weight(1f)) {
            session.screen(state).skip?.let { skip ->
                TextButton(
                    onClick = { session.skip(state.visit) },
                    enabled = enabled,
                    modifier = Modifier.heightIn(min = 48.dp),
                ) {
                    Text(text = model.text(skip.textKey ?: FlowParser.SKIP_KEY), color = colors.secondaryText, fontSize = 15.sp)
                }
            }
        }
        if (document.closeButton) {
            IconButton(
                onClick = session::close,
                enabled = state.result == null,
                modifier = Modifier.semantics { contentDescription = model.text("flow.close") },
            ) {
                CloseGlyph(colors.secondaryText)
            }
        }
    }
}

@Composable
private fun FlowScreenContent(
    session: FlowSession,
    state: FlowState,
    model: FlowRenderModel,
    colors: PaywallColors,
    shape: Shape,
    onEffect: (FlowEffect?) -> Unit,
    modifier: Modifier,
) {
    val screen = session.screen(state)
    val content = screen.components.dropLast(FlowRenderModel.pinnedButtons(screen).size)
    val focusTarget = content.firstOrNull { it is FlowComponent.Title }
        ?: content.firstOrNull { it is FlowComponent.Subtitle || it is FlowComponent.Text }
    val focusRequester = remember { FocusRequester() }
    val scrollState = rememberScrollState()
    if (focusTarget != null) {
        LaunchedEffect(Unit) {
            // Ekran okuyucu yeni ekranı başlığından okumaya başlar; odak içeriği kaydırırsa ekran yine başta kalır.
            focusRequester.requestFocus()
            withFrameNanos { }
            scrollState.scrollTo(0)
        }
    }
    Column(
        modifier = modifier
            .fillMaxWidth()
            .verticalScroll(scrollState)
            .padding(horizontal = 20.dp, vertical = 16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        for (component in content) {
            val focus = if (component === focusTarget) Modifier.focusRequester(focusRequester).focusable() else Modifier
            when (component) {
                is FlowComponent.Icon -> Box(contentAlignment = Alignment.Center, modifier = Modifier.fillMaxWidth()) {
                    FeatureIconGlyph(component.icon, colors.accent, size = 64.dp)
                }
                is FlowComponent.Image -> PaywallImage(
                    url = component.url,
                    aspectRatio = component.aspectRatio,
                    fit = component.fit,
                    contentDescription = model.altText(component.altKey),
                    shape = shape,
                    placeholderColor = colors.surface,
                    hideOnFailure = true,
                )
                is FlowComponent.Title -> Text(
                    text = model.text(component.textKey),
                    color = colors.text,
                    fontSize = 28.sp,
                    lineHeight = 34.sp,
                    fontWeight = FontWeight.Bold,
                    textAlign = TextAlign.Center,
                    modifier = focus.fillMaxWidth().semantics { heading() },
                )
                is FlowComponent.Subtitle -> Text(
                    text = model.text(component.textKey),
                    color = colors.secondaryText,
                    fontSize = 17.sp,
                    lineHeight = 23.sp,
                    textAlign = TextAlign.Center,
                    modifier = focus.fillMaxWidth(),
                )
                is FlowComponent.Text -> Text(
                    text = model.text(component.textKey),
                    color = colors.text,
                    fontSize = 15.sp,
                    lineHeight = 21.sp,
                    modifier = focus.fillMaxWidth(),
                )
                is FlowComponent.Features -> FlowFeatures(component, model, colors)
                is FlowComponent.Spacer -> Spacer(Modifier.height(component.size.dp))
                is FlowComponent.Choice -> FlowChoice(component, session, state, model, colors, shape, onEffect)
                is FlowComponent.Button -> FlowButton(component, session, state, model, colors, shape, onEffect)
            }
        }
    }
}

@Composable
private fun FlowFeatures(component: FlowComponent.Features, model: FlowRenderModel, colors: PaywallColors) {
    Column(verticalArrangement = Arrangement.spacedBy(12.dp), modifier = Modifier.fillMaxWidth()) {
        for (item in component.items) {
            Row(verticalAlignment = Alignment.Top) {
                FeatureIconGlyph(item.icon, colors.accent)
                Spacer(Modifier.width(12.dp))
                Column(modifier = Modifier.weight(1f)) {
                    Text(text = model.text(item.titleKey), color = colors.text, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
                    item.bodyKey?.let { Text(text = model.text(it), color = colors.secondaryText, fontSize = 14.sp) }
                }
            }
        }
    }
}

@Composable
private fun FlowChoice(
    question: FlowComponent.Choice,
    session: FlowSession,
    state: FlowState,
    model: FlowRenderModel,
    colors: PaywallColors,
    shape: Shape,
    onEffect: (FlowEffect?) -> Unit,
) {
    val selected = state.selections[question.id].orEmpty()
    val enabled = !state.busy && state.result == null
    Column(
        verticalArrangement = Arrangement.spacedBy(8.dp),
        modifier = Modifier.fillMaxWidth().then(if (question.multiple) Modifier else Modifier.selectableGroup()),
    ) {
        question.titleKey?.let {
            Text(text = model.text(it), color = colors.text, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
        }
        for (option in question.options) {
            val isSelected = option.id in selected
            val onClick = { onEffect(session.select(question, option, state.visit)) }
            Row(
                verticalAlignment = Alignment.CenterVertically,
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 52.dp)
                    .clip(shape)
                    .background(colors.surface)
                    .border(BorderStroke(if (isSelected) 2.dp else 1.dp, if (isSelected) colors.accent else colors.border), shape)
                    .then(
                        if (question.multiple) {
                            Modifier.toggleable(isSelected, enabled = enabled, role = Role.Checkbox) { onClick() }
                        } else {
                            Modifier.selectable(isSelected, enabled = enabled, role = Role.RadioButton, onClick = onClick)
                        },
                    )
                    .padding(horizontal = 16.dp, vertical = 12.dp),
            ) {
                option.icon?.let {
                    FeatureIconGlyph(it, colors.accent)
                    Spacer(Modifier.width(12.dp))
                }
                Text(text = model.text(option.textKey), color = colors.text, fontSize = 16.sp, modifier = Modifier.weight(1f))
                Spacer(Modifier.width(12.dp))
                SelectionMark(isSelected, question.multiple, colors)
            }
        }
    }
}

/** Seçim işareti (tek seçimde daire, çokluda kare); durum ekran okuyucuya satırın kendisinden bildirilir. */
@Composable
private fun SelectionMark(selected: Boolean, multiple: Boolean, colors: PaywallColors) {
    val markShape = if (multiple) RoundedCornerShape(6.dp) else CircleShape
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .size(22.dp)
            .clip(markShape)
            .background(if (selected) colors.accent else Color.Transparent)
            .border(BorderStroke(2.dp, if (selected) colors.accent else colors.border), markShape),
    ) {
        if (selected) FeatureIconGlyph(FeatureIcon.CHECK, colors.onAccent, size = 16.dp)
    }
}

@Composable
private fun FlowButton(
    button: FlowComponent.Button,
    session: FlowSession,
    state: FlowState,
    model: FlowRenderModel,
    colors: PaywallColors,
    shape: Shape,
    onEffect: (FlowEffect?) -> Unit,
) {
    val container = when (button.style) {
        FlowButtonStyle.PRIMARY -> colors.accent
        FlowButtonStyle.SECONDARY -> colors.surface
        FlowButtonStyle.LINK -> Color.Transparent
    }
    val label = when (button.style) {
        FlowButtonStyle.PRIMARY -> colors.onAccent
        FlowButtonStyle.SECONDARY -> colors.text
        FlowButtonStyle.LINK -> colors.accent
    }
    Button(
        onClick = { onEffect(session.perform(button.action, state.visit)) },
        enabled = session.isEnabled(button.action, state),
        shape = shape,
        colors = ButtonDefaults.buttonColors(
            containerColor = container,
            contentColor = label,
            disabledContainerColor = if (button.style == FlowButtonStyle.LINK) container else container.copy(alpha = 0.4f),
            disabledContentColor = label.copy(alpha = 0.6f),
        ),
        border = if (button.style == FlowButtonStyle.SECONDARY) BorderStroke(1.dp, colors.border) else null,
        modifier = Modifier.fillMaxWidth().heightIn(min = if (button.style == FlowButtonStyle.LINK) 48.dp else 52.dp),
    ) {
        Text(
            text = model.text(button.textKey),
            fontSize = if (button.style == FlowButtonStyle.LINK) 15.sp else 17.sp,
            fontWeight = FontWeight.SemiBold,
            textAlign = TextAlign.Center,
        )
    }
}
