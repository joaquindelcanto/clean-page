package app.cleanpage

import android.content.ContentResolver
import android.graphics.Bitmap
import android.graphics.ColorSpace
import android.graphics.ImageDecoder
import android.net.Uri
import kotlin.math.max
import kotlin.math.roundToInt

/** The C engine (Core/cleanpage_core.c) through src/main/cpp/cleanpage_jni.c. Use [PageSession] rather than these. */
object CleanPageEngine {
    init {
        System.loadLibrary("cleanpage")
    }

    external fun nativeOpen(photo: Bitmap, quad: FloatArray?): Long
    external fun nativeClose(handle: Long)
    external fun nativeQuad(handle: Long, out: FloatArray): Boolean
    external fun nativeLayout(handle: Long, keepPage: Boolean, margin: Float, sides: IntArray, out: IntArray)
    external fun nativeAutoMargins(handle: Long, out: IntArray)
    external fun nativePreviewScale(handle: Long): Double
    external fun nativeSurface(handle: Long): Int
    external fun nativeRender(
        handle: Long, x: Int, y: Int, w: Int, h: Int,
        whitening: Float, contrast: Float, vividness: Float, out: Bitmap,
    ): Boolean
}

/** Per-page adjustments, with the same defaults as PhotoSettings in Shared/Engine.swift and desktop Settings.cs. */
data class PhotoSettings(
    val keepPage: Boolean = false,   // keep the page as photographed instead of centring the artwork
    val margin: Float = 0.20f,       // fraction of the artwork's size
    val whitening: Float = 0.5f,     // 0...1
    // New pages start a little punchier, as in the other apps (owner's idea report 3f660324, Dec 30, 2026;
    // the same change for the Apple and desktop apps is on branch away/defaults).
    val contrast: Float = 1.3f,
    val vividness: Float = 1.22f,
    // "Add margin on" in Center artwork, per side. null = as the app decides (no margin where the artwork runs
    // off the page), as marginL...marginB in Shared/Engine.swift.
    val marginL: Boolean? = null,
    val marginR: Boolean? = null,
    val marginT: Boolean? = null,
    val marginB: Boolean? = null,
) {
    /** The person's choice for a side (0 left, 1 right, 2 top, 3 bottom), or null if left to the app. */
    fun marginChoice(side: Int): Boolean? = when (side) {
        0 -> marginL
        1 -> marginR
        2 -> marginT
        else -> marginB
    }

    fun withMargin(side: Int, on: Boolean): PhotoSettings = when (side) {
        0 -> copy(marginL = on)
        1 -> copy(marginR = on)
        2 -> copy(marginT = on)
        else -> copy(marginB = on)
    }

    /** For the engine: -1 = as the app decides, 0 = no margin, 1 = margin. */
    internal fun sides() = IntArray(4) { side -> marginChoice(side)?.let { if (it) 1 else 0 } ?: -1 }

    companion object {
        // Slider ranges, the same as iOS/Sources/Controls.swift
        val MARGIN = 0.02f..0.40f
        val WHITENING = 0f..1f
        val CONTRAST = 0.7f..1.6f
        val VIVIDNESS = 0.5f..2.0f
    }
}

/**
 * One open photo: the page found and straightened, and its lighting analysed (like PageSession on the Mac and
 * desktop). Rendering is quick afterwards, so a change of settings only calls [render] again.
 * Not thread-safe: use it from one thread at a time.
 */
class PageSession private constructor(private var handle: Long) : AutoCloseable {

    /** Page corners in photo pixels (top-left, top-right, bottom-right, bottom-left as x, y pairs). */
    val corners = FloatArray(8)

    /** True if a page outline was found; false if the whole photo is used as the page. */
    val outlineFound: Boolean = CleanPageEngine.nativeQuad(handle, corners)

    /** The sides the app itself gives a margin in Center artwork (left, right, top, bottom). */
    val autoMargins: BooleanArray = IntArray(4).also { CleanPageEngine.nativeAutoMargins(handle, it) }.map { it != 0 }.toBooleanArray()

