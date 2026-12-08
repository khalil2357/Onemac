import Foundation
import AppKit
import Darwin

public enum PortActionError: Error, LocalizedError, Equatable {
    case protectedSystemProcess(String)
    case selfProcessProtected
    case permissionDenied(String)
    case terminationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .protectedSystemProcess(let name):
            return "Blocked: \(name) is a critical macOS system process and cannot be terminated here."
        case .selfProcessProtected:
            return "Blocked: OneMac cannot terminate its own process."
        case .permissionDenied(let name):
            return "Permission denied terminating \(name) (owned by another user or protected by macOS)."
        case .terminationFailed(let msg):
            return msg
        }
    }
}

private struct ProcessMetadata {
    let appName: String
    let bundleId: String?
    let executablePath: String?
    let icon: NSImage
    let isSystemProtected: Bool
    let isSelfProcess: Bool
}

public enum PortManagerService {
    private static let criticalSystemProcessNames: Set<String> = [
        "kernel_task",
        "launchd",
        "WindowServer",
        "WindowManager",
        "loginwindow",
        "Finder",
        "Dock",
        "SystemUIServer",
        "ControlCenter",
        "ControlCe",
        "mds",
        "mds_stores",
        "mdworker_shared",
        "sharingd",
        "identityservicesd",
        "bluetoothd",
        "rapportd",
        "UserEventAgent",
        "coreaudiod",
        "notifyd",
        "syslogd",
        "diskarbitrationd",
        "securityd",
        "trustd",
        "tccd",
        "configd",
        "mDNSResponder",
        "airportd",
        "wifid",
        "fseventsd",
        "powerd",
        "opendirectoryd",
        "distnoted",
        "cfprefsd",
        "lsd"
    ]

    private static let protectedSystemPathPrefixes: [String] = [
        "/System/",
        "/usr/libexec/",
        "/usr/sbin/",
        "/sbin/"
    ]

    public static func listPorts(includeAllStates: Bool = false) -> [PortEntry] {
        var args = ["-nP"]
        if includeAllStates {
            args.append(contentsOf: ["-iTCP", "-iUDP"])
        } else {
            args.append(contentsOf: ["-iTCP", "-sTCP:LISTEN", "-iUDP"])
        }
        args.append(contentsOf: ["-F", "pcnPtT"])

        guard let output = runLsof(arguments: args) else {
            return []
        }

        var metadataCache: [Int32: ProcessMetadata] = [:]

        var rawEntries = parseLsofFieldOutput(output)
        if !includeAllStates {
            // Keep listening TCP ports and bound UDP ports (port > 0)
            rawEntries = rawEntries.filter { raw in
                if raw.port <= 0 { return false }
                if raw.proto == "TCP" {
                    return raw.state.uppercased() == "LISTEN"
                }
                return true
            }
        } else {
            rawEntries = rawEntries.filter { $0.port > 0 }
        }

        var entries: [PortEntry] = []
        var seenIds = Set<String>()

        for raw in rawEntries {
            let meta: ProcessMetadata
            if let cached = metadataCache[raw.pid] {
                meta = cached
            } else {
                meta = resolveProcessMetadata(
                    pid: raw.pid,
                    processName: raw.command,
                    runningApp: nil
                )
                metadataCache[raw.pid] = meta
            }

            let entry = PortEntry(
                port: raw.port,
                portProtocol: raw.proto,
                state: raw.state.isEmpty ? (raw.proto == "UDP" ? "ACTIVE" : "OPEN") : raw.state,
                localAddress: raw.localAddress,
                ipVersion: raw.ipVersion,
                pid: raw.pid,
                processName: raw.command,
                applicationName: meta.appName,
                bundleId: meta.bundleId,
                executablePath: meta.executablePath,
                appIcon: meta.icon,
                isSystemProtected: meta.isSystemProtected,
                isSelfProcess: meta.isSelfProcess
            )

            if !seenIds.contains(entry.id) {
                seenIds.insert(entry.id)
                entries.append(entry)
            }
        }

        return entries.sorted {
            if $0.port != $1.port { return $0.port < $1.port }
            return $0.processName.localizedCaseInsensitiveCompare($1.processName) == .orderedAscending
        }
    }

    // MARK: - Termination

    public static func terminateProcess(pid: Int32, processName: String, force: Bool = false) throws {
        if pid <= 1 {
            throw PortActionError.protectedSystemProcess(processName)
        }
        if pid == getpid() {
            throw PortActionError.selfProcessProtected
        }

        let execPath = resolveExecutablePath(pid: pid)
        let runningApp = NSRunningApplication(processIdentifier: pid)
        let uid = processUID(pid: pid)

        if isProtectedSystemProcess(
            pid: pid,
            processName: processName,
            executablePath: execPath,
            bundleId: runningApp?.bundleIdentifier,
            uid: uid
        ) {
            throw PortActionError.protectedSystemProcess(processName)
        }

        if let app = runningApp {
            let ok = force ? app.forceTerminate() : app.terminate()
            if ok { return }
        }

        let sig = force ? SIGKILL : SIGTERM
        if Darwin.kill(pid, sig) != 0 {
            let err = errno
            if err == EPERM {
                throw PortActionError.permissionDenied(processName)
            }
            throw PortActionError.terminationFailed(String(cString: strerror(err)))
        }
    }

