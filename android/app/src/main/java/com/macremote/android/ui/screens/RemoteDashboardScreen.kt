package com.macremote.android.ui.screens

import android.content.res.Configuration
import android.graphics.Bitmap
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.macremote.android.model.*
import com.macremote.android.network.ConnectionState
import com.macremote.android.viewmodel.RemoteViewModel

private enum class DashboardSheet {
    NONE, KEYBOARD, APPS, SYSTEM, FILES, WINDOWS
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun RemoteDashboardScreen(
    viewModel: RemoteViewModel,
    connectionState: ConnectionState,
    macName: String,
    screenBitmap: Bitmap?
) {
    val isLandscape = LocalConfiguration.current.orientation == Configuration.ORIENTATION_LANDSCAPE
    var activeSheet by remember { mutableStateOf(DashboardSheet.NONE) }
    var touchpadMode by remember { mutableStateOf(true) }

    val windows by viewModel.windows.collectAsState()
    val runningApps by viewModel.runningApps.collectAsState()
    val systemStats by viewModel.systemStats.collectAsState()
    val currentPath by viewModel.currentPath.collectAsState()
    val files by viewModel.files.collectAsState()
    val transferProgress by viewModel.transferProgress.collectAsState()

    LaunchedEffect(connectionState, screenBitmap) {
        if (connectionState == ConnectionState.CONNECTED && screenBitmap == null) {
            while (viewModel.screenBitmap.value == null && viewModel.connectionState.value == ConnectionState.CONNECTED) {
                kotlinx.coroutines.delay(2500)
                if (viewModel.screenBitmap.value == null) {
                    viewModel.startStream()
                }
            }
        }
    }

    val filePicker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) {
            viewModel.uploadFile(uri, currentPath)
        }
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Box(
                            modifier = Modifier
                                .size(9.dp)
                                .clip(RoundedCornerShape(50))
                                .background(
                                    when (connectionState) {
                                        ConnectionState.CONNECTED -> Color(0xFF34C759)
                                        ConnectionState.RECONNECTING -> Color(0xFFFF9F0A)
                                        else -> Color(0xFFFF3B30)
                                    }
                                )
                        )
                        Column {
                            Text(macName.ifBlank { "Mac" }, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                            Text(
                                if (connectionState == ConnectionState.RECONNECTING) "Reconnecting…" else "Encrypted TLS",
                                style = MaterialTheme.typography.labelSmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                    }
                },
                actions = {
                    IconButton(onClick = {
                        viewModel.refreshWindows()
                        activeSheet = DashboardSheet.WINDOWS
                    }) {
                        Icon(Icons.Rounded.DesktopMac, contentDescription = "View Mode")
                    }
                    IconButton(onClick = { touchpadMode = !touchpadMode }) {
                        Icon(
                            if (touchpadMode) Icons.Rounded.TouchApp else Icons.Rounded.AdsClick,
                            contentDescription = "Toggle Touchpad / Direct Tap"
                        )
                    }
                    IconButton(onClick = { viewModel.disconnect() }) {
                        Icon(Icons.Rounded.Close, contentDescription = "Disconnect")
                    }
                }
            )
        },
        bottomBar = {
            NavigationBar {
                NavigationBarItem(
                    selected = activeSheet == DashboardSheet.KEYBOARD,
                    onClick = { activeSheet = DashboardSheet.KEYBOARD },
                    icon = { Icon(Icons.Rounded.Keyboard, contentDescription = null) },
                    label = { Text("Keys") }
                )
                NavigationBarItem(
                    selected = activeSheet == DashboardSheet.APPS,
                    onClick = {
                        viewModel.refreshApps()
                        activeSheet = DashboardSheet.APPS
                    },
                    icon = { Icon(Icons.Rounded.Apps, contentDescription = null) },
                    label = { Text("Apps") }
                )
                NavigationBarItem(
                    selected = activeSheet == DashboardSheet.FILES,
                    onClick = {
                        viewModel.listFiles(currentPath)
                        activeSheet = DashboardSheet.FILES
                    },
                    icon = { Icon(Icons.Rounded.Folder, contentDescription = null) },
                    label = { Text("Files") }
                )
                NavigationBarItem(
                    selected = activeSheet == DashboardSheet.SYSTEM,
                    onClick = {
                        viewModel.refreshSystemStats()
                        activeSheet = DashboardSheet.SYSTEM
                    },
                    icon = { Icon(Icons.Rounded.Tune, contentDescription = null) },
                    label = { Text("System") }
                )
            }
        }
    ) { padding ->
        if (isLandscape) {
            Row(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(padding)
            ) {
                ScreenPreviewPane(
                    bitmap = screenBitmap,
                    directTouchEnabled = !touchpadMode,
                    onTapNormalized = { nx, ny -> viewModel.clickMouse("left", 1, nx, ny) },
                    onRetryStream = { viewModel.startStream() },
                    modifier = Modifier
                        .weight(1.6f)
                        .fillMaxHeight()
                )
                if (touchpadMode) {
                    TouchpadPane(
                        viewModel = viewModel,
                        modifier = Modifier
                            .weight(1f)
                            .fillMaxHeight()
                            .padding(8.dp)
                    )
                }
            }
        } else {
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(padding)
            ) {
                ScreenPreviewPane(
                    bitmap = screenBitmap,
                    directTouchEnabled = !touchpadMode,
                    onTapNormalized = { nx, ny -> viewModel.clickMouse("left", 1, nx, ny) },
                    onRetryStream = { viewModel.startStream() },
                    modifier = Modifier
                        .fillMaxWidth()
                        .weight(if (touchpadMode) 1.05f else 1f)
                )
                if (touchpadMode) {
                    TouchpadPane(
                        viewModel = viewModel,
                        modifier = Modifier
                            .fillMaxWidth()
                            .weight(1f)
                            .padding(horizontal = 12.dp, vertical = 8.dp)
                    )
                }
            }
        }
    }

    if (activeSheet != DashboardSheet.NONE) {
        ModalBottomSheet(onDismissRequest = { activeSheet = DashboardSheet.NONE }) {
            when (activeSheet) {
                DashboardSheet.KEYBOARD -> KeyboardSheet(viewModel)
                DashboardSheet.APPS -> AppsSheet(runningApps, viewModel)
                DashboardSheet.SYSTEM -> SystemSheet(systemStats, viewModel)
                DashboardSheet.FILES -> FilesSheet(
                    currentPath = currentPath,
                    files = files,
                    transferProgress = transferProgress,
                    onNavigate = { viewModel.listFiles(it) },
                    onDownload = { viewModel.downloadFile(it) },
                    onUploadClick = { filePicker.launch(arrayOf("*/*")) }
                )
                DashboardSheet.WINDOWS -> WindowsSheet(
                    windows = windows,
                    onSelectFullScreen = {
                        viewModel.startStream(windowId = null)
                        activeSheet = DashboardSheet.NONE
                    },
                    onSelectWindow = { winId ->
                        viewModel.startStream(windowId = winId)
                        activeSheet = DashboardSheet.NONE
                    }
                )
                DashboardSheet.NONE -> {}
            }
        }
    }
}

