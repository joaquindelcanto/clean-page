package app.cleanpage

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Shader
import android.net.Uri
import androidx.lifecycle.ViewModelProvider
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import kotlin.math.abs

/**
 * Checks on a real Android system (the emulator in android.yml): the engine loads and cleans a made-up photo, and
 * the screen shows it. Screenshots go to the app's files folder (Android/data/app.cleanpage/files/screens/), which
 * the workflow prints into its log.
 */
@RunWith(AndroidJUnit4::class)
class CleanPageTest {
    private val corners = floatArrayOf(700f, 260f, 2330f, 330f, 2270f, 2020f, 640f, 1960f)

    /** A 3000 x 2250 "phone photo": a white page turned a little on a brown table, warm light falling off, a drawing. */
    private fun madeUpPhoto(): Bitmap {
        val bmp = Bitmap.createBitmap(3000, 2250, Bitmap.Config.ARGB_8888)
        val c = Canvas(bmp)
        c.drawColor(Color.rgb(88, 60, 40))
        val page = Path().apply {
            moveTo(corners[0], corners[1])
            for (i in 1..3) lineTo(corners[2 * i], corners[2 * i + 1])
            close()
        }
        val paper = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            shader = LinearGradient(600f, 250f, 2400f, 2050f, Color.rgb(246, 236, 210), Color.rgb(178, 164, 138), Shader.TileMode.CLAMP)
        }
        c.drawPath(page, paper)
        val ink = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeWidth = 22f; color = Color.rgb(40, 60, 150) }
        c.drawCircle(1450f, 1050f, 350f, ink)
        ink.color = Color.rgb(170, 40, 40); ink.strokeWidth = 30f
        c.drawLine(1000f, 1600f, 1900f, 1550f, ink)
        val text = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.rgb(30, 30, 30); textSize = 70f }
        c.drawText("Sam Rivera", 1200f, 1800f, text)
        return bmp
    }

    @Test
    fun engineFindsThePageAndWhitensThePaper() {
        val photo = madeUpPhoto()
        val s = PageSession.open(photo)
        assertNotNull("the engine couldn't open the photo", s)
        s!!.use { session ->
            assertTrue("no outline found", session.outlineFound)
            val err = (0 until 8).maxOf { abs(session.corners[it] - corners[it]) }
            assertTrue("outline off by $err px", err < 25f)
            val pic = session.render(PhotoSettings(keepPage = true), 1200)
            assertNotNull(pic)
            // bare paper near the top right corner (shaded before) must now be white
            val p = pic!!.getPixel(pic.width * 9 / 10, pic.height / 10)
            assertTrue("paper is ${Integer.toHexString(p)}", Color.red(p) > 245 && Color.green(p) > 245 && Color.blue(p) > 240)
            val small = session.render(PhotoSettings(), 600, instagram = true)
            assertNotNull(small)
            assertTrue("3:4 picture is ${small!!.width} x ${small.height}", abs(small.width * 4 - small.height * 3) <= 8)
        }
    }

    @Test
    fun tinyPictureIsRefused() {
        assertNull(PageSession.open(Bitmap.createBitmap(8, 8, Bitmap.Config.ARGB_8888)))
    }

    @Test
    fun screenShowsTheCleanedPicture() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val context = instrumentation.targetContext
        val file = File(context.cacheDir, "made-up-photo.jpg")
        file.outputStream().use { madeUpPhoto().compress(Bitmap.CompressFormat.JPEG, 90, it) }
        val screens = File(context.getExternalFilesDir(null), "screens").apply { mkdirs() }

        ActivityScenario.launch(MainActivity::class.java).use { scenario ->
            Thread.sleep(1500)
            shoot(screens, "1-welcome")
            var model: CleanPageModel? = null
            scenario.onActivity { model = ViewModelProvider(it)[CleanPageModel::class.java]; model!!.open(Uri.fromFile(file)) }
            var done = false
            val until = System.currentTimeMillis() + 30_000
            while (!done && System.currentTimeMillis() < until) {
                Thread.sleep(250)
                scenario.onActivity { done = model!!.cleaned != null || model!!.problem != null }
            }
            scenario.onActivity { assertNull("problem: ${model!!.problem}", model!!.problem); assertNotNull(model!!.cleaned) }
            Thread.sleep(1500)
            shoot(screens, "2-cleaned")
            scenario.onActivity { model!!.showOriginal = true }
            Thread.sleep(1000)
            shoot(screens, "3-original")
        }
    }

    private fun shoot(folder: File, name: String) {
        val shot = InstrumentationRegistry.getInstrumentation().uiAutomation.takeScreenshot() ?: return
        File(folder, "$name.jpg").outputStream().use { shot.compress(Bitmap.CompressFormat.JPEG, 80, it) }
    }
}
