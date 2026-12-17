package com.monaryo.internal

import android.content.Context
import android.graphics.Matrix
import android.graphics.SurfaceTexture
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.MediaPlayer
import android.net.ConnectivityManager
import android.provider.Settings
import android.view.Surface
import android.view.TextureView
import android.view.View
import android.view.accessibility.AccessibilityManager
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.monaryo.ImageFit
import com.monaryo.PaywallColors
import com.monaryo.PaywallComponent
import kotlinx.coroutines.delay
import java.io.IOException

/** Kullanıcı sistemde animasyonları kapattıysa içerik kendiliğinden hareket etmez. */
private fun Context.prefersReducedMotion(): Boolean =
    Settings.Global.getFloat(contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f

private fun Context.isTouchExplorationOn(): Boolean =
    (getSystemService(Context.ACCESSIBILITY_SERVICE) as? AccessibilityManager)?.isTouchExplorationEnabled == true

/**
 * Veri Tasarrufu açık mı. Sorgu ACCESS_NETWORK_STATE ister; SDK bu izni bildirmez, uygulamada (ör. Play Billing'in
 * bildirimiyle) yoksa tasarruf bilinmediğinden kapalı sayılır.
 */
private fun Context.isDataSaverOn(): Boolean = try {
    val manager = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
    manager?.restrictBackgroundStatus == ConnectivityManager.RESTRICT_BACKGROUND_STATUS_ENABLED
} catch (e: SecurityException) {
    AndroidLogger.debug("Veri Tasarrufu durumu okunamadı: ${e.message}")
    false
}

/**
 * Video: sessizse kendiliğinden başlar; sesli video, kapatılmış animasyonlar ve Veri Tasarrufu kullanıcının başlatmasını
 * bekler ve dosya o ana dek indirilmez. Dokunmak duraklatır ve sürdürür; oynatılamayan videonun kapağı kalır.
 */
@Composable
internal fun PaywallVideo(
    component: PaywallComponent.Video,
    description: String?,
    strings: PaywallSdkStrings,
    shape: Shape,
    colors: PaywallColors,
) {
    val context = LocalContext.current
    val player = remember(component) { PaywallVideoPlayer(context.applicationContext, component) }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    DisposableEffect(player, lifecycle) {
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_RESUME -> player.setActive(true)
                // Ödeme sayfası gibi öne gelen pencerelerin altında da oynatılmaz.
                Lifecycle.Event.ON_PAUSE -> player.setActive(false)
                Lifecycle.Event.ON_STOP -> player.release()
                else -> Unit
            }
        }
        lifecycle.addObserver(observer)
        if (component.muted && !context.prefersReducedMotion() && !context.isDataSaverOn()) player.play()
        onDispose {
            lifecycle.removeObserver(observer)
            player.dispose()
        }
    }
    val action = if (player.isPlaying) strings.pauseVideo else strings.playVideo
    val interaction = if (player.failed) {
        Modifier
    } else {
        Modifier
            .clickable(onClickLabel = action, role = Role.Button) { if (player.isPlaying) player.pause() else player.play() }
            .semantics { contentDescription = description ?: action }
    }
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier
            .fillMaxWidth()
            .aspectRatio(component.aspectRatio)
            .clip(shape)
            .background(colors.surface)
            .then(interaction),
    ) {
        if (!player.failed) {
            AndroidView(factory = { TextureView(it).also(player::attach) }, modifier = Modifier.matchParentSize())
        }
        if (!player.hasFrame) {
            PaywallImage(
                url = component.posterUrl,
                aspectRatio = component.aspectRatio,
                fit = component.fit,
                contentDescription = description.takeIf { player.failed },
                shape = shape,
                placeholderColor = colors.surface,
            )
        }
        if (!player.failed && !player.isPlaying) {
            Canvas(modifier = Modifier.size(56.dp).clip(CircleShape).background(colors.accent)) {
                val triangle = Path().apply {
                    moveTo(size.width * 0.4f, size.height * 0.3f)
                    lineTo(size.width * 0.72f, size.height * 0.5f)
                    lineTo(size.width * 0.4f, size.height * 0.7f)
                    close()
                }
                drawPath(triangle, colors.onAccent)
            }
        }
    }
}

