package com.macremote.android.network

import android.annotation.SuppressLint
import com.macremote.android.model.*
import kotlinx.coroutines.*
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import okhttp3.*
import okio.ByteString
import okio.ByteString.Companion.toByteString
import java.security.MessageDigest
import java.security.SecureRandom
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import java.util.concurrent.TimeUnit
import javax.net.ssl.SSLContext
import javax.net.ssl.TrustManager
import javax.net.ssl.X509TrustManager

enum class ConnectionState {
    DISCONNECTED,
    CONNECTING,
    CONNECTED,
    RECONNECTING
}

class RemoteClient {
    @OptIn(ExperimentalSerializationApi::class)
    private val json = Json {
        ignoreUnknownKeys = true
        encodeDefaults = true
        explicitNulls = false
    }
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    private var webSocket: WebSocket? = null
    private var client: OkHttpClient? = null
    private var reconnectJob: Job? = null
    private var pingJob: Job? = null

    private var activeHost: String = ""
    private var activePort: Int = 9842
    private var activeFingerprint: String = ""
    private var activeDeviceId: String = ""
    private var activeDeviceName: String = ""
    private var activeAuthToken: String? = null
    private var activePairingCode: String? = null
    private var manualDisconnect = false

    private val _connectionState = MutableStateFlow(ConnectionState.DISCONNECTED)
    val connectionState: StateFlow<ConnectionState> = _connectionState.asStateFlow()

    private val _messages = MutableSharedFlow<RemoteMessage>(extraBufferCapacity = 64)
    val messages: SharedFlow<RemoteMessage> = _messages.asSharedFlow()

    private val _screenFrames = MutableSharedFlow<DecodedScreenFrame>(
        extraBufferCapacity = 2,
        onBufferOverflow = BufferOverflow.DROP_OLDEST
    )
    val screenFrames: SharedFlow<DecodedScreenFrame> = _screenFrames.asSharedFlow()

    private val _fileChunks = MutableSharedFlow<DecodedFileChunk>(extraBufferCapacity = 128)
    val fileChunks: SharedFlow<DecodedFileChunk> = _fileChunks.asSharedFlow()

    private val _errorFlow = MutableSharedFlow<String>(extraBufferCapacity = 16)
    val errorFlow: SharedFlow<String> = _errorFlow.asSharedFlow()

    fun connectForPairing(
        host: String,
        port: Int,
        fingerprintSha256: String,
        pairingCode: String,
        deviceId: String,
        deviceName: String
    ) {
        activeHost = host
        activePort = port
        activeFingerprint = fingerprintSha256
        activePairingCode = pairingCode
        activeAuthToken = null
        activeDeviceId = deviceId
        activeDeviceName = deviceName
        manualDisconnect = false
        openWebSocket()
    }

    fun connectAuthenticated(profile: PairedMacProfile, deviceName: String) {
        activeHost = profile.host
        activePort = profile.port
        activeFingerprint = profile.fingerprintSha256
        activePairingCode = null
        activeAuthToken = profile.authToken
        activeDeviceId = profile.deviceId
        activeDeviceName = deviceName
        manualDisconnect = false
        openWebSocket()
    }

    fun disconnect() {
        manualDisconnect = true
        reconnectJob?.cancel()
        pingJob?.cancel()
        webSocket?.close(1000, "Client disconnected")
        webSocket = null
        _connectionState.value = ConnectionState.DISCONNECTED
    }

    fun send(message: RemoteMessage) {
        val text = json.encodeToString(message)
        webSocket?.send(text)
    }

    fun sendBinary(bytes: ByteArray) {
        webSocket?.send(bytes.toByteString())
    }

