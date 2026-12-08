import Foundation

// MARK: - Envelope

public struct RemoteMessage: Codable, Sendable {
    public let id: String
    public let type: MessageType
    public let timestamp: Int64
    public let payload: Payload?

    public init(
        id: String = UUID().uuidString,
        type: MessageType,
        timestamp: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        payload: Payload? = nil
    ) {
        self.id = id
        self.type = type
        self.timestamp = timestamp
        self.payload = payload
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        self.type = try container.decode(MessageType.self, forKey: .type)
        self.timestamp = try container.decodeIfPresent(Int64.self, forKey: .timestamp)
            ?? Int64(Date().timeIntervalSince1970 * 1000)
        self.payload = try container.decodeIfPresent(Payload.self, forKey: .payload)
    }
}

public enum MessageType: String, Codable, Sendable {
    // Auth & Pairing
    case pairRequest = "pair.request"
    case pairResponse = "pair.response"
    case authRequest = "auth.request"
    case authResponse = "auth.response"
    case ping = "ping"
    case pong = "pong"
    case disconnect = "disconnect"
    case error = "error"

    // Screen Stream Control
    case streamStart = "stream.start"
    case streamStop = "stream.stop"
    case streamConfig = "stream.config"
    case streamAck = "stream.ack"
    case windowListRequest = "window.list.request"
    case windowListResponse = "window.list.response"

    // Input
    case mouseMove = "input.mouse.move"
    case mouseClick = "input.mouse.click"
    case mouseScroll = "input.mouse.scroll"
    case mouseButton = "input.mouse.button"
    case keyPress = "input.key.press"
    case keyText = "input.key.text"

    // Applications
    case appListRequest = "app.list.request"
    case appListResponse = "app.list.response"
    case appLaunch = "app.launch"
    case appAction = "app.action"

    // System
    case systemStatsRequest = "system.stats.request"
    case systemStatsResponse = "system.stats.response"
    case systemControl = "system.control"

    // Clipboard
    case clipboardUpdate = "clipboard.update"
    case clipboardRequest = "clipboard.request"

    // Files
    case fileListRequest = "file.list.request"
    case fileListResponse = "file.list.response"
    case fileDownloadRequest = "file.download.request"
    case fileDownloadMeta = "file.download.meta"
    case fileUploadInit = "file.upload.init"
    case fileUploadComplete = "file.upload.complete"
    case fileAction = "file.action"

    // WebRTC Signaling (optional P2P upgrade path)
    case rtcOffer = "rtc.offer"
    case rtcAnswer = "rtc.answer"
    case rtcIce = "rtc.ice"
}

// MARK: - Flexible JSON Payload

public struct Payload: Codable, Sendable {
    // Pairing & Auth
    public var pairingCode: String?
    public var deviceId: String?
    public var deviceName: String?
    public var authToken: String?
    public var sessionId: String?
    public var success: Bool?
    public var message: String?
    public var macName: String?
    public var permissions: DevicePermissions?

    // Stream
    public var quality: Int?
    public var maxFps: Int?
    public var scale: Double?
    public var windowId: UInt32?
    public var displayId: UInt32?
    public var seq: UInt32?
    public var windows: [WindowInfo]?

    // Mouse & Keyboard
    public var dx: Double?
    public var dy: Double?
    public var nx: Double?
    public var ny: Double?
    public var button: String? // "left", "right", "middle"
    public var clickCount: Int?
    public var isDown: Bool?
    public var keyCode: Int?
    public var modifiers: [String]?
    public var text: String?

    // Apps
    public var appName: String?
    public var bundleId: String?
    public var pid: Int32?
    public var action: String? // "activate", "minimize", "close", "quit", "forceQuit", "mkdir", "delete"
    public var apps: [AppInfo]?

    // System
    public var stats: SystemStats?
    public var controlType: String? // "volume", "mute", "brightness", "lock", "sleep"
    public var value: Double?
    public var boolValue: Bool?

    // Clipboard
    public var clipboardText: String?

    // Files
    public var path: String?
    public var files: [FileItem]?
    public var transferId: String?
    public var fileName: String?
    public var fileSize: Int64?
    public var sha256: String?

    // WebRTC
    public var sdp: String?
    public var candidate: String?
    public var sdpMid: String?
    public var sdpMLineIndex: Int32?

    public init() {}
}

// MARK: - Domain Models

public struct DevicePermissions: Codable, Sendable, Equatable {
    public var screenView: Bool
    public var inputControl: Bool
    public var fileTransfer: Bool
    public var systemControl: Bool
    public var clipboardSync: Bool

    public init(
        screenView: Bool = true,
        inputControl: Bool = true,
        fileTransfer: Bool = true,
        systemControl: Bool = true,
        clipboardSync: Bool = true
    ) {
        self.screenView = screenView
        self.inputControl = inputControl
        self.fileTransfer = fileTransfer
        self.systemControl = systemControl
        self.clipboardSync = clipboardSync
    }
}

