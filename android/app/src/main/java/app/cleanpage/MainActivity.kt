@file:OptIn(ExperimentalMaterial3Api::class)

package app.cleanpage

import android.app.Application
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Slider
import androidx.compose.material3.Surface
import androidx.compose.material3.TextButton
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.Button
import androidx.compose.material3.CenterAlignedTopAppBar
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent { CleanPageTheme { CleanPageScreen() } }
    }
}

private class CannotOpen(message: String) : Exception(message)

/** What the picture area shows: the cleaned picture, its 3:4 Instagram version, or the photo as taken. */
enum class PictureView(val label: String) { Cleaned("Cleaned"), Instagram("3:4"), Original("Original") }

/** The tool panel open under the picture (one at a time, as on the iPhone). */
enum class Tool(val label: String) { Framing("Framing"), Color("Color") }

/** What the screen shows. Kept in a ViewModel so turning the phone doesn't start over. */
class CleanPageModel(app: Application) : AndroidViewModel(app) {
    var original by mutableStateOf<Bitmap?>(null); private set
    /** The cleaned picture (or its 3:4 version while that view is chosen), rendered with [settings]. */
    var cleaned by mutableStateOf<Bitmap?>(null); private set
    var outlineFound by mutableStateOf(false); private set
    var busy by mutableStateOf(false); private set
    var problem by mutableStateOf<String?>(null); private set
    var settings by mutableStateOf(PhotoSettings()); private set
    var view by mutableStateOf(PictureView.Cleaned); private set
    var tool by mutableStateOf<Tool?>(null)
    /** The sides the app itself gives a margin (left, right, top, bottom). */
    private var autoMargins by mutableStateOf(listOf(true, true, true, true))

    private var session: PageSession? = null
    private var opening = 0
    private var rendering = false
    private var renderAgain = false

    // Everything that touches a PageSession runs here, one thing at a time (a session is not thread-safe, and
    // one must not be closed while it renders).
    @OptIn(ExperimentalCoroutinesApi::class)
    private val work = Dispatchers.Default.limitedParallelism(1)

    fun open(uri: Uri) {
        val token = ++opening
        busy = true
        problem = null
        viewModelScope.launch {
            val fresh = PhotoSettings()   // a new page starts with the usual settings
            val result = withContext(work) {
                runCatching {
                    val photo = Photos.load(getApplication<Application>().contentResolver, uri)
                    val s = PageSession.open(photo) ?: throw CannotOpen("Clean Page couldn't read this picture.")
                    val shown = Photos.shrunk(photo, SCREEN_MAX)
                    if (shown !== photo) photo.recycle()   // the session keeps its own copy of the page
                    val picture = s.renderForScreen(fresh)
                    if (picture == null) {
                        s.close()
                        throw CannotOpen("Clean Page couldn't clean this picture.")
                    }
                    Triple(s, shown, picture)
                }
            }
            if (token != opening) {   // another photo was chosen meanwhile
                result.onSuccess { (s, _, _) -> launch(work) { s.close() } }
                return@launch
            }
            busy = false
            result.onSuccess { (s, shown, picture) ->
                session?.let { old -> launch(work) { old.close() } }
                session = s
                original = shown
                cleaned = picture
                outlineFound = s.outlineFound
                autoMargins = s.autoMargins.toList()
                settings = fresh
                view = PictureView.Cleaned
            }.onFailure { e ->
                problem = when (e) {
                    is OutOfMemoryError -> "This picture is too big to open on this phone."
                    is CannotOpen -> e.message
                    else -> "Clean Page couldn't open this picture."
                }
            }
        }
    }

    fun show(v: PictureView) {
        if (v == view) return
        view = v
        if (v != PictureView.Original) refresh()
    }

    /** Changes the settings and draws the picture again. */
    fun update(change: (PhotoSettings) -> PhotoSettings) {
        val next = change(settings)
        if (next == settings) return
        settings = next
        refresh()
    }

    /** Reset Adjustments: back to the settings a new page starts with. */
    fun reset() = update { PhotoSettings() }

    /** Whether a side gets a margin: the person's choice, else the app's. */
    fun marginOn(side: Int): Boolean = settings.marginChoice(side) ?: autoMargins[side]