@Composable
private fun ScreenPreviewPane(
    bitmap: Bitmap?,
    directTouchEnabled: Boolean,
    onTapNormalized: (Double, Double) -> Unit,
    onRetryStream: () -> Unit,
    modifier: Modifier = Modifier
) {
    var scale by remember { mutableFloatStateOf(1f) }
    var offsetX by remember { mutableFloatStateOf(0f) }
    var offsetY by remember { mutableFloatStateOf(0f) }

    Box(
        modifier = modifier
            .background(Color.Black)
            .pointerInput(directTouchEnabled) {
                detectTransformGestures { _, pan, zoom, _ ->
                    scale = (scale * zoom).coerceIn(1f, 4f)
                    if (scale > 1f) {
                        offsetX += pan.x
                        offsetY += pan.y
                    } else {
                        offsetX = 0f
                        offsetY = 0f
                    }
                }
            }
            .pointerInput(directTouchEnabled) {
                if (directTouchEnabled) {
                    detectTapGestures { pos ->
                        val nx = (pos.x / size.width.coerceAtLeast(1)).toDouble().coerceIn(0.0, 1.0)
                        val ny = (pos.y / size.height.coerceAtLeast(1)).toDouble().coerceIn(0.0, 1.0)
                        onTapNormalized(nx, ny)
                    }
                }
            },
        contentAlignment = Alignment.Center
    ) {
        if (bitmap != null) {
            Image(
                bitmap = bitmap.asImageBitmap(),
                contentDescription = "Mac Screen",
                contentScale = ContentScale.Fit,
                modifier = Modifier
                    .fillMaxSize()
                    .graphicsLayer(
                        scaleX = scale,
                        scaleY = scale,
                        translationX = offsetX,
                        translationY = offsetY
                    )
            )
        } else {
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
                CircularProgressIndicator(color = Color.White)
                Text("Waiting for Mac screen stream…", color = Color.White.copy(alpha = 0.8f))
                OutlinedButton(onClick = onRetryStream) {
                    Text("Retry Stream", color = Color.White)
                }
            }
        }
    }
}