public struct PairedDevice: Codable, Sendable, Identifiable, Equatable {
    public var id: String { deviceId }
    public let deviceId: String
    public var deviceName: String
    public let tokenHash: String
    public let createdAt: Date
    public var lastSeenAt: Date
    public var permissions: DevicePermissions

    public init(
        deviceId: String,
        deviceName: String,
        tokenHash: String,
        createdAt: Date = Date(),
        lastSeenAt: Date = Date(),
        permissions: DevicePermissions = DevicePermissions()
    ) {
        self.deviceId = deviceId
        self.deviceName = deviceName
        self.tokenHash = tokenHash
        self.createdAt = createdAt
        self.lastSeenAt = lastSeenAt
        self.permissions = permissions
    }
}

public struct WindowInfo: Codable, Sendable, Identifiable {
    public var id: UInt32 { windowId }
    public let windowId: UInt32
    public let title: String
    public let ownerName: String
    public let width: Int
    public let height: Int
}

public struct AppInfo: Codable, Sendable, Identifiable {
    public var id: String { "\(pid)-\(bundleId ?? name)" }
    public let pid: Int32
    public let name: String
    public let bundleId: String?
    public let isActive: Bool
    public let isHidden: Bool
}

public struct SystemStats: Codable, Sendable {
    public let cpuUsagePercent: Double
    public let ramUsedBytes: UInt64
    public let ramTotalBytes: UInt64
    public let diskUsedBytes: UInt64
    public let diskTotalBytes: UInt64
    public let batteryPercent: Int?
    public let isCharging: Bool?
    public let volumePercent: Double
    public let isMuted: Bool
    public let brightnessPercent: Double?
    public let hostName: String
    public let uptimeSeconds: TimeInterval
}

public struct FileItem: Codable, Sendable, Identifiable {
    public var id: String { path }
    public let name: String
    public let path: String
    public let isDirectory: Bool
    public let size: Int64
    public let modifiedAt: Int64
}

// MARK: - Binary Frame Framing

public enum BinaryFrameType: UInt8, Sendable {
    case screenFrame = 0x01
    case fileChunk = 0x02
}

public enum BinaryFrameCodec {
    /// Encodes a screen frame:
    /// [1B type=0x01][4B width BE][4B height BE][4B seq BE][8B timestampMs BE][payload]
    public static func encodeScreenFrame(
        width: UInt32,
        height: UInt32,
        seq: UInt32,
        timestampMs: UInt64,
        jpegData: Data
    ) -> Data {
        var data = Data(capacity: 21 + jpegData.count)
        data.append(BinaryFrameType.screenFrame.rawValue)
        var w = width.bigEndian
        var h = height.bigEndian
        var s = seq.bigEndian
        var ts = timestampMs.bigEndian
        data.append(Data(bytes: &w, count: 4))
        data.append(Data(bytes: &h, count: 4))
        data.append(Data(bytes: &s, count: 4))
        data.append(Data(bytes: &ts, count: 8))
        data.append(jpegData)
        return data
    }

    /// Encodes a file chunk:
    /// [1B type=0x02][16B transferUUID][8B offset BE][4B length BE][payload]
    public static func encodeFileChunk(
        transferId: UUID,
        offset: UInt64,
        chunk: Data
    ) -> Data {
        var data = Data(capacity: 29 + chunk.count)
        data.append(BinaryFrameType.fileChunk.rawValue)
        var uuidBytes = transferId.uuid
        withUnsafeBytes(of: &uuidBytes) { data.append(contentsOf: $0) }
        var off = offset.bigEndian
        var len = UInt32(chunk.count).bigEndian
        data.append(Data(bytes: &off, count: 8))
        data.append(Data(bytes: &len, count: 4))
        data.append(chunk)
        return data
    }

    public static func decodeFileChunk(_ data: Data) -> (transferId: UUID, offset: UInt64, payload: Data)? {
        guard data.count >= 29, data[data.startIndex] == BinaryFrameType.fileChunk.rawValue else {
            return nil
        }
        let s = data.startIndex
        let uuidData = data[(s + 1)..<(s + 17)]
        var uuidTuple: uuid_t = (0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0)
        _ = withUnsafeMutableBytes(of: &uuidTuple) { uuidData.copyBytes(to: $0) }
        let transferId = UUID(uuid: uuidTuple)

        let offset = data[(s + 17)..<(s + 25)].withUnsafeBytes { $0.loadUnaligned(as: UInt64.self).bigEndian }
        let length = data[(s + 25)..<(s + 29)].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).bigEndian }
        let payloadStart = s + 29
        let payloadEnd = payloadStart + Int(length)
        guard data.count >= payloadEnd else { return nil }
        return (transferId, offset, Data(data[payloadStart..<payloadEnd]))
    }
}