    fun setMargin(side: Int, on: Boolean) = update { it.withMargin(side, on) }

    /**
     * Draws the picture with the current settings. While one is being drawn, further changes (a slider moving)
     * only ask for one more, with whatever the settings are by then, so the picture keeps up without a queue.
     */
    private fun refresh() {
        if (session == null) return
        if (rendering) {
            renderAgain = true
            return
        }
        rendering = true
        viewModelScope.launch {
            try {
                do {
                    renderAgain = false
                    val s = session ?: break
                    val wanted = settings
                    val instagram = view == PictureView.Instagram
                    if (view == PictureView.Original) break
                    val picture = withContext(work) {
                        if (s.isClosed) null else runCatching { s.renderForScreen(wanted, instagram) }.getOrNull()
                    }
                    if (picture != null && s === session) cleaned = picture
                } while (renderAgain)
            } finally {
                rendering = false
            }
        }
    }

    override fun onCleared() {
        val s = session ?: return
        session = null
        CoroutineScope(work).launch { s.close() }
    }

    companion object {
        const val SCREEN_MAX = 2048   // pixels on the long side of the photo as shown on screen
    }
}

@Composable
fun CleanPageScreen(model: CleanPageModel = viewModel()) {
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) model.open(uri)
    }
    val choose = { picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }

    Scaffold(
        topBar = {
            CenterAlignedTopAppBar(
                title = { Text("Clean Page") },
                actions = {
                    if (model.cleaned != null) {
                        TextButton(onClick = choose, enabled = !model.busy) { Text("Other Photo") }
                    }
                },
            )
        },
    ) { padding ->
        Column(
            Modifier
                .fillMaxSize()
                .padding(padding)
                .padding(horizontal = 16.dp, vertical = 8.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            val cleaned = model.cleaned
            val original = model.original
            if (cleaned == null || original == null) {
                Welcome(model.busy, model.problem, choose)
                return@Column
            }
            val views = PictureView.entries
            SingleChoiceSegmentedButtonRow(Modifier.widthIn(max = 420.dp).fillMaxWidth()) {
                views.forEachIndexed { i, v ->
                    SegmentedButton(
                        selected = model.view == v,
                        onClick = { model.show(v) },
                        shape = SegmentedButtonDefaults.itemShape(i, views.size),
                    ) { Text(v.label, maxLines = 1) }
                }
            }
            Spacer(Modifier.height(12.dp))
            Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                val showOriginal = model.view == PictureView.Original
                Image(
                    bitmap = (if (showOriginal) original else cleaned).asImageBitmap(),
                    contentDescription = when (model.view) {
                        PictureView.Original -> "The photo as taken"
                        PictureView.Instagram -> "The cleaned picture in 3:4"
                        PictureView.Cleaned -> "The cleaned picture"
                    },
                    modifier = Modifier.fillMaxSize(),
                    contentScale = ContentScale.Fit,
                )
                if (model.busy) CircularProgressIndicator()
            }
            Spacer(Modifier.height(8.dp))
            val tool = model.tool
            if (tool == null || model.problem != null) {
                Text(
                    when {
                        model.problem != null -> model.problem!!
                        model.outlineFound -> "Page found and straightened."
                        else -> "No page outline found, so the whole photo was used."
                    },
                    style = MaterialTheme.typography.bodyMedium,
                    textAlign = TextAlign.Center,
                )
                Spacer(Modifier.height(8.dp))
            }
            if (tool != null) {
                Surface(
                    shape = RoundedCornerShape(16.dp),
                    tonalElevation = 2.dp,
                    modifier = Modifier.widthIn(max = 480.dp).fillMaxWidth(),
                ) {
                    Box(Modifier.padding(horizontal = 14.dp, vertical = 10.dp)) {
                        when (tool) {
                            Tool.Framing -> FramingControls(model)
                            Tool.Color -> ColorControls(model)
                        }
                    }
                }
                Spacer(Modifier.height(8.dp))
            }
            Row(
                Modifier.widthIn(max = 480.dp).fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Tool.entries.forEach { t ->
                    FilterChip(
                        selected = tool == t,
                        onClick = { model.tool = if (tool == t) null else t },
                        label = { Text(t.label) },
                    )
                }
                Spacer(Modifier.weight(1f))
                TextButton(onClick = { model.reset() }, enabled = model.settings != PhotoSettings()) { Text("Reset") }
            }
        }
    }
}