@Composable
private fun TouchpadPane(viewModel: RemoteViewModel, modifier: Modifier = Modifier) {
    Column(modifier = modifier, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Surface(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f),
            shape = RoundedCornerShape(18.dp),
            color = MaterialTheme.colorScheme.surfaceVariant
        ) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .pointerInput(Unit) {
                        detectTapGestures(
                            onTap = { viewModel.clickMouse("left", 1) },
                            onDoubleTap = { viewModel.clickMouse("left", 2) },
                            onLongPress = { viewModel.clickMouse("right", 1) }
                        )
                    }
                    .pointerInput(Unit) {
                        detectDragGestures { change, dragAmount ->
                            change.consume()
                            viewModel.moveMouseRelative(dragAmount.x * 1.35, dragAmount.y * 1.35)
                        }
                    },
                contentAlignment = Alignment.Center
            ) {
                Text(
                    "Trackpad • Tap: Click • Hold: Right-Click",
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        }

        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            FilledTonalButton(
                onClick = { viewModel.clickMouse("left", 1) },
                modifier = Modifier.weight(1f)
            ) { Text("Left Click") }
            FilledTonalButton(
                onClick = { viewModel.scroll(0.0, 80.0) },
                modifier = Modifier.weight(0.6f)
            ) { Icon(Icons.Rounded.ArrowUpward, contentDescription = "Scroll Up") }
            FilledTonalButton(
                onClick = { viewModel.scroll(0.0, -80.0) },
                modifier = Modifier.weight(0.6f)
            ) { Icon(Icons.Rounded.ArrowDownward, contentDescription = "Scroll Down") }
            FilledTonalButton(
                onClick = { viewModel.clickMouse("right", 1) },
                modifier = Modifier.weight(1f)
            ) { Text("Right Click") }
        }
    }
}