/**
 * Tek videonun oynatıcısı; ek kitaplık gerektirmemek için sistemin [MediaPlayer]'ını kullanır. Yalnız ana iş parçacığında
 * çağrılır (geri çağrılar da oluşturulduğu iş parçacığına gelir).
 */
private class PaywallVideoPlayer(
    private val context: Context,
    private val component: PaywallComponent.Video,
) : TextureView.SurfaceTextureListener {
    /** Oynatma istendi mi; yüklenirken ve ekran arkadayken de `true` kalır. */
    var isPlaying by mutableStateOf(false)
        private set

    /** İlk kare çizildi; o ana dek kapak görünür. */
    var hasFrame by mutableStateOf(false)
        private set
    var failed by mutableStateOf(false)
        private set

    private var view: TextureView? = null
    private var surface: Surface? = null
    private var player: MediaPlayer? = null
    private var prepared = false
    private var active = false
    private var completed = false
    private var position = 0
    private val audio = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
    private val focusListener = AudioManager.OnAudioFocusChangeListener { change -> if (change < 0) pause() }

    fun attach(view: TextureView) {
        this.view = view
        // Sığdırılan videonun kenarlarında zemin görünür.
        view.isOpaque = false
        view.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        view.surfaceTextureListener = this
    }

    fun play() {
        isPlaying = true
        update()
    }

    fun pause() {
        isPlaying = false
        update()
    }

    fun setActive(active: Boolean) {
        this.active = active
        update()
    }

    /** Çözücüyü bırakır; oynatma sürüyorsa ekran geri gelince kaldığı yerden yeniden açılır. */
    fun release() {
        val current = player ?: return
        if (prepared) position = if (completed) 0 else current.currentPosition
        current.release()
        player = null
        prepared = false
        hasFrame = false
        abandonFocus()
    }

    fun dispose() {
        isPlaying = false
        release()
        view?.surfaceTextureListener = null
        view = null
        surface?.release()
        surface = null
    }

    private fun update() {
        val current = player
        val target = surface
        if (!isPlaying || !active || target == null) {
            if (current != null && prepared && current.isPlaying) current.pause()
            abandonFocus()
            return
        }
        when {
            failed -> Unit
            current == null -> open(target)
            prepared && !current.isPlaying -> if (requestFocus()) {
                completed = false
                current.start()
            } else {
                isPlaying = false
            }
        }
    }

    private fun open(target: Surface) {
        val created = MediaPlayer()
        player = created
        created.setOnPreparedListener {
            prepared = true
            if (position > 0) it.seekTo(position)
            update()
        }
        created.setOnVideoSizeChangedListener { _, width, height -> applyFit(width, height) }
        created.setOnCompletionListener {
            completed = true
            isPlaying = false
            abandonFocus()
        }
        created.setOnErrorListener { _, what, extra ->
            fail("$what/$extra", null)
            true
        }
        try {
            created.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE)
                    .build(),
            )
            if (component.muted) created.setVolume(0f, 0f)
            created.isLooping = component.loop
            created.setSurface(target)
            created.setDataSource(component.url)
            created.prepareAsync()
        } catch (e: IOException) {
            fail("açılamadı", e)
        } catch (e: IllegalStateException) {
            fail("açılamadı", e)
        }
    }

    private fun fail(reason: String, error: Exception?) {
        AndroidLogger.warn("Paywall videosu oynatılamadı ($reason); kapak görseli gösteriliyor.", error)
        prepared = false
        release()
        isPlaying = false
        failed = true
    }

    // Sessiz video başka uygulamaların sesini kesmez.
    @Suppress("DEPRECATION") // AudioFocusRequest API 26 ister; minSdk 24.
    private fun requestFocus(): Boolean = component.muted || audio == null ||
        audio.requestAudioFocus(focusListener, AudioManager.STREAM_MUSIC, AudioManager.AUDIOFOCUS_GAIN_TRANSIENT) ==
        AudioManager.AUDIOFOCUS_REQUEST_GRANTED

    @Suppress("DEPRECATION")
    private fun abandonFocus() {
        if (!component.muted) audio?.abandonAudioFocus(focusListener)
    }

    /** TextureView videoyu görünüme gerer; oran `cover` ya da `contain` kuralıyla geri verilir. */
    private fun applyFit(videoWidth: Int, videoHeight: Int) {
        val view = view ?: return
        if (videoWidth == 0 || videoHeight == 0 || view.width == 0 || view.height == 0) return
        val scaleX = view.width.toFloat() / videoWidth
        val scaleY = view.height.toFloat() / videoHeight
        val scale = if (component.fit == ImageFit.CONTAIN) minOf(scaleX, scaleY) else maxOf(scaleX, scaleY)
        view.setTransform(Matrix().apply { setScale(scale / scaleX, scale / scaleY, view.width / 2f, view.height / 2f) })
    }

    override fun onSurfaceTextureAvailable(texture: SurfaceTexture, width: Int, height: Int) {
        val created = Surface(texture)
        surface = created
        player?.setSurface(created)
        update()
    }

    override fun onSurfaceTextureSizeChanged(texture: SurfaceTexture, width: Int, height: Int) {
        player?.let { applyFit(it.videoWidth, it.videoHeight) }
    }

    override fun onSurfaceTextureDestroyed(texture: SurfaceTexture): Boolean {
        val old = surface
        surface = null
        update()
        player?.setSurface(null)
        old?.release()
        return true
    }

    override fun onSurfaceTextureUpdated(texture: SurfaceTexture) {
        if (prepared) hasFrame = true
    }
}