/** Center artwork / Keep page, the margin, and which sides get one (iOS/Sources/Controls.swift, FramingControls). */
@Composable
private fun FramingControls(model: CleanPageModel) {
    val s = model.settings
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
            listOf("Center artwork" to false, "Keep page" to true).forEachIndexed { i, (title, keep) ->
                SegmentedButton(
                    selected = s.keepPage == keep,
                    onClick = { model.update { it.copy(keepPage = keep) } },
                    shape = SegmentedButtonDefaults.itemShape(i, 2),
                ) { Text(title, maxLines = 1) }
            }
        }
        Text(
            if (s.keepPage) "Keeps the whole page, including its empty space." else "Centers the artwork inside an even margin.",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center,
            modifier = Modifier.fillMaxWidth(),
        )
        SliderRow("Margin", s.margin, PhotoSettings.MARGIN, enabled = !s.keepPage) { v -> model.update { it.copy(margin = v) } }
        Text(
            "Add margin on",
            style = MaterialTheme.typography.labelMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            listOf("Left", "Right", "Top", "Bottom").forEachIndexed { side, title ->
                val on = model.marginOn(side)
                FilterChip(
                    selected = on,
                    onClick = { model.setMargin(side, !on) },
                    enabled = !s.keepPage,
                    label = { Text(title, maxLines = 1, textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth()) },
                    modifier = Modifier
                        .weight(1f)
                        .semantics { stateDescription = if (on) "on" else "off" },
                )
            }
        }
    }
}

/** Paper whitening, Contrast, Vividness (iOS/Sources/Controls.swift, ColorControls). */
@Composable
private fun ColorControls(model: CleanPageModel) {
    val s = model.settings
    Column {
        SliderRow("Paper whitening", s.whitening, PhotoSettings.WHITENING) { v -> model.update { it.copy(whitening = v) } }
        SliderRow("Contrast", s.contrast, PhotoSettings.CONTRAST) { v -> model.update { it.copy(contrast = v) } }
        SliderRow("Vividness", s.vividness, PhotoSettings.VIVIDNESS) { v -> model.update { it.copy(vividness = v) } }
    }
}

@Composable
private fun SliderRow(
    title: String,
    value: Float,
    range: ClosedFloatingPointRange<Float>,
    enabled: Boolean = true,
    onChange: (Float) -> Unit,
) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(
            title,
            style = MaterialTheme.typography.bodyMedium,
            color = if (enabled) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurface.copy(alpha = 0.38f),
            modifier = Modifier.width(120.dp),
        )
        Slider(
            value = value,
            onValueChange = onChange,
            valueRange = range,
            enabled = enabled,
            modifier = Modifier
                .weight(1f)
                .semantics { contentDescription = title },
        )
    }
}

@Composable
private fun Welcome(busy: Boolean, error: String?, choose: () -> Unit) {
    Column(
        Modifier.widthIn(max = 420.dp).fillMaxHeight(),
        verticalArrangement = Arrangement.Center,
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text("Clean up a photo of a drawing", style = MaterialTheme.typography.headlineSmall, textAlign = TextAlign.Center)
        Spacer(Modifier.height(12.dp))
        Text(
            "Choose a photo. Clean Page finds the page, straightens it, and makes the paper white " +
                "without changing the colors of the drawing. Everything stays on your phone.",
            style = MaterialTheme.typography.bodyLarge,
            textAlign = TextAlign.Center,
        )
        Spacer(Modifier.height(24.dp))
        if (busy) {
            CircularProgressIndicator()
        } else {
            Button(onClick = choose) { Text("Choose a Photo") }
        }
        if (error != null) {
            Spacer(Modifier.height(16.dp))
            Text(error, color = MaterialTheme.colorScheme.error, textAlign = TextAlign.Center)
        }
    }
}

@Composable
fun CleanPageTheme(content: @Composable () -> Unit) {
    val dark = isSystemInDarkTheme()
    val context = LocalContext.current
    val colors = when {
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.S -> if (dark) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context)
        dark -> darkColorScheme()
        else -> lightColorScheme()
    }
    MaterialTheme(colorScheme = colors, content = content)
}
