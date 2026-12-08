package com.macremote.android.model

import android.net.Uri
import kotlinx.serialization.Serializable
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID

@Serializable
data class RemoteMessage(
    val id: String = UUID.randomUUID().toString(),
    val type: String,
    val timestamp: Long = System.currentTimeMillis(),
    val payload: Payload? = null
)

object MessageType {
    const val PAIR_REQUEST = "pair.request"
    const val PAIR_RESPONSE = "pair.response"
    const val AUTH_REQUEST = "auth.request"
    const val AUTH_RESPONSE = "auth.response"
    const val PING = "ping"
    const val PONG = "pong"
    const val DISCONNECT = "disconnect"
    const val ERROR = "error"

    const val STREAM_START = "stream.start"
    const val STREAM_STOP = "stream.stop"
    const val STREAM_CONFIG = "stream.config"
    const val WINDOW_LIST_REQUEST = "window.list.request"
    const val WINDOW_LIST_RESPONSE = "window.list.response"

    const val MOUSE_MOVE = "input.mouse.move"
    const val MOUSE_CLICK = "input.mouse.click"
    const val MOUSE_SCROLL = "input.mouse.scroll"
    const val MOUSE_BUTTON = "input.mouse.button"
    const val KEY_PRESS = "input.key.press"
    const val KEY_TEXT = "input.key.text"

    const val APP_LIST_REQUEST = "app.list.request"
    const val APP_LIST_RESPONSE = "app.list.response"
    const val APP_LAUNCH = "app.launch"
    const val APP_ACTION = "app.action"

    const val SYSTEM_STATS_REQUEST = "system.stats.request"
    const val SYSTEM_STATS_RESPONSE = "system.stats.response"
    const val SYSTEM_CONTROL = "system.control"

    const val CLIPBOARD_UPDATE = "clipboard.update"
    const val CLIPBOARD_REQUEST = "clipboard.request"

    const val FILE_LIST_REQUEST = "file.list.request"
    const val FILE_LIST_RESPONSE = "file.list.response"
    const val FILE_DOWNLOAD_REQUEST = "file.download.request"
    const val FILE_DOWNLOAD_META = "file.download.meta"
    const val FILE_UPLOAD_INIT = "file.upload.init"
    const val FILE_UPLOAD_COMPLETE = "file.upload.complete"
    const val FILE_ACTION = "file.action"
}

@Serializable
data class Payload(
    val pairingCode: String? = null,
    val deviceId: String? = null,
    val deviceName: String? = null,
    val authToken: String? = null,
    val sessionId: String? = null,
    val success: Boolean? = null,
    val message: String? = null,
    val macName: String? = null,
    val permissions: DevicePermissions? = null,

    val quality: Int? = null,
    val maxFps: Int? = null,
    val scale: Double? = null,
    val windowId: Long? = null,
    val displayId: Long? = null,
    val seq: Long? = null,
    val windows: List<WindowInfo>? = null,

    val dx: Double? = null,
    val dy: Double? = null,
    val nx: Double? = null,
    val ny: Double? = null,
    val button: String? = null,
    val clickCount: Int? = null,
    val isDown: Boolean? = null,
    val keyCode: Int? = null,
    val modifiers: List<String>? = null,
    val text: String? = null,

    val appName: String? = null,
    val bundleId: String? = null,
    val pid: Int? = null,
    val action: String? = null,
    val apps: List<AppInfo>? = null,

    val stats: SystemStats? = null,
    val controlType: String? = null,
    val value: Double? = null,
    val boolValue: Boolean? = null,

    val clipboardText: String? = null,

    val path: String? = null,
    val files: List<FileItem>? = null,
    val transferId: String? = null,
    val fileName: String? = null,
    val fileSize: Long? = null,
    val sha256: String? = null
)

@Serializable
data class DevicePermissions(
    val screenView: Boolean = true,
    val inputControl: Boolean = true,
    val fileTransfer: Boolean = true,
    val systemControl: Boolean = true,
    val clipboardSync: Boolean = true
)

@Serializable
data class WindowInfo(
    val windowId: Long,
    val title: String,
    val ownerName: String,
    val width: Int,
    val height: Int
)

