import Foundation
import CryptoKit
import CoreImage
import AppKit

public final class PairingManager: @unchecked Sendable {
    private let lock = NSLock()
    private let storageURL: URL
    private(set) var pairedDevices: [PairedDevice] = []

    private var activePairingCode: String?
    private var pairingCodeExpiresAt: Date?

    public var onDevicesChanged: (@Sendable ([PairedDevice]) -> Void)?

    public init(storageURL: URL? = nil) {
        if let storageURL {
            self.storageURL = storageURL
        } else {
            let dir = FileManager.default
                .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("MacRemoteAgent", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.storageURL = dir.appendingPathComponent("paired_devices.json")
        }
        loadDevices()
    }

    public func generatePairingCode(ttlSeconds: TimeInterval = 300) -> String {
        let code = String(format: "%06d", Int.random(in: 0..<1_000_000))
        lock.lock()
        activePairingCode = code
        pairingCodeExpiresAt = Date().addingTimeInterval(ttlSeconds)
        lock.unlock()
        return code
    }

    public func currentPairingCode() -> String {
        lock.lock()
        defer { lock.unlock() }
        if let code = activePairingCode, let exp = pairingCodeExpiresAt, exp > Date() {
            return code
        }
        let code = String(format: "%06d", Int.random(in: 0..<1_000_000))
        activePairingCode = code
        pairingCodeExpiresAt = Date().addingTimeInterval(300)
        return code
    }

    public func pairingURLString(
        host: String,
        port: UInt16,
        fingerprint: String,
        macName: String
    ) -> String {
        let code = currentPairingCode()
        var components = URLComponents()
        components.scheme = "macremote"
        components.host = "pair"
        components.queryItems = [
            URLQueryItem(name: "host", value: host),
            URLQueryItem(name: "port", value: String(port)),
            URLQueryItem(name: "fp", value: fingerprint),
            URLQueryItem(name: "code", value: code),
            URLQueryItem(name: "name", value: macName)
        ]
        return components.string ?? ""
    }

    public func generateQRCodeImage(from string: String, size: CGFloat = 240) -> NSImage? {
        guard let data = string.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else {
            return nil
        }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }

        let scaleX = size / output.extent.size.width
        let scaleY = size / output.extent.size.height
        let transformed = output.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
        let rep = NSCIImageRep(ciImage: transformed)
        let nsImage = NSImage(size: rep.size)
        nsImage.addRepresentation(rep)
        return nsImage
    }

    /// Verifies pairing code, issues a 256-bit auth token, stores device, and invalidates the one-time code.
    public func completePairing(
        pairingCode: String,
        deviceId: String,
        deviceName: String
    ) -> (device: PairedDevice, rawToken: String)? {
        lock.lock()
        guard let expected = activePairingCode,
              let exp = pairingCodeExpiresAt,
              exp > Date(),
              constantTimeEquals(pairingCode, expected) else {
            lock.unlock()
            return nil
        }
        activePairingCode = nil
        pairingCodeExpiresAt = nil
        lock.unlock()

        let rawToken = generateRandomToken()
        let tokenHash = sha256Hex(rawToken)
        let device = PairedDevice(
            deviceId: deviceId,
            deviceName: deviceName,
            tokenHash: tokenHash,
            createdAt: Date(),
            lastSeenAt: Date(),
            permissions: DevicePermissions()
        )

        lock.lock()
        pairedDevices.removeAll { $0.deviceId == deviceId }
        pairedDevices.append(device)
        let snapshot = pairedDevices
        lock.unlock()

        saveDevices(snapshot)
        onDevicesChanged?(snapshot)
        return (device, rawToken)
    }

    public func authenticate(deviceId: String, rawToken: String) -> PairedDevice? {
        let hash = sha256Hex(rawToken)
        lock.lock()
        defer { lock.unlock() }
        guard let idx = pairedDevices.firstIndex(where: { $0.deviceId == deviceId }) else {
            return nil
        }
        guard constantTimeEquals(pairedDevices[idx].tokenHash, hash) else {
            return nil
        }
        pairedDevices[idx].lastSeenAt = Date()
        let updated = pairedDevices[idx]
        let snapshot = pairedDevices
        saveDevices(snapshot)
        return updated
    }

    public func listDevices() -> [PairedDevice] {
        lock.lock()
        defer { lock.unlock() }
        return pairedDevices
    }

    public func revokeDevice(deviceId: String) {
        lock.lock()
        pairedDevices.removeAll { $0.deviceId == deviceId }
        let snapshot = pairedDevices
        lock.unlock()
        saveDevices(snapshot)
        onDevicesChanged?(snapshot)
    }

    public func updatePermissions(deviceId: String, permissions: DevicePermissions) {
        lock.lock()
        if let idx = pairedDevices.firstIndex(where: { $0.deviceId == deviceId }) {
            pairedDevices[idx].permissions = permissions
        }
        let snapshot = pairedDevices
        lock.unlock()
        saveDevices(snapshot)
        onDevicesChanged?(snapshot)
    }

    private func loadDevices() {
        guard let data = try? Data(contentsOf: storageURL),
              let decoded = try? JSONDecoder().decode([PairedDevice].self, from: data) else {
            return
        }
        lock.lock()
        pairedDevices = decoded
        lock.unlock()
    }

    private func saveDevices(_ devices: [PairedDevice]) {
        if let data = try? JSONEncoder().encode(devices) {
            try? data.write(to: storageURL, options: .atomic)
        }
    }

    private func generateRandomToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64EncodedString()
    }

    private func sha256Hex(_ input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let aBytes = Array(a.utf8)
        let bBytes = Array(b.utf8)
        guard aBytes.count == bBytes.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<aBytes.count {
            diff |= aBytes[i] ^ bBytes[i]
        }
        return diff == 0
    }
}