@Composable
private fun KeyboardSheet(viewModel: RemoteViewModel) {
    var inputText by remember { mutableStateOf("") }
    var activeModifiers by remember { mutableStateOf(setOf<String>()) }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Text("Virtual Keyboard & Clipboard", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)

        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            OutlinedTextField(
                value = inputText,
                onValueChange = { inputText = it },
                label = { Text("Type text to Mac") },
                modifier = Modifier.weight(1f),
                singleLine = true
            )
            Button(onClick = {
                if (inputText.isNotEmpty()) {
                    viewModel.sendText(inputText)
                    inputText = ""
                }
            }) { Text("Send") }
        }

        val mods = listOf("cmd" to "⌘ Cmd", "opt" to "⌥ Opt", "ctrl" to "⌃ Ctrl", "shift" to "⇧ Shift")
        LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            items(mods) { (id, label) ->
                FilterChip(
                    selected = id in activeModifiers,
                    onClick = {
                        activeModifiers = if (id in activeModifiers) activeModifiers - id else activeModifiers + id
                    },
                    label = { Text(label) }
                )
            }
        }

        // macOS virtual keycodes (Carbon HIToolbox)
        val specialKeys = listOf(
            "Esc" to 53,
            "Tab" to 48,
            "Return" to 36,
            "Delete" to 51,
            "Space" to 49,
            "←" to 123,
            "↑" to 126,
            "↓" to 125,
            "→" to 124
        )
        LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            items(specialKeys) { (label, code) ->
                OutlinedButton(onClick = { viewModel.pressKey(code, activeModifiers.toList()) }) {
                    Text(label)
                }
            }
        }

        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            FilledTonalButton(onClick = { viewModel.pushAndroidClipboardToMac() }, modifier = Modifier.weight(1f)) {
                Text("Send Clipboard → Mac")
            }
            FilledTonalButton(onClick = { viewModel.pullMacClipboard() }, modifier = Modifier.weight(1f)) {
                Text("Pull Mac Clipboard")
            }
        }
        Spacer(Modifier.height(16.dp))
    }
}

@Composable
private fun AppsSheet(apps: List<AppInfo>, viewModel: RemoteViewModel) {
    var appQuery by remember { mutableStateOf("") }
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(max = 460.dp)
            .padding(horizontal = 16.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        Text("Applications", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedTextField(
                value = appQuery,
                onValueChange = { appQuery = it },
                label = { Text("Launch app by name (e.g. Safari, Terminal)") },
                modifier = Modifier.weight(1f),
                singleLine = true
            )
            Button(onClick = {
                if (appQuery.isNotBlank()) {
                    viewModel.launchApp(appQuery.trim())
                    appQuery = ""
                }
            }) { Text("Launch") }
        }
        LazyColumn(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            items(apps, key = { it.pid }) { app ->
                ListItem(
                    headlineContent = { Text(app.name) },
                    supportingContent = { Text("PID ${app.pid}" + if (app.isActive) " • Active" else "") },
                    trailingContent = {
                        Row {
                            TextButton(onClick = { viewModel.performAppAction(app.pid, "activate") }) { Text("Switch") }
                            TextButton(onClick = { viewModel.performAppAction(app.pid, "minimize") }) { Text("Min") }
                            TextButton(onClick = { viewModel.performAppAction(app.pid, "quit") }) { Text("Quit") }
                        }
                    }
                )
            }
        }
        Spacer(Modifier.height(12.dp))
    }
}

