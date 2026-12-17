package com.monaryo.internal

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.LruCache
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.monaryo.FeatureIcon
import com.monaryo.ImageFit
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.sin

/**
 * Paywall ve akış görselleri için küçük, bağımlılıksız yükleyici: https üzerinden indirir, ekran genişliğine göre
 * örnekleyerek çözer ve bellekte önbelleğe alır. Hata durumunda yer tutucu yüzey gösterilir.
 */
internal object PaywallImageLoader {
    private const val MAX_DIMENSION = 1440
    private const val CACHE_BYTES = 8 * 1024 * 1024
    private const val TIMEOUT_MILLIS = 15_000

    private val cache = object : LruCache<String, Bitmap>(CACHE_BYTES) {
        override fun sizeOf(key: String, value: Bitmap): Int = value.byteCount
    }

    suspend fun load(url: String): Bitmap? {
        cache.get(url)?.let { return it }
        if (!url.startsWith("https://")) return null
        return withContext(Dispatchers.IO) {
            try {
                val bytes = download(url) ?: return@withContext null
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
                var sample = 1
                while (bounds.outWidth / (sample * 2) >= MAX_DIMENSION || bounds.outHeight / (sample * 2) >= MAX_DIMENSION) {
                    sample *= 2
                }
                val options = BitmapFactory.Options().apply { inSampleSize = sample }
                BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options)?.also { cache.put(url, it) }
            } catch (e: IOException) {
                AndroidLogger.warn("Paywall görseli indirilemedi.", e)
                null
            }
        }
    }

    private fun download(url: String): ByteArray? {
        val connection = URL(url).openConnection() as HttpURLConnection
        return try {
            connection.connectTimeout = TIMEOUT_MILLIS
            connection.readTimeout = TIMEOUT_MILLIS
            connection.instanceFollowRedirects = true
            if (connection.responseCode !in 200..299) null else connection.inputStream.use { it.readBytes() }
        } finally {
            connection.disconnect()
        }
    }
}

@Composable
internal fun PaywallImage(
    url: String,
    aspectRatio: Float,
    fit: ImageFit,
    contentDescription: String?,
    shape: Shape,
    placeholderColor: Color,
    /** `true` ise yüklenemeyen görsel yer kaplamaz (karşılama akışları). */
    hideOnFailure: Boolean = false,
) {
    var bitmap by remember(url) { mutableStateOf<ImageBitmap?>(null) }
    var failed by remember(url) { mutableStateOf(false) }
    LaunchedEffect(url) {
        bitmap = PaywallImageLoader.load(url)?.asImageBitmap()
        failed = bitmap == null
    }
    if (hideOnFailure && failed) return
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .aspectRatio(aspectRatio)
            .clip(shape)
            .background(placeholderColor),
    ) {
        bitmap?.let {
            // altKey yoksa contentDescription null olur; görsel dekoratif sayılır ve ekran okuyucu atlar.
            Image(
                bitmap = it,
                contentDescription = contentDescription,
                contentScale = if (fit == ImageFit.CONTAIN) ContentScale.Fit else ContentScale.Crop,
                modifier = Modifier.matchParentSize(),
            )
        }
    }
}

/** Özellik simgesi; ek simge kitaplığı gerektirmemek için basit vektör çizimlerle üretilir (dekoratif). */
@Composable
internal fun FeatureIconGlyph(icon: FeatureIcon, color: Color, size: Dp = 24.dp) {
    Canvas(modifier = Modifier.size(size)) { drawFeatureIcon(icon, color) }
}

/** Kapatma düğmesinin "×" çizimi; erişilebilirlik etiketi düğmenin kendisindedir. */
@Composable
internal fun CloseGlyph(color: Color) {
    Canvas(modifier = Modifier.size(18.dp)) {
        val stroke = size.minDimension * 0.12f
        drawLine(color, Offset(0f, 0f), Offset(size.width, size.height), stroke, StrokeCap.Round)
        drawLine(color, Offset(size.width, 0f), Offset(0f, size.height), stroke, StrokeCap.Round)
    }
}

/** Geri düğmesinin oku; sağdan sola düzende yansır. */
@Composable
internal fun BackGlyph(color: Color) {
    Canvas(modifier = Modifier.size(18.dp)) {
        val stroke = size.minDimension * 0.12f
        val rtl = layoutDirection == LayoutDirection.Rtl
        fun p(x: Float, y: Float) = Offset((if (rtl) 1f - x else x) * size.width, y * size.height)
        drawLine(color, p(0.68f, 0f), p(0.24f, 0.5f), stroke, StrokeCap.Round)
        drawLine(color, p(0.24f, 0.5f), p(0.68f, 1f), stroke, StrokeCap.Round)
    }
}

