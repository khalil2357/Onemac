import Foundation
import Network

public struct ActiveSessionInfo: Sendable, Identifiable {
    public var id: String { sessionId }
    public let sessionId: String
    public let deviceId: String
    public let deviceName: String
    public let connectedAt: Date
    public var lastActivityAt: Date
}

private final class ClientConnection: @unchecked Sendable {
    let sessionId: String = UUID().uuidString
    let nwConnection: NWConnection
    let queue: DispatchQueue

    var isAuthenticated = false
    var device: PairedDevice?
    var isStreaming = false
    var connectedAt = Date()
    var lastActivityAt = Date()

    init(nwConnection: NWConnection, queue: DispatchQueue) {
        self.nwConnection = nwConnection
        self.queue = queue
    }

    func sendText(_ message: RemoteMessage) {
        guard let data = try? JSONEncoder().encode(message) else { return }
        let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
        let context = NWConnection.ContentContext(identifier: "text", metadata: [metadata])
        nwConnection.send(content: data, contentContext: context, isComplete: true, completion: .contentProcessed { _ in })
    }

    func sendBinary(_ data: Data) {
        let metadata = NWProtocolWebSocket.Metadata(opcode: .binary)
        let context = NWConnection.ContentContext(identifier: "binary", metadata: [metadata])
        nwConnection.send(content: data, contentContext: context, isComplete: true, completion: .contentProcessed { _ in })
    }

    func close() {
        nwConnection.cancel()
    }
}

public final class RemoteServer: @unchecked Sendable {
    public let port: UInt16
    public var sessionTimeoutSeconds: TimeInterval = 1800 // 30 minutes

    private let serverQueue = DispatchQueue(label: "com.macremote.server", qos: .userInitiated)
    private let lock = NSLock()

    private let tlsIdentity: TLSIdentityManager
    private let pairingManager: PairingManager
    private let screenCapture: ScreenCaptureManager
    private let inputController: InputController
    private let systemMonitor: SystemMonitor
    private let clipboardManager: ClipboardManager
    private let fileService: FileTransferService

    private var listener: NWListener?
    private var connections: [String: ClientConnection] = [:]
    private var timeoutTimer: DispatchSourceTimer?

    public var onSessionsChanged: (@Sendable ([ActiveSessionInfo]) -> Void)?
    public var onServerStateChanged: (@Sendable (Bool, UInt16) -> Void)?

    public init(
        port: UInt16 = 9842,
        tlsIdentity: TLSIdentityManager,
        pairingManager: PairingManager,
        screenCapture: ScreenCaptureManager,
        inputController: InputController,
        systemMonitor: SystemMonitor,
        clipboardManager: ClipboardManager,
        fileService: FileTransferService
    ) {
        self.port = port
        self.tlsIdentity = tlsIdentity
        self.pairingManager = pairingManager
        self.screenCapture = screenCapture
        self.inputController = inputController
        self.systemMonitor = systemMonitor
        self.clipboardManager = clipboardManager
        self.fileService = fileService

        self.screenCapture.onFrameCaptured = { [weak self] width, height, seq, jpegData in
            self?.broadcastScreenFrame(width: width, height: height, seq: seq, jpegData: jpegData)
        }

        self.screenCapture.onStreamError = { [weak self] error in
            self?.broadcastStreamError(error.localizedDescription)
        }

        self.clipboardManager.onClipboardChanged = { [weak self] text in
            self?.broadcastClipboardUpdate(text: text)
        }
    }

