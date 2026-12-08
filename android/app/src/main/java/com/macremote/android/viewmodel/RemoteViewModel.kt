package com.macremote.android.viewmodel

import android.app.Application
import android.content.ClipData
import android.content.ClipboardManager
import android.content.ContentValues
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.OpenableColumns
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.macremote.android.data.ProfileStore
import com.macremote.android.model.*
import com.macremote.android.network.ConnectionState
import com.macremote.android.network.NsdDiscoveryManager
import com.macremote.android.network.RemoteClient
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.launch
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

private class PendingDownload(
    val fileName: String,
    val fileSize: Long,
    val sha256: String,
    val tempFile: File,
    val outputStream: FileOutputStream,
    var receivedBytes: Long = 0L
)

class RemoteViewModel(application: Application) : AndroidViewModel(application) {
    private val profileStore = ProfileStore(application)
    private val discoveryManager = NsdDiscoveryManager(application)
    private val remoteClient = RemoteClient()
    private val deviceId = profileStore.getOrCreateDeviceId()
    private val deviceName = "${Build.MANUFACTURER} ${Build.MODEL}".trim()

    val connectionState: StateFlow<ConnectionState> = remoteClient.connectionState
    val discoveredMacs: StateFlow<List<DiscoveredMac>> = discoveryManager.discoveredMacs

    private val _savedProfiles = MutableStateFlow(profileStore.listProfiles())
    val savedProfiles: StateFlow<List<PairedMacProfile>> = _savedProfiles.asStateFlow()

    private val _connectedMacName = MutableStateFlow("")
    val connectedMacName: StateFlow<String> = _connectedMacName.asStateFlow()

    private val _screenBitmap = MutableStateFlow<Bitmap?>(null)
    val screenBitmap: StateFlow<Bitmap?> = _screenBitmap.asStateFlow()

    private val _windows = MutableStateFlow<List<WindowInfo>>(emptyList())
    val windows: StateFlow<List<WindowInfo>> = _windows.asStateFlow()

    private val _runningApps = MutableStateFlow<List<AppInfo>>(emptyList())
    val runningApps: StateFlow<List<AppInfo>> = _runningApps.asStateFlow()

    private val _systemStats = MutableStateFlow<SystemStats?>(null)
    val systemStats: StateFlow<SystemStats?> = _systemStats.asStateFlow()

    private val _currentPath = MutableStateFlow("~")
    val currentPath: StateFlow<String> = _currentPath.asStateFlow()

    private val _files = MutableStateFlow<List<FileItem>>(emptyList())
    val files: StateFlow<List<FileItem>> = _files.asStateFlow()

    private val _statusBanner = MutableStateFlow<String?>(null)
    val statusBanner: StateFlow<String?> = _statusBanner.asStateFlow()

    private val _transferProgress = MutableStateFlow<Float?>(null)
    val transferProgress: StateFlow<Float?> = _transferProgress.asStateFlow()

    private var pendingPairingQr: PairingQrPayload? = null
    private val activeDownloads = ConcurrentHashMap<UUID, PendingDownload>()
    private var pendingUploadUri: Uri? = null
    private var pendingUploadName: String? = null
    private var pendingUploadSize: Long = 0L
    private var pendingUploadSha: String? = null

    init {
        discoveryManager.startDiscovery()

        viewModelScope.launch(Dispatchers.Default) {
            remoteClient.screenFrames.collect { frame ->
                val bmp = BitmapFactory.decodeByteArray(frame.jpegBytes, 0, frame.jpegBytes.size)
                if (bmp != null) {
                    _screenBitmap.value = bmp
                }
            }
        }

        viewModelScope.launch(Dispatchers.IO) {
            remoteClient.messages.collect { msg ->
                handleIncomingMessage(msg)
            }
        }

        viewModelScope.launch(Dispatchers.IO) {
            remoteClient.fileChunks.collect { chunk ->
                handleIncomingFileChunk(chunk)
            }
        }

        viewModelScope.launch {
            remoteClient.errorFlow.collect { err ->
                _statusBanner.value = err
            }
        }
    }

    override fun onCleared() {
        super.onCleared()
        discoveryManager.stopDiscovery()
        remoteClient.disconnect()
    }

    fun clearBanner() {
        _statusBanner.value = null
    }