    public static func isProtectedSystemProcess(
        pid: Int32,
        processName: String,
        executablePath: String?,
        bundleId: String?,
        uid: uid_t?
    ) -> Bool {
        if pid <= 1 { return true }
        if criticalSystemProcessNames.contains(processName) { return true }
        if let uid, uid == 0 { return true }
        if let bundleId, bundleId.hasPrefix("com.apple.") { return true }
        if let path = executablePath {
            if protectedSystemPathPrefixes.contains(where: { path.hasPrefix($0) }) {
                return true
            }
        }
        return false
    }

    // MARK: - lsof Parsing (testable pure helper)

    public struct RawLsofSocket: Sendable {
        public let pid: Int32
        public let command: String
        public let proto: String
        public let ipVersion: String
        public let localAddress: String
        public let port: Int
        public let state: String
    }

    public static func parseLsofFieldOutput(_ output: String) -> [RawLsofSocket] {
        var results: [RawLsofSocket] = []

        var currentPid: Int32 = 0
        var currentCommand: String = ""
        var currentProto: String = ""
        var currentType: String = "IPv4"
        var currentName: String = ""
        var currentState: String = ""
        var hasFdRecord = false

        func flushSocket() {
            guard hasFdRecord, currentPid > 0, !currentName.isEmpty,
                  currentProto == "TCP" || currentProto == "UDP" else {
                return
            }
            if let parsed = parseEndpoint(currentName) {
                results.append(
                    RawLsofSocket(
                        pid: currentPid,
                        command: currentCommand,
                        proto: currentProto,
                        ipVersion: currentType,
                        localAddress: parsed.address,
                        port: parsed.port,
                        state: currentState
                    )
                )
            }
        }

        for line in output.split(whereSeparator: \.isNewline) {
            guard let prefix = line.first else { continue }
            let value = String(line.dropFirst())
            switch prefix {
            case "p":
                flushSocket()
                hasFdRecord = false
                currentPid = Int32(value) ?? 0
                currentCommand = ""
                currentProto = ""
                currentType = "IPv4"
                currentName = ""
                currentState = ""
            case "c":
                currentCommand = value
            case "f":
                flushSocket()
                hasFdRecord = true
                currentProto = ""
                currentType = "IPv4"
                currentName = ""
                currentState = ""
            case "t":
                currentType = value
            case "P":
                currentProto = value.uppercased()
            case "n":
                currentName = value
            case "T":
                if value.hasPrefix("ST=") {
                    currentState = String(value.dropFirst(3))
                }
            default:
                break
            }
        }
        flushSocket()
        return results
    }

    /// Parses lsof `n` field like `127.0.0.1:3000`, `*:8080`, `[::1]:9842`, or `127.0.0.1:51234->142.250.1.1:443`.
    public static func parseEndpoint(_ raw: String) -> (address: String, port: Int)? {
        let localPart = raw.components(separatedBy: "->").first ?? raw
        guard let colonIdx = localPart.lastIndex(of: ":") else { return nil }
        let host = String(localPart[..<colonIdx])
        let portStr = String(localPart[localPart.index(after: colonIdx)...])
        guard let port = Int(portStr), port > 0 else { return nil }
        let cleanedHost = host.isEmpty ? "*" : host
        return (cleanedHost, port)
    }

    // MARK: - Process Enrichment

    private static func resolveProcessMetadata(
        pid: Int32,
        processName: String,
        runningApp: NSRunningApplication?
    ) -> ProcessMetadata {
        let execPath = resolveExecutablePath(pid: pid)
        let appBundleURL = execPath.flatMap { enclosingAppBundleURL(forExecutablePath: $0) }
        let bundle = appBundleURL.flatMap { Bundle(url: $0) }
        let bundleId = bundle?.bundleIdentifier

        let appName: String
        if let appURL = appBundleURL {
            appName = appURL.deletingPathExtension().lastPathComponent
        } else {
            appName = processName
        }

        let uid = processUID(pid: pid)
        let isSelf = (pid == getpid()) || (bundleId == "com.macremote.agent")
        let isProtected = isProtectedSystemProcess(
            pid: pid,
            processName: processName,
            executablePath: execPath,
            bundleId: bundleId,
            uid: uid
        )

        return ProcessMetadata(
            appName: appName,
            bundleId: bundleId,
            executablePath: execPath,
            icon: NSImage(),
            isSystemProtected: isProtected,
            isSelfProcess: isSelf
        )
    }

    private static func enclosingAppBundleURL(forExecutablePath path: String) -> URL? {
        var url = URL(fileURLWithPath: path)
        while url.path != "/" {
            if url.pathExtension.lowercased() == "app" {
                return url
            }
            url.deleteLastPathComponent()
        }
        return nil
    }

    private static func resolveExecutablePath(pid: Int32) -> String? {
        let bufSize = 4096 // 4 * MAXPATHLEN
        var buffer = [CChar](repeating: 0, count: bufSize)
        let ret = proc_pidpath(pid, &buffer, UInt32(bufSize))
        guard ret > 0 else { return nil }
        let bytes = buffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func processUID(pid: Int32) -> uid_t? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        let ret = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size)
        guard ret == size else { return nil }
        return info.pbi_uid
    }

    private static func runLsof(arguments: [String]) -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        proc.arguments = arguments

        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }
}