@Serializable
data class AppInfo(
    val pid: Int,
    val name: String,
    val bundleId: String? = null,
    val isActive: Boolean = false,
    val isHidden: Boolean = false
)

@Serializable
data class SystemStats(
    val cpuUsagePercent: Double = 0.0,
    val ramUsedBytes: Long = 0,
    val ramTotalBytes: Long = 0,
    val diskUsedBytes: Long = 0,
    val diskTotalBytes: Long = 0,
    val batteryPercent: Int? = null,
    val isCharging: Boolean? = null,
    val volumePercent: Double = 0.0,
    val isMuted: Boolean = false,
    val brightnessPercent: Double? = null,
    val hostName: String = "",
    val uptimeSeconds: Double = 0.0
)

@Serializable
data class FileItem(
    val name: String,
    val path: String,
    val isDirectory: Boolean,
    val size: Long,
    val modifiedAt: Long
)

@Serializable
data class PairedMacProfile(
    val host: String,
    val port: Int,
    val macName: String,
    val fingerprintSha256: String,
    val deviceId: String,
    val authToken: String,
    val remoteUrl: String? = null
)

data class DiscoveredMac(
    val serviceName: String,
    val host: String,
    val port: Int
)

data class PairingQrPayload(
    val host: String,
    val port: Int,
    val fingerprint: String,
    val pairingCode: String,
    val macName: String
) {
    companion object {
        fun parse(raw: String): PairingQrPayload? {
            val uri = Uri.parse(raw.trim())
            if (uri.scheme != "macremote" || uri.host != "pair") return null
            val host = uri.getQueryParameter("host") ?: return null
            val port = uri.getQueryParameter("port")?.toIntOrNull() ?: 9842
            val fp = uri.getQueryParameter("fp") ?: return null
            val code = uri.getQueryParameter("code") ?: return null
            val name = uri.getQueryParameter("name") ?: host
            return PairingQrPayload(host, port, fp, code, name)
        }
    }
}

data class DecodedScreenFrame(
    val width: Int,
    val height: Int,
    val seq: Long,
    val timestampMs: Long,
    val jpegBytes: ByteArray
)

data class DecodedFileChunk(
    val transferId: UUID,
    val offset: Long,
    val data: ByteArray
)

object BinaryFrameCodec {
    const val TYPE_SCREEN_FRAME: Byte = 0x01
    const val TYPE_FILE_CHUNK: Byte = 0x02

    fun decodeScreenFrame(bytes: ByteArray): DecodedScreenFrame? {
        if (bytes.size < 21 || bytes[0] != TYPE_SCREEN_FRAME) return null
        val buf = ByteBuffer.wrap(bytes).order(ByteOrder.BIG_ENDIAN)
        buf.get() // type
        val width = buf.int
        val height = buf.int
        val seq = buf.int.toLong() and 0xFFFFFFFFL
        val ts = buf.long
        val jpeg = ByteArray(bytes.size - 21)
        buf.get(jpeg)
        return DecodedScreenFrame(width, height, seq, ts, jpeg)
    }

    fun encodeFileChunk(transferId: UUID, offset: Long, chunk: ByteArray): ByteArray {
        val buf = ByteBuffer.allocate(29 + chunk.size).order(ByteOrder.BIG_ENDIAN)
        buf.put(TYPE_FILE_CHUNK)
        buf.putLong(transferId.mostSignificantBits)
        buf.putLong(transferId.leastSignificantBits)
        buf.putLong(offset)
        buf.putInt(chunk.size)
        buf.put(chunk)
        return buf.array()
    }

    fun decodeFileChunk(bytes: ByteArray): DecodedFileChunk? {
        if (bytes.size < 29 || bytes[0] != TYPE_FILE_CHUNK) return null
        val buf = ByteBuffer.wrap(bytes).order(ByteOrder.BIG_ENDIAN)
        buf.get() // type
        val msb = buf.long
        val lsb = buf.long
        val transferId = UUID(msb, lsb)
        val offset = buf.long
        val length = buf.int
        if (length < 0 || bytes.size < 29 + length) return null
        val data = ByteArray(length)
        buf.get(data)
        return DecodedFileChunk(transferId, offset, data)
    }
}