@Composable
private fun SystemSheet(stats: SystemStats?, viewModel: RemoteViewModel) {
    var volume by remember(stats) { mutableFloatStateOf((stats?.volumePercent ?: 50.0).toFloat()) }
    var brightness by remember(stats) { mutableFloatStateOf((stats?.brightnessPercent ?: 70.0).toFloat()) }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp)
    ) {
        Text("System & Telemetry", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)

        if (stats != null) {
            val ramGb = stats.ramUsedBytes / (1024.0 * 1024.0 * 1024.0)
            val ramTotalGb = stats.ramTotalBytes / (1024.0 * 1024.0 * 1024.0)
            val diskGb = stats.diskUsedBytes / (1024.0 * 1024.0 * 1024.0)
            val diskTotalGb = stats.diskTotalBytes / (1024.0 * 1024.0 * 1024.0)

            Text(
                "CPU: ${"%.1f".format(stats.cpuUsagePercent)}%  •  RAM: ${"%.1f".format(ramGb)}/${"%.0f".format(ramTotalGb)} GB",
                style = MaterialTheme.typography.bodyMedium
            )
            Text(
                "Disk: ${"%.0f".format(diskGb)}/${"%.0f".format(diskTotalGb)} GB" +
                    (stats.batteryPercent?.let { "  •  Battery: $it%${if (stats.isCharging == true) " ⚡" else ""}" } ?: ""),
                style = MaterialTheme.typography.bodyMedium
            )
        }

        Text("Volume: ${volume.toInt()}%")
        Slider(
            value = volume,
            onValueChange = { volume = it },
            onValueChangeFinished = { viewModel.setVolume(volume.toDouble()) },
            valueRange = 0f..100f
        )

        Text("Brightness: ${brightness.toInt()}%")
        Slider(
            value = brightness,
            onValueChange = { brightness = it },
            onValueChangeFinished = { viewModel.setBrightness(brightness.toDouble()) },
            valueRange = 0f..100f
        )

        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            OutlinedButton(onClick = { viewModel.lockMac() }, modifier = Modifier.weight(1f)) {
                Icon(Icons.Rounded.Lock, contentDescription = null)
                Spacer(Modifier.width(6.dp))
                Text("Lock Mac")
            }
            OutlinedButton(onClick = { viewModel.sleepMac() }, modifier = Modifier.weight(1f)) {
                Icon(Icons.Rounded.Bedtime, contentDescription = null)
                Spacer(Modifier.width(6.dp))
                Text("Sleep Mac")
            }
        }
        Spacer(Modifier.height(16.dp))
    }
}

@Composable
private fun FilesSheet(
    currentPath: String,
    files: List<FileItem>,
    transferProgress: Float?,
    onNavigate: (String) -> Unit,
    onDownload: (String) -> Unit,
    onUploadClick: () -> Unit
) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(max = 480.dp)
            .padding(horizontal = 16.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceBetween, modifier = Modifier.fillMaxWidth()) {
            Text("Mac Files", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                TextButton(onClick = {
                    val parent = currentPath.substringBeforeLast('/', "~").ifBlank { "/" }
                    onNavigate(parent)
                }) { Text("Up") }
                Button(onClick = onUploadClick) { Text("Upload") }
            }
        }
        Text(currentPath, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)

        if (transferProgress != null) {
            LinearProgressIndicator(progress = { transferProgress }, modifier = Modifier.fillMaxWidth())
        }

        LazyColumn {
            items(files, key = { it.path }) { item ->
                ListItem(
                    leadingContent = {
                        Icon(
                            if (item.isDirectory) Icons.Rounded.Folder else Icons.Rounded.Description,
                            contentDescription = null
                        )
                    },
                    headlineContent = { Text(item.name) },
                    supportingContent = { if (!item.isDirectory) Text("${item.size / 1024} KB") },
                    trailingContent = {
                        if (item.isDirectory) {
                            TextButton(onClick = { onNavigate(item.path) }) { Text("Open") }
                        } else {
                            TextButton(onClick = { onDownload(item.path) }) { Text("Download") }
                        }
                    }
                )
            }
        }
        Spacer(Modifier.height(12.dp))
    }
}

@Composable
private fun WindowsSheet(
    windows: List<WindowInfo>,
    onSelectFullScreen: () -> Unit,
    onSelectWindow: (Long) -> Unit
) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(max = 420.dp)
            .padding(horizontal = 16.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp)
    ) {
        Text("View Mode", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold)
        Button(onClick = onSelectFullScreen, modifier = Modifier.fillMaxWidth()) {
            Text("Full-Screen Desktop")
        }
        LazyColumn {
            items(windows, key = { it.windowId }) { win ->
                ListItem(
                    headlineContent = { Text(win.title) },
                    supportingContent = { Text("${win.ownerName} • ${win.width}×${win.height}") },
                    trailingContent = {
                        TextButton(onClick = { onSelectWindow(win.windowId) }) { Text("Mirror") }
                    }
                )
            }
        }
        Spacer(Modifier.height(12.dp))
    }
}