    public func start() throws {
        let wsOptions = NWProtocolWebSocket.Options()
        wsOptions.autoReplyPing = true
        wsOptions.maximumMessageSize = 16 * 1024 * 1024

        let tlsOptions = tlsIdentity.makeTLSParameters()
        let parameters = NWParameters(tls: tlsOptions)
        parameters.allowLocalEndpointReuse = true
        parameters.defaultProtocolStack.applicationProtocols.insert(wsOptions, at: 0)

        let nwPort = NWEndpoint.Port(rawValue: port) ?? NWEndpoint.Port(integerLiteral: 9842)
        let listener = try NWListener(using: parameters, on: nwPort)

        let macName = Host.current().localizedName ?? "MacRemote"
        listener.service = NWListener.Service(name: macName, type: "_macremote._tcp")

        listener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                let actualPort = listener.port?.rawValue ?? self.port
                self.onServerStateChanged?(true, actualPort)
            case .failed, .cancelled:
                self.onServerStateChanged?(false, self.port)
            default:
                break
            }
        }

        listener.newConnectionHandler = { [weak self] nwConn in
            self?.handleNewConnection(nwConn)
        }

        listener.start(queue: serverQueue)
        self.listener = listener
        clipboardManager.startMonitoring()
        startTimeoutChecker()
    }

    public func stop() {
        timeoutTimer?.cancel()
        timeoutTimer = nil
        clipboardManager.stopMonitoring()
        Task { try? await screenCapture.stopCapture() }

        lock.lock()
        let all = Array(connections.values)
        connections.removeAll()
        lock.unlock()

        for conn in all {
            conn.close()
        }
        listener?.cancel()
        listener = nil
        notifySessionsChanged()
    }

    public func disconnectDevice(deviceId: String) {
        lock.lock()
        let matching = connections.values.filter { $0.device?.deviceId == deviceId }
        for conn in matching {
            connections.removeValue(forKey: conn.sessionId)
        }
        lock.unlock()

        for conn in matching {
            var p = Payload()
            p.message = "Device revoked or disconnected by host"
            conn.sendText(RemoteMessage(type: .disconnect, payload: p))
            conn.close()
        }
        updateStreamingState()
        notifySessionsChanged()
    }

    public func activeSessions() -> [ActiveSessionInfo] {
        lock.lock()
        defer { lock.unlock() }
        return connections.values.compactMap { conn in
            guard conn.isAuthenticated, let dev = conn.device else { return nil }
            return ActiveSessionInfo(
                sessionId: conn.sessionId,
                deviceId: dev.deviceId,
                deviceName: dev.deviceName,
                connectedAt: conn.connectedAt,
                lastActivityAt: conn.lastActivityAt
            )
        }
    }

    // MARK: - Connection Lifecycle

    private func handleNewConnection(_ nwConn: NWConnection) {
        let client = ClientConnection(nwConnection: nwConn, queue: serverQueue)
        lock.lock()
        connections[client.sessionId] = client
        lock.unlock()

        nwConn.stateUpdateHandler = { [weak self, weak client] state in
            guard let self, let client else { return }
            switch state {
            case .ready:
                self.receiveNextMessage(on: client)
            case .failed, .cancelled:
                self.removeConnection(sessionId: client.sessionId)
            default:
                break
            }
        }
        nwConn.start(queue: serverQueue)
    }

    private func removeConnection(sessionId: String) {
        lock.lock()
        let removed = connections.removeValue(forKey: sessionId)
        lock.unlock()
        removed?.close()
        updateStreamingState()
        notifySessionsChanged()
    }

    private func receiveNextMessage(on client: ClientConnection) {
        client.nwConnection.receiveMessage { [weak self, weak client] data, context, _, error in
            guard let self, let client else { return }
            if error != nil {
                self.removeConnection(sessionId: client.sessionId)
                return
            }

            if let data, !data.isEmpty {
                client.lastActivityAt = Date()
                let isBinary = context?.protocolMetadata(definition: NWProtocolWebSocket.definition)
                    .flatMap { $0 as? NWProtocolWebSocket.Metadata }?
                    .opcode == .binary

                if isBinary {
                    self.handleBinaryMessage(data, from: client)
                } else {
                    self.handleTextMessage(data, from: client)
                }
            }
            self.receiveNextMessage(on: client)
        }
    }

    // MARK: - Message Dispatch

    private func handleTextMessage(_ data: Data, from client: ClientConnection) {
        let msg: RemoteMessage
        do {
            msg = try JSONDecoder().decode(RemoteMessage.self, from: data)
        } catch {
            sendError("Malformed JSON message: \(error.localizedDescription)", to: client)
            return
        }

        switch msg.type {
        case .ping:
            client.sendText(RemoteMessage(id: msg.id, type: .pong))
            return

        case .pairRequest:
            handlePairRequest(msg, from: client)
            return

        case .authRequest:
            handleAuthRequest(msg, from: client)
            return

        default:
            break
        }

        guard client.isAuthenticated, let device = client.device else {
            sendError("Unauthorized: authenticate or pair first", to: client, replyTo: msg.id)
            return
        }

        // Refresh latest permissions from store
        let latestDevice = pairingManager.listDevices().first(where: { $0.deviceId == device.deviceId }) ?? device
        client.device = latestDevice
        let perms = latestDevice.permissions

        switch msg.type {
        case .streamStart:
            guard perms.screenView else { return sendError("Screen view permission denied", to: client, replyTo: msg.id) }
            client.isStreaming = true
            Task {
                do {
                    if let p = msg.payload {
                        try await screenCapture.updateConfig(
                            quality: p.quality,
                            maxFps: p.maxFps,
                            scale: p.scale,
                            windowId: p.windowId,
                            displayId: p.displayId
                        )
                    }
                    try await screenCapture.startCapture()
                } catch {
                    self.sendError("Screen stream failed: \(error.localizedDescription)", to: client, replyTo: msg.id)
                }
            }

        case .streamStop:
            client.isStreaming = false
            updateStreamingState()

        case .streamConfig:
            guard perms.screenView, let p = msg.payload else { return }
            Task {
                try? await screenCapture.updateConfig(
                    quality: p.quality,
                    maxFps: p.maxFps,
                    scale: p.scale,
                    windowId: p.windowId,
                    displayId: p.displayId
                )
            }

        case .windowListRequest:
            guard perms.screenView else { return sendError("Screen view permission denied", to: client, replyTo: msg.id) }
            Task {
                let windows = (try? await screenCapture.listShareableWindows()) ?? []
                var p = Payload()
                p.windows = windows
                client.sendText(RemoteMessage(id: msg.id, type: .windowListResponse, payload: p))
            }

        case .mouseMove:
            guard perms.inputControl, let p = msg.payload else { return }
            if let nx = p.nx, let ny = p.ny {
                inputController.moveMouseNormalized(nx: nx, ny: ny)
            } else if let dx = p.dx, let dy = p.dy {
                inputController.moveMouseRelative(dx: dx, dy: dy)
            }

        case .mouseClick:
            guard perms.inputControl, let p = msg.payload else { return }
            inputController.clickMouse(
                button: p.button ?? "left",
                clickCount: p.clickCount ?? 1,
                nx: p.nx,
                ny: p.ny
            )

        case .mouseButton:
            guard perms.inputControl, let p = msg.payload else { return }
            inputController.setMouseButton(button: p.button ?? "left", isDown: p.isDown ?? false)

        case .mouseScroll:
            guard perms.inputControl, let p = msg.payload else { return }
            inputController.scroll(dx: p.dx ?? 0, dy: p.dy ?? 0)

        case .keyText:
            guard perms.inputControl, let text = msg.payload?.text else { return }
            inputController.typeText(text)

        case .keyPress:
            guard perms.inputControl, let keyCode = msg.payload?.keyCode else { return }
            inputController.pressKey(keyCode: keyCode, modifiers: msg.payload?.modifiers ?? [])

        case .appListRequest:
            guard perms.systemControl else { return sendError("System control permission denied", to: client, replyTo: msg.id) }
            var p = Payload()
            p.apps = AppManager.listRunningApps()
            client.sendText(RemoteMessage(id: msg.id, type: .appListResponse, payload: p))

        case .appLaunch:
            guard perms.systemControl, let name = msg.payload?.appName ?? msg.payload?.bundleId else { return }
            Task {
                let ok = await AppManager.launchApp(nameOrBundleId: name)
                var p = Payload()
                p.success = ok
                p.appName = name
                client.sendText(RemoteMessage(id: msg.id, type: .appLaunch, payload: p))
            }

        case .appAction:
            guard perms.systemControl, let pid = msg.payload?.pid, let action = msg.payload?.action else { return }
            let ok = AppManager.performAction(pid: pid, action: action)
            var p = Payload()
            p.success = ok
            client.sendText(RemoteMessage(id: msg.id, type: .appAction, payload: p))

        case .systemStatsRequest:
            let stats = systemMonitor.collectStats()
            var p = Payload()
            p.stats = stats
            client.sendText(RemoteMessage(id: msg.id, type: .systemStatsResponse, payload: p))

        case .systemControl:
            guard perms.systemControl, let p = msg.payload, let type = p.controlType else {
                return sendError("System control permission denied", to: client, replyTo: msg.id)
            }
            switch type {
            case "volume":
                if let v = p.value { SystemController.setVolume(percent: v) }
            case "mute":
                if let b = p.boolValue { SystemController.setMute(b) }
            case "brightness":
                if let v = p.value { SystemController.setBrightness(percent: v) }
            case "lock":
                SystemController.lockScreen()
            case "sleep":
                SystemController.sleepMac()
            default:
                break
            }

        case .clipboardUpdate:
            guard perms.clipboardSync, let text = msg.payload?.clipboardText else { return }
            clipboardManager.setClipboardText(text)

        case .clipboardRequest:
            guard perms.clipboardSync else { return }
            var p = Payload()
            p.clipboardText = clipboardManager.currentText() ?? ""
            client.sendText(RemoteMessage(id: msg.id, type: .clipboardUpdate, payload: p))

        case .fileListRequest:
            guard perms.fileTransfer else { return sendError("File transfer permission denied", to: client, replyTo: msg.id) }
            do {
                let res = try fileService.listDirectory(at: msg.payload?.path)
                var p = Payload()
                p.path = res.resolvedPath
                p.files = res.items
                client.sendText(RemoteMessage(id: msg.id, type: .fileListResponse, payload: p))
            } catch {
                sendError(error.localizedDescription, to: client, replyTo: msg.id)
            }

        case .fileDownloadRequest:
            guard perms.fileTransfer, let path = msg.payload?.path else {
                return sendError("File transfer permission denied", to: client, replyTo: msg.id)
            }
            do {
                try fileService.streamFileForDownload(
                    path: path,
                    onMeta: { transferId, fileName, fileSize, sha in
                        var p = Payload()
                        p.transferId = transferId.uuidString
                        p.fileName = fileName
                        p.fileSize = fileSize
                        p.sha256 = sha
                        client.sendText(RemoteMessage(id: msg.id, type: .fileDownloadMeta, payload: p))
                    },
                    onChunk: { binaryFrame in
                        client.sendBinary(binaryFrame)
                    }
                )
            } catch {
                sendError(error.localizedDescription, to: client, replyTo: msg.id)
            }

        case .fileUploadInit:
            guard perms.fileTransfer, let fileName = msg.payload?.fileName else {
                return sendError("File transfer permission denied", to: client, replyTo: msg.id)
            }
            do {
                let transferId = try fileService.beginUpload(
                    directoryPath: msg.payload?.path,
                    fileName: fileName,
                    expectedSize: msg.payload?.fileSize ?? 0,
                    expectedSha256: msg.payload?.sha256
                )
                var p = Payload()
                p.transferId = transferId.uuidString
                p.success = true
                client.sendText(RemoteMessage(id: msg.id, type: .fileUploadInit, payload: p))
            } catch {
                sendError(error.localizedDescription, to: client, replyTo: msg.id)
            }

        case .fileUploadComplete:
            guard perms.fileTransfer,
                  let tidStr = msg.payload?.transferId,
                  let tid = UUID(uuidString: tidStr) else {
                return sendError("Invalid upload completion", to: client, replyTo: msg.id)
            }
            do {
                let savedURL = try fileService.finishUpload(transferId: tid)
                var p = Payload()
                p.transferId = tidStr
                p.path = savedURL.path
                p.success = true
                client.sendText(RemoteMessage(id: msg.id, type: .fileUploadComplete, payload: p))
            } catch {
                sendError(error.localizedDescription, to: client, replyTo: msg.id)
            }

        case .fileAction:
            guard perms.fileTransfer, let action = msg.payload?.action, let path = msg.payload?.path else {
                return sendError("File transfer permission denied", to: client, replyTo: msg.id)
            }
            do {
                if action == "mkdir" {
                    try fileService.createDirectory(at: path)
                } else if action == "delete" {
                    try fileService.deleteItem(at: path)
                }
                var p = Payload()
                p.success = true
                client.sendText(RemoteMessage(id: msg.id, type: .fileAction, payload: p))
            } catch {
                sendError(error.localizedDescription, to: client, replyTo: msg.id)
            }

        case .disconnect:
            removeConnection(sessionId: client.sessionId)

        default:
            break
        }
    }

    private func handleBinaryMessage(_ data: Data, from client: ClientConnection) {
        guard client.isAuthenticated, client.device?.permissions.fileTransfer == true else { return }
        guard let (transferId, offset, payload) = BinaryFrameCodec.decodeFileChunk(data) else { return }
        try? fileService.appendUploadChunk(transferId: transferId, offset: offset, data: payload)
    }

    private func handlePairRequest(_ msg: RemoteMessage, from client: ClientConnection) {
        guard let p = msg.payload,
              let code = p.pairingCode,
              let deviceId = p.deviceId,
              let deviceName = p.deviceName else {
            sendError("Missing pairing parameters", to: client, replyTo: msg.id)
            return
        }

        guard let result = pairingManager.completePairing(
            pairingCode: code,
            deviceId: deviceId,
            deviceName: deviceName
        ) else {
            var resp = Payload()
            resp.success = false
            resp.message = "Invalid or expired pairing code"
            client.sendText(RemoteMessage(id: msg.id, type: .pairResponse, payload: resp))
            return
        }

        client.isAuthenticated = true
        client.device = result.device
        notifySessionsChanged()

        var resp = Payload()
        resp.success = true
        resp.authToken = result.rawToken
        resp.sessionId = client.sessionId
        resp.macName = Host.current().localizedName ?? "Mac"
        resp.permissions = result.device.permissions
        client.sendText(RemoteMessage(id: msg.id, type: .pairResponse, payload: resp))
    }

    private func handleAuthRequest(_ msg: RemoteMessage, from client: ClientConnection) {
        guard let p = msg.payload,
              let deviceId = p.deviceId,
              let token = p.authToken else {
            sendError("Missing auth credentials", to: client, replyTo: msg.id)
            return
        }

        guard let device = pairingManager.authenticate(deviceId: deviceId, rawToken: token) else {
            var resp = Payload()
            resp.success = false
            resp.message = "Authentication failed or device revoked"
            client.sendText(RemoteMessage(id: msg.id, type: .authResponse, payload: resp))
            return
        }

        client.isAuthenticated = true
        client.device = device
        notifySessionsChanged()

        var resp = Payload()
        resp.success = true
        resp.sessionId = client.sessionId
        resp.macName = Host.current().localizedName ?? "Mac"
        resp.permissions = device.permissions
        client.sendText(RemoteMessage(id: msg.id, type: .authResponse, payload: resp))
    }

    // MARK: - Broadcasts & Maintenance

    private func broadcastScreenFrame(width: UInt32, height: UInt32, seq: UInt32, jpegData: Data) {
        lock.lock()
        let targets = connections.values.filter { $0.isAuthenticated && $0.isStreaming }
        lock.unlock()

        guard !targets.isEmpty else { return }
        let ts = UInt64(Date().timeIntervalSince1970 * 1000)
        let frame = BinaryFrameCodec.encodeScreenFrame(width: width, height: height, seq: seq, timestampMs: ts, jpegData: jpegData)
        for client in targets {
            client.sendBinary(frame)
        }
    }

    private func broadcastStreamError(_ message: String) {
        lock.lock()
        let targets = connections.values.filter { $0.isAuthenticated && $0.isStreaming }
        lock.unlock()
        for client in targets {
            sendError("Screen stream stopped: \(message)", to: client)
        }
    }

    private func broadcastClipboardUpdate(text: String) {
        lock.lock()
        let targets = connections.values.filter {
            $0.isAuthenticated && ($0.device?.permissions.clipboardSync == true)
        }
        lock.unlock()

        guard !targets.isEmpty else { return }
        var p = Payload()
        p.clipboardText = text
        let msg = RemoteMessage(type: .clipboardUpdate, payload: p)
        for client in targets {
            client.sendText(msg)
        }
    }

    private func updateStreamingState() {
        lock.lock()
        let anyStreaming = connections.values.contains { $0.isAuthenticated && $0.isStreaming }
        lock.unlock()
        if !anyStreaming {
            Task { try? await screenCapture.stopCapture() }
        }
    }

    private func startTimeoutChecker() {
        let timer = DispatchSource.makeTimerSource(queue: serverQueue)
        timer.schedule(deadline: .now() + 60, repeating: 60)
        timer.setEventHandler { [weak self] in
            self?.evictTimedOutSessions()
        }
        timeoutTimer = timer
        timer.resume()
    }

    private func evictTimedOutSessions() {
        let now = Date()
        lock.lock()
        let expired = connections.values.filter { now.timeIntervalSince($0.lastActivityAt) > sessionTimeoutSeconds }
        for conn in expired {
            connections.removeValue(forKey: conn.sessionId)
        }
        lock.unlock()

        for conn in expired {
            var p = Payload()
            p.message = "Session timed out due to inactivity"
            conn.sendText(RemoteMessage(type: .disconnect, payload: p))
            conn.close()
        }
        if !expired.isEmpty {
            updateStreamingState()
            notifySessionsChanged()
        }
    }

    private func sendError(_ message: String, to client: ClientConnection, replyTo: String? = nil) {
        var p = Payload()
        p.success = false
        p.message = message
        client.sendText(RemoteMessage(id: replyTo ?? UUID().uuidString, type: .error, payload: p))
    }

    private func notifySessionsChanged() {
        onSessionsChanged?(activeSessions())
    }
}