    /** How much smaller the preview copy is than the page (1 if the page is small). */
    private val previewScale: Double = CleanPageEngine.nativePreviewScale(handle)

    val isClosed: Boolean get() = handle == 0L

    /** 0 = white paper, 1 = a surface kept in its own colour (a chalkboard, coloured card), 2 = a painting with no bare surface. */
    val surface: Int get() = CleanPageEngine.nativeSurface(handle)

    /** The cleaned picture, at most [maxSide] pixels on its long side (never larger than the page itself). */
    fun render(settings: PhotoSettings, maxSide: Int, instagram: Boolean = false): Bitmap? {
        check(handle != 0L) { "closed" }
        val r = IntArray(8)
        CleanPageEngine.nativeLayout(handle, settings.keepPage, settings.margin, settings.sides(), r)
        val o = if (instagram) 4 else 0
        val (x, y, w, h) = listOf(r[o], r[o + 1], r[o + 2], r[o + 3])
        if (w <= 0 || h <= 0) return null
        val k = minOf(1.0, maxSide.toDouble() / max(w, h))
        val bmp = Bitmap.createBitmap(max(1, (w * k).roundToInt()), max(1, (h * k).roundToInt()), Bitmap.Config.ARGB_8888)
        val ok = CleanPageEngine.nativeRender(handle, x, y, w, h, settings.whitening, settings.contrast, settings.vividness, bmp)
        if (!ok) {
            bmp.recycle()
            return null
        }
        return bmp
    }

    /**
     * The cleaned picture for the screen: drawn from the preview copy (at most 1600 px across the page), so it
     * comes quickly enough to follow a slider.
     */
    fun renderForScreen(settings: PhotoSettings, instagram: Boolean = false): Bitmap? {
        check(handle != 0L) { "closed" }
        val r = IntArray(8)
        CleanPageEngine.nativeLayout(handle, settings.keepPage, settings.margin, settings.sides(), r)
        val o = if (instagram) 4 else 0
        val side = max(r[o + 2], r[o + 3])
        return render(settings, max(1, (side * previewScale).toInt()), instagram)
    }

    override fun close() {
        if (handle != 0L) {
            CleanPageEngine.nativeClose(handle)
            handle = 0L
        }
    }

    companion object {
        /** Finds and straightens the page in [photo] (ARGB_8888), or uses [corners] if given. Null if it can't. */
        fun open(photo: Bitmap, corners: FloatArray? = null): PageSession? {
            require(photo.config == Bitmap.Config.ARGB_8888) { "photo must be ARGB_8888" }
            val h = CleanPageEngine.nativeOpen(photo, corners)
            return if (h == 0L) null else PageSession(h)
        }
    }
}

object Photos {
    /**
     * Opens a picture upright (ImageDecoder follows the photo's orientation), in sRGB, as ARGB_8888, at most
     * [maxSide] pixels on its long side. HEIC photos open too (Android 9 and later).
     */
    fun load(resolver: ContentResolver, uri: Uri, maxSide: Int = 4000): Bitmap {
        val source = ImageDecoder.createSource(resolver, uri)
        val bmp = ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE   // the engine reads the pixels
            decoder.setTargetColorSpace(ColorSpace.get(ColorSpace.Named.SRGB))
            val w = info.size.width
            val h = info.size.height
            val k = maxSide.toDouble() / max(w, h)
            if (k < 1) decoder.setTargetSize(max(1, (w * k).roundToInt()), max(1, (h * k).roundToInt()))
        }
        if (bmp.config == Bitmap.Config.ARGB_8888) return bmp
        val copy = bmp.copy(Bitmap.Config.ARGB_8888, false)   // e.g. a 10-bit HDR photo
        bmp.recycle()
        return copy
    }

    /** A copy at most [maxSide] pixels on its long side, for showing on screen. */
    fun shrunk(bmp: Bitmap, maxSide: Int): Bitmap {
        val k = maxSide.toDouble() / max(bmp.width, bmp.height)
        if (k >= 1) return bmp
        return Bitmap.createScaledBitmap(bmp, max(1, (bmp.width * k).roundToInt()), max(1, (bmp.height * k).roundToInt()), true)
    }
}