private fun DrawScope.drawFeatureIcon(icon: FeatureIcon, color: Color) {
    val s = size.minDimension
    val stroke = Stroke(width = s * 0.1f, cap = StrokeCap.Round, join = StrokeJoin.Round)
    fun p(x: Float, y: Float) = Offset(x * s, y * s)
    when (icon) {
        FeatureIcon.CHECK -> drawPath(
            Path().apply { moveTo(0.18f * s, 0.52f * s); lineTo(0.42f * s, 0.75f * s); lineTo(0.84f * s, 0.28f * s) },
            color,
            style = stroke,
        )
        FeatureIcon.STAR -> drawPath(starPath(s, points = 5, inner = 0.42f), color)
        FeatureIcon.SPARKLE -> drawPath(starPath(s, points = 4, inner = 0.3f), color)
        FeatureIcon.LOCK -> {
            drawRoundRect(color, topLeft = p(0.2f, 0.45f), size = Size(0.6f * s, 0.45f * s), cornerRadius = CornerRadius(0.08f * s))
            drawArc(color, 180f, 180f, false, topLeft = p(0.32f, 0.15f), size = Size(0.36f * s, 0.6f * s), style = stroke)
        }
        FeatureIcon.BOLT -> drawPath(
            Path().apply {
                moveTo(0.58f * s, 0.05f * s); lineTo(0.2f * s, 0.56f * s); lineTo(0.48f * s, 0.56f * s)
                lineTo(0.4f * s, 0.95f * s); lineTo(0.8f * s, 0.42f * s); lineTo(0.52f * s, 0.42f * s); close()
            },
            color,
        )
        FeatureIcon.HEART -> drawPath(
            Path().apply {
                moveTo(0.5f * s, 0.88f * s)
                cubicTo(0.05f * s, 0.58f * s, 0.05f * s, 0.15f * s, 0.32f * s, 0.15f * s)
                cubicTo(0.42f * s, 0.15f * s, 0.48f * s, 0.22f * s, 0.5f * s, 0.3f * s)
                cubicTo(0.52f * s, 0.22f * s, 0.58f * s, 0.15f * s, 0.68f * s, 0.15f * s)
                cubicTo(0.95f * s, 0.15f * s, 0.95f * s, 0.58f * s, 0.5f * s, 0.88f * s)
                close()
            },
            color,
        )
        FeatureIcon.GIFT -> {
            drawRect(color, topLeft = p(0.15f, 0.42f), size = Size(0.7f * s, 0.48f * s), style = stroke)
            drawRect(color, topLeft = p(0.1f, 0.28f), size = Size(0.8f * s, 0.14f * s))
            drawLine(color, p(0.5f, 0.28f), p(0.5f, 0.9f), s * 0.1f)
            drawCircle(color, radius = 0.09f * s, center = p(0.38f, 0.18f), style = stroke)
            drawCircle(color, radius = 0.09f * s, center = p(0.62f, 0.18f), style = stroke)
        }
        FeatureIcon.SHIELD -> drawPath(
            Path().apply {
                moveTo(0.5f * s, 0.06f * s); lineTo(0.86f * s, 0.2f * s); lineTo(0.86f * s, 0.48f * s)
                cubicTo(0.86f * s, 0.72f * s, 0.68f * s, 0.88f * s, 0.5f * s, 0.95f * s)
                cubicTo(0.32f * s, 0.88f * s, 0.14f * s, 0.72f * s, 0.14f * s, 0.48f * s)
                lineTo(0.14f * s, 0.2f * s); close()
            },
            color,
        )
        FeatureIcon.CLOUD -> {
            drawCircle(color, radius = 0.17f * s, center = p(0.32f, 0.58f))
            drawCircle(color, radius = 0.24f * s, center = p(0.52f, 0.46f))
            drawCircle(color, radius = 0.16f * s, center = p(0.72f, 0.6f))
            drawRect(color, topLeft = p(0.32f, 0.58f), size = Size(0.4f * s, 0.18f * s))
        }
        FeatureIcon.INFINITY -> drawPath(
            Path().apply {
                moveTo(0.5f * s, 0.5f * s)
                cubicTo(0.35f * s, 0.25f * s, 0.06f * s, 0.3f * s, 0.06f * s, 0.5f * s)
                cubicTo(0.06f * s, 0.7f * s, 0.35f * s, 0.75f * s, 0.5f * s, 0.5f * s)
                cubicTo(0.65f * s, 0.25f * s, 0.94f * s, 0.3f * s, 0.94f * s, 0.5f * s)
                cubicTo(0.94f * s, 0.7f * s, 0.65f * s, 0.75f * s, 0.5f * s, 0.5f * s)
            },
            color,
            style = stroke,
        )
    }
}

/** Merkezli yıldız; [inner] iç yarıçapın dış yarıçapa oranıdır. */
private fun starPath(s: Float, points: Int, inner: Float): Path {
    val center = s / 2f
    val outer = min(center, center) * 0.95f
    val path = Path()
    for (i in 0 until points * 2) {
        val radius = if (i % 2 == 0) outer else outer * inner
        val angle = -PI / 2 + i * PI / points
        val x = center + (radius * cos(angle)).toFloat()
        val y = center + (radius * sin(angle)).toFloat()
        if (i == 0) path.moveTo(x, y) else path.lineTo(x, y)
    }
    path.close()
    return path
}
