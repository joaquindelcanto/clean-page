@file:OptIn(ExperimentalMaterial3Api::class)

package app.cleanpage

import android.app.Application
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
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
import androidx.compose.material3.FilledTonalButton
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
import kotlinx.coroutines.Job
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

/** What the screen shows. Kept in a ViewModel so turning the phone doesn't start over. */
class CleanPageModel(app: Application) : AndroidViewModel(app) {
    var original by mutableStateOf<Bitmap?>(null); private set
    var cleaned by mutableStateOf<Bitmap?>(null); private set
    var outlineFound by mutableStateOf(false); private set
    var busy by mutableStateOf(false); private set
    var problem by mutableStateOf<String?>(null); private set
    var showOriginal by mutableStateOf(false)

    private var session: PageSession? = null
    private var job: Job? = null

    fun open(uri: Uri) {
        job?.cancel()
        busy = true
        problem = null
        job = viewModelScope.launch {
            val result = withContext(Dispatchers.Default) {
                runCatching {
                    val photo = Photos.load(getApplication<Application>().contentResolver, uri)
                    val s = PageSession.open(photo) ?: throw CannotOpen("Clean Page couldn't read this picture.")
                    val shown = Photos.shrunk(photo, SCREEN_MAX)
                    if (shown !== photo) photo.recycle()   // the session keeps its own copy of the page
                    val picture = s.render(PhotoSettings(), SCREEN_MAX) ?: throw CannotOpen("Clean Page couldn't clean this picture.")
                    Triple(s, shown, picture)
                }
            }
            busy = false
            result.onSuccess { (s, shown, picture) ->
                session?.close()
                session = s
                original = shown
                cleaned = picture
                outlineFound = s.outlineFound
                showOriginal = false
            }.onFailure { e ->
                problem = when (e) {
                    is OutOfMemoryError -> "This picture is too big to open on this phone."
                    is CannotOpen -> e.message
                    else -> "Clean Page couldn't open this picture."
                }
            }
        }
    }

    override fun onCleared() {
        job?.cancel()
        session?.close()
        session = null
    }

    companion object {
        const val SCREEN_MAX = 2048   // pixels on the long side of what's shown on screen
    }
}

@Composable
fun CleanPageScreen(model: CleanPageModel = viewModel()) {
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) model.open(uri)
    }
    val choose = { picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }

    Scaffold(topBar = { CenterAlignedTopAppBar(title = { Text("Clean Page") }) }) { padding ->
        Column(
            Modifier
                .fillMaxSize()
                .padding(padding)
                .padding(16.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            val cleaned = model.cleaned
            val original = model.original
            if (cleaned == null || original == null) {
                Welcome(model.busy, model.problem, choose)
                return@Column
            }
            SingleChoiceSegmentedButtonRow(Modifier.widthIn(max = 360.dp).fillMaxWidth()) {
                SegmentedButton(
                    selected = !model.showOriginal,
                    onClick = { model.showOriginal = false },
                    shape = SegmentedButtonDefaults.itemShape(0, 2),
                ) { Text("Cleaned") }
                SegmentedButton(
                    selected = model.showOriginal,
                    onClick = { model.showOriginal = true },
                    shape = SegmentedButtonDefaults.itemShape(1, 2),
                ) { Text("Original") }
            }
            Spacer(Modifier.height(12.dp))
            Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                val shown = if (model.showOriginal) original else cleaned
                Image(
                    bitmap = shown.asImageBitmap(),
                    contentDescription = if (model.showOriginal) "The photo as taken" else "The cleaned picture",
                    modifier = Modifier.fillMaxSize(),
                    contentScale = ContentScale.Fit,
                )
                if (model.busy) CircularProgressIndicator()
            }
            Spacer(Modifier.height(8.dp))
            Text(
                when {
                    model.problem != null -> model.problem!!
                    model.outlineFound -> "Page found and straightened."
                    else -> "No page outline found, so the whole photo was used."
                },
                style = MaterialTheme.typography.bodyMedium,
                textAlign = TextAlign.Center,
            )
            Spacer(Modifier.height(12.dp))
            FilledTonalButton(onClick = choose, enabled = !model.busy) { Text("Choose Another Photo") }
        }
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
                "without changing the colours of the drawing. Everything stays on your phone.",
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