/** Karusel sayfasının doldurulmuş metinleri. */
internal class CarouselPage(val url: String?, val description: String?, val title: String?, val text: String?)

/** Kaydırılan sayfalar; kullanıcı dokununca, animasyonlar kapalıyken ve TalkBack açıkken kendiliğinden ilerlemez. */
@Composable
internal fun PaywallCarousel(component: PaywallComponent.Carousel, pages: List<CarouselPage>, shape: Shape, colors: PaywallColors) {
    val context = LocalContext.current
    val state = rememberPagerState { pages.size }
    var touched by remember { mutableStateOf(false) }
    val seconds = component.autoAdvanceSeconds
    if (seconds != null && !touched) {
        LaunchedEffect(state, seconds) {
            while (true) {
                delay(seconds * 1000L)
                if (!context.prefersReducedMotion() && !context.isTouchExplorationOn()) {
                    state.animateScrollToPage((state.currentPage + 1) % pages.size)
                }
            }
        }
    }
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(10.dp),
        modifier = Modifier
            .fillMaxWidth()
            .pointerInput(Unit) {
                awaitEachGesture {
                    awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                    touched = true
                }
            },
    ) {
        HorizontalPager(
            state = state,
            pageSpacing = 16.dp,
            // Bütün sayfalar ölçülür; yükseklik sayfa değişince oynamaz.
            beyondViewportPageCount = pages.size,
            modifier = Modifier.fillMaxWidth(),
        ) { index ->
            val page = pages[index]
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(6.dp),
                modifier = Modifier.fillMaxWidth(),
            ) {
                page.url?.let { PaywallImage(it, component.aspectRatio, component.fit, page.description, shape, colors.surface) }
                page.title?.let {
                    Text(it, color = colors.text, fontSize = 18.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
                }
                page.text?.let {
                    Text(it, color = colors.secondaryText, fontSize = 15.sp, lineHeight = 21.sp, textAlign = TextAlign.Center)
                }
            }
        }
        Row(
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            modifier = Modifier.clearAndSetSemantics { contentDescription = "${state.currentPage + 1} / ${pages.size}" },
        ) {
            repeat(pages.size) { index ->
                val color = if (index == state.currentPage) colors.accent else colors.secondaryText.copy(alpha = 0.4f)
                Box(Modifier.size(8.dp).background(color, CircleShape))
            }
        }
    }
}