    fun pairWithQr(rawQr: String) {
        val parsed = PairingQrPayload.parse(rawQr)
        if (parsed == null) {
            _statusBanner.value = "Invalid Mac Remote QR code"
            return
        }
        pairManual(parsed.host, parsed.port, parsed.fingerprint, parsed.pairingCode, parsed.macName)
    }

    fun pairManual(host: String, port: Int, fingerprint: String, pairingCode: String, macName: String = host) {
        pendingPairingQr = PairingQrPayload(host, port, fingerprint, pairingCode, macName)
        remoteClient.connectForPairing(
            host = host,
            port = port,
            fingerprintSha256 = fingerprint,
            pairingCode = pairingCode,
            deviceId = deviceId,
            deviceName = deviceName
        )
    }

    fun connectToProfile(profile: PairedMacProfile) {
        _connectedMacName.value = profile.macName
        remoteClient.connectAuthenticated(profile, deviceName)
    }

    fun removeProfile(profile: PairedMacProfile) {
        profileStore.removeProfile(profile.fingerprintSha256)
        _savedProfiles.value = profileStore.listProfiles()
    }

    fun disconnect() {
        remoteClient.send(RemoteMessage(type = MessageType.STREAM_STOP))
        remoteClient.disconnect()
        _screenBitmap.value = null
    }

    // MARK: - Stream & Windows

    fun startStream(windowId: Long? = null, quality: Int = 65, maxFps: Int = 30, scale: Double = 0.75) {
        remoteClient.send(
            RemoteMessage(
                type = MessageType.STREAM_START,
                payload = Payload(quality = quality, maxFps = maxFps, scale = scale, windowId = windowId)
            )
        )
    }

    fun stopStream() {
        remoteClient.send(RemoteMessage(type = MessageType.STREAM_STOP))
    }

    fun refreshWindows() {
        remoteClient.send(RemoteMessage(type = MessageType.WINDOW_LIST_REQUEST))
    }

    // MARK: - Input Control

    fun moveMouseRelative(dx: Double, dy: Double) {
        remoteClient.send(RemoteMessage(type = MessageType.MOUSE_MOVE, payload = Payload(dx = dx, dy = dy)))
    }

    fun moveMouseNormalized(nx: Double, ny: Double) {
        remoteClient.send(RemoteMessage(type = MessageType.MOUSE_MOVE, payload = Payload(nx = nx, ny = ny)))
    }

    fun clickMouse(button: String = "left", clickCount: Int = 1, nx: Double? = null, ny: Double? = null) {
        remoteClient.send(
            RemoteMessage(
                type = MessageType.MOUSE_CLICK,
                payload = Payload(button = button, clickCount = clickCount, nx = nx, ny = ny)
            )
        )
    }

    fun scroll(dx: Double, dy: Double) {
        remoteClient.send(RemoteMessage(type = MessageType.MOUSE_SCROLL, payload = Payload(dx = dx, dy = dy)))
    }

    fun sendText(text: String) {
        remoteClient.send(RemoteMessage(type = MessageType.KEY_TEXT, payload = Payload(text = text)))
    }

    fun pressKey(keyCode: Int, modifiers: List<String> = emptyList()) {
        remoteClient.send(
            RemoteMessage(
                type = MessageType.KEY_PRESS,
                payload = Payload(keyCode = keyCode, modifiers = modifiers)
            )
        )
    }

    // MARK: - Apps & System

    fun refreshApps() {
        remoteClient.send(RemoteMessage(type = MessageType.APP_LIST_REQUEST))
    }

    fun launchApp(name: String) {
        remoteClient.send(RemoteMessage(type = MessageType.APP_LAUNCH, payload = Payload(appName = name)))
    }

    fun performAppAction(pid: Int, action: String) {
        remoteClient.send(RemoteMessage(type = MessageType.APP_ACTION, payload = Payload(pid = pid, action = action)))
    }

    fun refreshSystemStats() {
        remoteClient.send(RemoteMessage(type = MessageType.SYSTEM_STATS_REQUEST))
    }

    fun setVolume(percent: Double) {
        remoteClient.send(RemoteMessage(type = MessageType.SYSTEM_CONTROL, payload = Payload(controlType = "volume", value = percent)))
    }

