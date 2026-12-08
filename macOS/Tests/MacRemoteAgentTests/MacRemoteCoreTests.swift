import XCTest
import Foundation
import CryptoKit
@testable import MacRemoteCore

final class MacRemoteCoreTests: XCTestCase {

    func testFileChunkRoundTrip() {
        let tid = UUID()
        let payload = Data("Hello MacRemote Chunk!".utf8)
        let encoded = BinaryFrameCodec.encodeFileChunk(transferId: tid, offset: 4096, chunk: payload)
        let decoded = BinaryFrameCodec.decodeFileChunk(encoded)

        XCTAssertNotNil(decoded)
        XCTAssertEqual(decoded?.transferId, tid)
        XCTAssertEqual(decoded?.offset, 4096)
        XCTAssertEqual(decoded?.payload, payload)
    }

    func testPairingAndAuthLifecycle() {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("paired-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let manager = PairingManager(storageURL: tempURL)
        let code = manager.generatePairingCode()

        if code != "000000" {
            XCTAssertNil(manager.completePairing(pairingCode: "000000", deviceId: "dev-1", deviceName: "Pixel"))
        }

        let paired = manager.completePairing(pairingCode: code, deviceId: "dev-1", deviceName: "Pixel 9")
        XCTAssertNotNil(paired)
        let token = paired!.rawToken

        // Reusing same code fails
        XCTAssertNil(manager.completePairing(pairingCode: code, deviceId: "dev-2", deviceName: "Other"))

        // Valid token authenticates
        let authed = manager.authenticate(deviceId: "dev-1", rawToken: token)
        XCTAssertEqual(authed?.deviceName, "Pixel 9")

        // Wrong token fails
        XCTAssertNil(manager.authenticate(deviceId: "dev-1", rawToken: "wrong-token"))

        // Revocation removes device
        manager.revokeDevice(deviceId: "dev-1")
        XCTAssertNil(manager.authenticate(deviceId: "dev-1", rawToken: token))
    }

    func testTLSIdentityGeneration() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tls-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let tls = try TLSIdentityManager.loadOrCreate(storageDirectory: dir)
        XCTAssertEqual(tls.certificateFingerprintSHA256.count, 64)

        let reloaded = try TLSIdentityManager.loadOrCreate(storageDirectory: dir)
        XCTAssertEqual(reloaded.certificateFingerprintSHA256, tls.certificateFingerprintSHA256)
    }

    func testFileTransferSecurityAndStreaming() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("files-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let service = FileTransferService(rootDirectory: root)

        XCTAssertThrowsError(try service.resolveSafeURL(for: "../../etc/passwd"))

        let content = Data("Production MacRemote File Data".utf8)
        let expectedSha = SHA256.hash(data: content).map { String(format: "%02x", $0) }.joined()
        let tid = try service.beginUpload(
            directoryPath: root.path,
            fileName: "test.txt",
            expectedSize: Int64(content.count),
            expectedSha256: expectedSha
        )
        try service.appendUploadChunk(transferId: tid, offset: 0, data: content)
        let saved = try service.finishUpload(transferId: tid)
        XCTAssertTrue(FileManager.default.fileExists(atPath: saved.path))

        let listing = try service.listDirectory(at: root.path)
        XCTAssertTrue(listing.items.contains(where: { $0.name == "test.txt" }))

        var streamedBytes = Data()
        try service.streamFileForDownload(
            path: saved.path,
            chunkSize: 8,
            onMeta: { _, name, size, sha in
                XCTAssertEqual(name, "test.txt")
                XCTAssertEqual(size, Int64(content.count))
                XCTAssertEqual(sha, expectedSha)
            },
            onChunk: { frame in
                if let decoded = BinaryFrameCodec.decodeFileChunk(frame) {
                    streamedBytes.append(decoded.payload)
                }
            }
        )
        XCTAssertEqual(streamedBytes, content)
    }

    func testSystemMonitor() {
        let monitor = SystemMonitor()
        let stats = monitor.collectStats()
        XCTAssertGreaterThan(stats.ramTotalBytes, 0)
        XCTAssertGreaterThan(stats.diskTotalBytes, 0)
        XCTAssertFalse(stats.hostName.isEmpty)
    }
}