    private fun openWebSocket() {
        reconnectJob?.cancel()
        pingJob?.cancel()
        webSocket?.cancel()

        _connectionState.value = ConnectionState.CONNECTING

        val httpClient = buildPinnedClient(activeFingerprint)
        client = httpClient

        val url = "wss://$activeHost:$activePort"
        val request = Request.Builder().url(url).build()

        webSocket = httpClient.newWebSocket(request, object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) {
                val code = activePairingCode
                val token = activeAuthToken
                if (code != null) {
                    send(
                        RemoteMessage(
                            type = MessageType.PAIR_REQUEST,
                            payload = Payload(
                                pairingCode = code,
                                deviceId = activeDeviceId,
                                deviceName = activeDeviceName
                            )
                        )
                    )
                } else if (token != null) {
                    send(
                        RemoteMessage(
                            type = MessageType.AUTH_REQUEST,
                            payload = Payload(
                                deviceId = activeDeviceId,
                                authToken = token
                            )
                        )
                    )
                }
            }

            override fun onMessage(webSocket: WebSocket, text: String) {
                val msg = try {
                    json.decodeFromString<RemoteMessage>(text)
                } catch (_: Exception) {
                    return
                }
                when (msg.type) {
                    MessageType.PAIR_RESPONSE, MessageType.AUTH_RESPONSE -> {
                        if (msg.payload?.success == true) {
                            if (msg.type == MessageType.PAIR_RESPONSE) {
                                activeAuthToken = msg.payload.authToken
                                activePairingCode = null
                            }
                            _connectionState.value = ConnectionState.CONNECTED
                            startPingLoop()
                        } else {
                            scope.launch {
                                _errorFlow.emit(msg.payload?.message ?: "Authentication failed")
                            }
                            disconnect()
                        }
                    }
                    MessageType.ERROR -> {
                        scope.launch {
                            _errorFlow.emit(msg.payload?.message ?: "Server error")
                        }
                    }
                    MessageType.DISCONNECT -> {
                        scope.launch {
                            _errorFlow.emit(msg.payload?.message ?: "Disconnected by Mac")
                        }
                        disconnect()
                    }
                }
                scope.launch { _messages.emit(msg) }
            }

            override fun onMessage(webSocket: WebSocket, bytes: ByteString) {
                val raw = bytes.toByteArray()
                if (raw.isEmpty()) return
                when (raw[0]) {
                    BinaryFrameCodec.TYPE_SCREEN_FRAME -> {
                        BinaryFrameCodec.decodeScreenFrame(raw)?.let { frame ->
                            _screenFrames.tryEmit(frame)
                        }
                    }
                    BinaryFrameCodec.TYPE_FILE_CHUNK -> {
                        BinaryFrameCodec.decodeFileChunk(raw)?.let { chunk ->
                            scope.launch { _fileChunks.emit(chunk) }
                        }
                    }
                }
            }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                pingJob?.cancel()
                if (!manualDisconnect && activeAuthToken != null) {
                    scheduleReconnect()
                } else {
                    _connectionState.value = ConnectionState.DISCONNECTED
                    scope.launch { _errorFlow.emit(t.localizedMessage ?: "Connection failed") }
                }
            }

            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                pingJob?.cancel()
                if (!manualDisconnect && activeAuthToken != null) {
                    scheduleReconnect()
                } else {
                    _connectionState.value = ConnectionState.DISCONNECTED
                }
            }
        })
    }

    private fun startPingLoop() {
        pingJob?.cancel()
        pingJob = scope.launch {
            while (isActive && _connectionState.value == ConnectionState.CONNECTED) {
                delay(15_000)
                send(RemoteMessage(type = MessageType.PING))
            }
        }
    }

    private fun scheduleReconnect() {
        reconnectJob?.cancel()
        _connectionState.value = ConnectionState.RECONNECTING
        reconnectJob = scope.launch {
            var delayMs = 1500L
            while (isActive && !manualDisconnect) {
                delay(delayMs)
                if (_connectionState.value == ConnectionState.CONNECTED) break
                openWebSocket()
                delayMs = (delayMs * 2).coerceAtMost(15_000L)
            }
        }
    }

    @SuppressLint("CustomX509TrustManager")
    private fun buildPinnedClient(expectedFingerprintHex: String): OkHttpClient {
        val normalizedExpected = expectedFingerprintHex.lowercase().replace(":", "")
        val trustManager = object : X509TrustManager {
            override fun checkClientTrusted(chain: Array<out X509Certificate>?, authType: String?) {}
            override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()

            override fun checkServerTrusted(chain: Array<out X509Certificate>?, authType: String?) {
                val leaf = chain?.firstOrNull()
                    ?: throw CertificateException("No server certificate presented")
                val digest = MessageDigest.getInstance("SHA-256").digest(leaf.encoded)
                val actualHex = digest.joinToString("") { "%02x".format(it) }
                if (actualHex != normalizedExpected) {
                    throw CertificateException("TLS fingerprint mismatch! Expected $normalizedExpected, got $actualHex")
                }
            }
        }

        val sslContext = SSLContext.getInstance("TLS")
        sslContext.init(null, arrayOf<TrustManager>(trustManager), SecureRandom())

        return OkHttpClient.Builder()
            .sslSocketFactory(sslContext.socketFactory, trustManager)
            .hostnameVerifier { _, _ -> true } // Verified via exact leaf cert SHA-256 pinning above
            .connectTimeout(10, TimeUnit.SECONDS)
            .readTimeout(0, TimeUnit.MILLISECONDS)
            .build()
    }
}