    fun setMute(muted: Boolean) {
        remoteClient.send(RemoteMessage(type = MessageType.SYSTEM_CONTROL, payload = Payload(controlType = "mute", boolValue = muted)))
    }

    fun setBrightness(percent: Double) {
        remoteClient.send(RemoteMessage(type = MessageType.SYSTEM_CONTROL, payload = Payload(controlType = "brightness", value = percent)))
    }

    fun lockMac() {
        remoteClient.send(RemoteMessage(type = MessageType.SYSTEM_CONTROL, payload = Payload(controlType = "lock")))
    }

    fun sleepMac() {
        remoteClient.send(RemoteMessage(type = MessageType.SYSTEM_CONTROL, payload = Payload(controlType = "sleep")))
    }

    // MARK: - Clipboard

    fun pushAndroidClipboardToMac() {
        val cm = getApplication<Application>().getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        val text = cm.primaryClip?.getItemAt(0)?.coerceToText(getApplication())?.toString().orEmpty()
        if (text.isNotEmpty()) {
            remoteClient.send(RemoteMessage(type = MessageType.CLIPBOARD_UPDATE, payload = Payload(clipboardText = text)))
            _statusBanner.value = "Sent clipboard to Mac"
        }
    }

    fun pullMacClipboard() {
        remoteClient.send(RemoteMessage(type = MessageType.CLIPBOARD_REQUEST))
    }

    // MARK: - Files

    fun listFiles(path: String? = null) {
        remoteClient.send(RemoteMessage(type = MessageType.FILE_LIST_REQUEST, payload = Payload(path = path)))
    }

    fun downloadFile(path: String) {
        remoteClient.send(RemoteMessage(type = MessageType.FILE_DOWNLOAD_REQUEST, payload = Payload(path = path)))
    }

