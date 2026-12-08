import Foundation
import AppKit

public enum PortProtocolFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "All"
    case tcp = "TCP"
    case udp = "UDP"

    public var id: String { rawValue }
}

public enum PortStateFilter: String, CaseIterable, Identifiable, Sendable {
    case listening = "Listening"
    case allActive = "All Active"

    public var id: String { rawValue }
}

public enum PortSortOrder: String, CaseIterable, Identifiable, Sendable {
    case portAsc = "Port (Low–High)"
    case portDesc = "Port (High–Low)"
    case processAsc = "Process A–Z"
    case pidAsc = "PID"

    public var id: String { rawValue }
}

public struct PortEntry: Identifiable, Equatable, @unchecked Sendable {
    public let id: String
    public let port: Int
    public let portProtocol: String // "TCP" or "UDP"
    public let state: String        // "LISTEN", "ESTABLISHED", "ACTIVE"
    public let localAddress: String
    public let ipVersion: String    // "IPv4" or "IPv6"
    public let pid: Int32
    public let processName: String
    public let applicationName: String
    public let bundleId: String?
    public let executablePath: String?
    public let appIcon: NSImage
    public let isSystemProtected: Bool
    public let isSelfProcess: Bool

    public static func == (lhs: PortEntry, rhs: PortEntry) -> Bool {
        lhs.id == rhs.id
            && lhs.port == rhs.port
            && lhs.portProtocol == rhs.portProtocol
            && lhs.state == rhs.state
            && lhs.localAddress == rhs.localAddress
            && lhs.pid == rhs.pid
            && lhs.processName == rhs.processName
            && lhs.applicationName == rhs.applicationName
            && lhs.isSystemProtected == rhs.isSystemProtected
    }

    public init(
        port: Int,
        portProtocol: String,
        state: String,
        localAddress: String,
        ipVersion: String,
        pid: Int32,
        processName: String,
        applicationName: String,
        bundleId: String?,
        executablePath: String?,
        appIcon: NSImage,
        isSystemProtected: Bool,
        isSelfProcess: Bool
    ) {
        self.id = "\(pid)-\(portProtocol)-\(ipVersion)-\(localAddress)-\(port)-\(state)"
        self.port = port
        self.portProtocol = portProtocol
        self.state = state
        self.localAddress = localAddress
        self.ipVersion = ipVersion
        self.pid = pid
        self.processName = processName
        self.applicationName = applicationName
        self.bundleId = bundleId
        self.executablePath = executablePath
        self.appIcon = appIcon
        self.isSystemProtected = isSystemProtected
        self.isSelfProcess = isSelfProcess
    }
}
