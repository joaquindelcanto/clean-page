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
    external fun nativeLayout(handle: Long, keepPage: Boolean, margin: Float, out: IntArray)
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
)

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

    /** 0 = white paper, 1 = a surface kept in its own colour (a chalkboard, coloured card), 2 = a painting with no bare surface. */
    val surface: Int get() = CleanPageEngine.nativeSurface(handle)

    /** The cleaned picture, at most [maxSide] pixels on its long side (never larger than the page itself). */
    fun render(settings: PhotoSettings, maxSide: Int, instagram: Boolean = false): Bitmap? {
        check(handle != 0L) { "closed" }
        val r = IntArray(8)
        CleanPageEngine.nativeLayout(handle, settings.keepPage, settings.margin, r)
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