    fun uploadFile(uri: Uri, targetDirectory: String? = null) {
        viewModelScope.launch(Dispatchers.IO) {
            val resolver = getApplication<Application>().contentResolver
            val name = queryFileName(uri) ?: "upload_${System.currentTimeMillis()}"
            val bytes = resolver.openInputStream(uri)?.use { it.readBytes() } ?: return@launch
            val sha = MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }

            pendingUploadUri = uri
            pendingUploadName = name
            pendingUploadSize = bytes.size.toLong()
            pendingUploadSha = sha

            remoteClient.send(
                RemoteMessage(
                    type = MessageType.FILE_UPLOAD_INIT,
                    payload = Payload(
                        path = targetDirectory ?: _currentPath.value,
                        fileName = name,
                        fileSize = bytes.size.toLong(),
                        sha256 = sha
                    )
                )
            )
        }
    }

    // MARK: - Incoming Handlers

    private fun handleIncomingMessage(msg: RemoteMessage) {
        val p = msg.payload
        when (msg.type) {
            MessageType.PAIR_RESPONSE -> {
                if (p?.success == true && p.authToken != null) {
                    val qr = pendingPairingQr
                    val macName = p.macName ?: qr?.macName ?: "Mac"
                    _connectedMacName.value = macName
                    if (qr != null) {
                        val profile = PairedMacProfile(
                            host = qr.host,
                            port = qr.port,
                            macName = macName,
                            fingerprintSha256 = qr.fingerprint,
                            deviceId = deviceId,
                            authToken = p.authToken
                        )
                        profileStore.saveProfile(profile)
                        _savedProfiles.value = profileStore.listProfiles()
                    }
                    pendingPairingQr = null
                    onAuthenticatedReady()
                }
            }

            MessageType.AUTH_RESPONSE -> {
                if (p?.success == true) {
                    p.macName?.let { _connectedMacName.value = it }
                    onAuthenticatedReady()
                }
            }

            MessageType.WINDOW_LIST_RESPONSE -> {
                _windows.value = p?.windows ?: emptyList()
            }

            MessageType.APP_LIST_RESPONSE -> {
                _runningApps.value = p?.apps ?: emptyList()
            }

            MessageType.SYSTEM_STATS_RESPONSE -> {
                _systemStats.value = p?.stats
            }

            MessageType.CLIPBOARD_UPDATE -> {
                val text = p?.clipboardText ?: return
                val cm = getApplication<Application>().getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                cm.setPrimaryClip(ClipData.newPlainText("Mac Clipboard", text))
                _statusBanner.value = "Clipboard synced from Mac"
            }

            MessageType.FILE_LIST_RESPONSE -> {
                p?.path?.let { _currentPath.value = it }
                _files.value = p?.files ?: emptyList()
            }

            MessageType.FILE_DOWNLOAD_META -> {
                val tidStr = p?.transferId ?: return
                val tid = runCatching { UUID.fromString(tidStr) }.getOrNull() ?: return
                val name = p.fileName ?: "download.bin"
                val size = p.fileSize ?: 0L
                val sha = p.sha256 ?: ""
                val temp = File(getApplication<Application>().cacheDir, "dl_${tid}.tmp")
                activeDownloads[tid] = PendingDownload(name, size, sha, temp, FileOutputStream(temp))
                _transferProgress.value = 0f
            }

            MessageType.FILE_UPLOAD_INIT -> {
                if (p?.success == true && p.transferId != null) {
                    val tid = runCatching { UUID.fromString(p.transferId) }.getOrNull() ?: return
                    val uri = pendingUploadUri ?: return
                    streamUploadChunks(tid, uri)
                }
            }

            MessageType.FILE_UPLOAD_COMPLETE -> {
                _transferProgress.value = null
                _statusBanner.value = "Uploaded ${pendingUploadName ?: "file"} to Mac"
                listFiles(_currentPath.value)
            }
        }
    }

    private fun onAuthenticatedReady() {
        startStream()
        refreshSystemStats()
        refreshApps()
        listFiles("~")
    }

    private fun streamUploadChunks(transferId: UUID, uri: Uri) {
        viewModelScope.launch(Dispatchers.IO) {
            val resolver = getApplication<Application>().contentResolver
            val buf = ByteArray(64 * 1024)
            var offset = 0L
            resolver.openInputStream(uri)?.use { input ->
                while (true) {
                    val read = input.read(buf)
                    if (read <= 0) break
                    val slice = if (read == buf.size) buf else buf.copyOf(read)
                    remoteClient.sendBinary(BinaryFrameCodec.encodeFileChunk(transferId, offset, slice))
                    offset += read
                    if (pendingUploadSize > 0) {
                        _transferProgress.value = (offset.toFloat() / pendingUploadSize).coerceIn(0f, 1f)
                    }
                }
            }
            remoteClient.send(
                RemoteMessage(
                    type = MessageType.FILE_UPLOAD_COMPLETE,
                    payload = Payload(transferId = transferId.toString())
                )
            )
        }
    }

    private fun handleIncomingFileChunk(chunk: DecodedFileChunk) {
        val pending = activeDownloads[chunk.transferId] ?: return
        pending.outputStream.write(chunk.data)
        pending.receivedBytes += chunk.data.size
        if (pending.fileSize > 0) {
            _transferProgress.value = (pending.receivedBytes.toFloat() / pending.fileSize).coerceIn(0f, 1f)
        }
        if (pending.receivedBytes >= pending.fileSize) {
            pending.outputStream.flush()
            pending.outputStream.close()
            activeDownloads.remove(chunk.transferId)
            saveDownloadedFileToDownloads(pending)
            _transferProgress.value = null
        }
    }

    private fun saveDownloadedFileToDownloads(pending: PendingDownload) {
        val context = getApplication<Application>()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, pending.fileName)
                put(MediaStore.Downloads.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/MacRemote")
            }
            val uri = context.contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
            if (uri != null) {
                context.contentResolver.openOutputStream(uri)?.use { out ->
                    pending.tempFile.inputStream().use { it.copyTo(out) }
                }
            }
        } else {
            val dir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "MacRemote")
            dir.mkdirs()
            pending.tempFile.copyTo(File(dir, pending.fileName), overwrite = true)
        }
        pending.tempFile.delete()
        _statusBanner.value = "Saved ${pending.fileName} to Downloads/MacRemote"
    }

    private fun queryFileName(uri: Uri): String? {
        val cursor = getApplication<Application>().contentResolver.query(uri, null, null, null, null)
        return cursor?.use {
            val idx = it.getColumnIndex(OpenableColumns.DISPLAY_NAME)
            if (idx >= 0 && it.moveToFirst()) it.getString(idx) else null
        }
    }
}
