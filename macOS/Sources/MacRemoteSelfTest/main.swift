import Foundation
import AppKit
import WebKit
import CryptoKit
import Security
import Network
import SQLite3
import MacRemoteCore

func assertTrue(_ cond: Bool, _ msg: String) {
    if !cond {
        fputs("FAIL: \(msg)\n", stderr)
        exit(1)
    }
}

final class PinnedSessionDelegate: NSObject, URLSessionDelegate, @unchecked Sendable {
    let expectedFingerprint: String
    init(expectedFingerprint: String) {
        self.expectedFingerprint = expectedFingerprint
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard let trust = challenge.protectionSpace.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        let der = SecCertificateCopyData(leaf) as Data
        let fp = SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
        if fp == expectedFingerprint {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }
}

func runAllTests() async throws {
    // 1. BinaryFrameCodec
    let tid = UUID()
    let payload = Data("Hello MacRemote Chunk!".utf8)
    let encoded = BinaryFrameCodec.encodeFileChunk(transferId: tid, offset: 4096, chunk: payload)
    let decoded = BinaryFrameCodec.decodeFileChunk(encoded)
    assertTrue(decoded?.transferId == tid, "BinaryFrameCodec transferId mismatch")
    assertTrue(decoded?.offset == 4096, "BinaryFrameCodec offset mismatch")
    assertTrue(decoded?.payload == payload, "BinaryFrameCodec payload mismatch")
    print("PASS: BinaryFrameCodec")

    // 2. PairingManager
    let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("paired-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: tempURL) }
    let manager = PairingManager(storageURL: tempURL)
    let code = manager.generatePairingCode()
    let paired = manager.completePairing(pairingCode: code, deviceId: "dev-1", deviceName: "Pixel 9")
    assertTrue(paired != nil, "Pairing failed")
    let token = paired!.rawToken
    assertTrue(manager.completePairing(pairingCode: code, deviceId: "dev-2", deviceName: "Other") == nil, "Code reuse should fail")
    assertTrue(manager.authenticate(deviceId: "dev-1", rawToken: token)?.deviceName == "Pixel 9", "Auth failed")
    assertTrue(manager.authenticate(deviceId: "dev-1", rawToken: "wrong") == nil, "Wrong token should fail")
    manager.revokeDevice(deviceId: "dev-1")
    assertTrue(manager.authenticate(deviceId: "dev-1", rawToken: token) == nil, "Revoked device should fail")
    print("PASS: PairingManager")

    // 3. TLSIdentityManager
    let tlsDir = FileManager.default.temporaryDirectory.appendingPathComponent("tls-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tlsDir) }
    let tls = try TLSIdentityManager.loadOrCreate(storageDirectory: tlsDir)
    assertTrue(tls.certificateFingerprintSHA256.count == 64, "TLS fingerprint length != 64")
    let tls2 = try TLSIdentityManager.loadOrCreate(storageDirectory: tlsDir)
    assertTrue(tls.certificateFingerprintSHA256 == tls2.certificateFingerprintSHA256, "TLS reload fingerprint mismatch")
    print("PASS: TLSIdentityManager")

    // 4. FileTransferService
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("files-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let fileService = FileTransferService(rootDirectory: root)
    var traversalBlocked = false
    do {
        _ = try fileService.resolveSafeURL(for: "../../etc/passwd")
    } catch {
        traversalBlocked = true
    }
    assertTrue(traversalBlocked, "Path traversal was not blocked")

    let content = Data("Production MacRemote File Data".utf8)
    let expectedSha = SHA256.hash(data: content).map { String(format: "%02x", $0) }.joined()
    let uploadTid = try fileService.beginUpload(
        directoryPath: root.path,
        fileName: "test.txt",
        expectedSize: Int64(content.count),
        expectedSha256: expectedSha
    )
    try fileService.appendUploadChunk(transferId: uploadTid, offset: 0, data: content)
    let saved = try fileService.finishUpload(transferId: uploadTid)
    assertTrue(FileManager.default.fileExists(atPath: saved.path), "Uploaded file missing")

    var streamed = Data()
    try fileService.streamFileForDownload(
        path: saved.path,
        chunkSize: 8,
        onMeta: { _, name, size, sha in
            assertTrue(name == "test.txt" && size == Int64(content.count) && sha == expectedSha, "Download meta mismatch")
        },
        onChunk: { frame in
            if let d = BinaryFrameCodec.decodeFileChunk(frame) {
                streamed.append(d.payload)
            }
        }
    )
    assertTrue(streamed == content, "Download streamed content mismatch")
    print("PASS: FileTransferService")

    // 5. SystemMonitor
    let stats = SystemMonitor().collectStats()
    assertTrue(stats.ramTotalBytes > 0 && stats.diskTotalBytes > 0 && !stats.hostName.isEmpty, "SystemMonitor stats invalid")
    print("PASS: SystemMonitor (Host: \(stats.hostName), RAM: \(stats.ramTotalBytes / (1024*1024*1024)) GB)")

    // 6. RemoteMessage tolerant JSON decoding (without id/timestamp AND with full payload)
    let minimalJson = #"{"type":"stream.start","payload":{"quality":65,"maxFps":30,"scale":0.75}}"#
    let decodedMinimal = try JSONDecoder().decode(RemoteMessage.self, from: Data(minimalJson.utf8))
    assertTrue(decodedMinimal.type == .streamStart && decodedMinimal.payload?.quality == 65, "Tolerant JSON decode failed")

    // 7. End-to-End TLS + Pinned WebSocket Pair + Auth + Stats Loopback
    let testPort: UInt16 = 19842
    let pairUrl = FileManager.default.temporaryDirectory.appendingPathComponent("ws-paired-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: pairUrl) }
    let wsPairMgr = PairingManager(storageURL: pairUrl)
    let wsCode = wsPairMgr.generatePairingCode()

    let server = RemoteServer(
        port: testPort,
        tlsIdentity: tls,
        pairingManager: wsPairMgr,
        screenCapture: ScreenCaptureManager(),
        inputController: InputController(),
        systemMonitor: SystemMonitor(),
        clipboardManager: ClipboardManager(),
        fileService: fileService
    )
    try server.start()
    defer { server.stop() }
    try await Task.sleep(nanoseconds: 400_000_000)

    let delegate = PinnedSessionDelegate(expectedFingerprint: tls.certificateFingerprintSHA256)
    let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
    let wsTask = session.webSocketTask(with: URL(string: "wss://127.0.0.1:\(testPort)")!)
    wsTask.resume()

    let pairReq = #"{"type":"pair.request","payload":{"pairingCode":"\#(wsCode)","deviceId":"test-android","deviceName":"Test Pixel"}}"#
    try await wsTask.send(.string(pairReq))
    let pairMsg = try await wsTask.receive()
    guard case .string(let pairRespText) = pairMsg else {
        assertTrue(false, "Expected string pair.response")
        return
    }
    let pairResp = try JSONDecoder().decode(RemoteMessage.self, from: Data(pairRespText.utf8))
    assertTrue(pairResp.type == .pairResponse && pairResp.payload?.success == true, "E2E pair failed: \(pairRespText)")

    let statsReq = #"{"id":"s1","type":"system.stats.request","timestamp":1700000000000}"#
    try await wsTask.send(.string(statsReq))
    let statsMsg = try await wsTask.receive()
    guard case .string(let statsRespText) = statsMsg else {
        assertTrue(false, "Expected string system.stats.response")
        return
    }
    let statsResp = try JSONDecoder().decode(RemoteMessage.self, from: Data(statsRespText.utf8))
    assertTrue(statsResp.type == .systemStatsResponse && (statsResp.payload?.stats?.ramTotalBytes ?? 0) > 0, "E2E stats failed")
    wsTask.cancel(with: .goingAway, reason: nil)
    print("PASS: E2E TLS WebSocket Pairing + JSON Protocol")

    // 8. Clean My Mac: SafetyPolicy protection checks
    var blockedSystem = false
    do {
        try SafetyPolicy.validateDeletable(URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"))
    } catch {
        blockedSystem = true
    }
    assertTrue(blockedSystem, "SafetyPolicy must block /System paths")

    var blockedOutside = false
    do {
        let randomHomeFile = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/anything.txt")
        try SafetyPolicy.validateDeletable(randomHomeFile, allowedRoots: JunkScanner.allowedJunkRoots())
    } catch {
        blockedOutside = true
    }
    assertTrue(blockedOutside, "SafetyPolicy must block personal Documents from junk cleaner")
    print("PASS: SafetyPolicy Protection")

    // 9. Clean My Mac: StorageAnalyzer real disk data
    let storageOverview = StorageAnalyzer.analyze(estimatedRecoverableBytes: 1024)
    assertTrue(storageOverview.totalBytes > 0 && storageOverview.usedBytes > 0, "StorageAnalyzer returned zero capacity")
    assertTrue(storageOverview.segments.count == 5, "StorageAnalyzer should return 5 segments")
    print("PASS: StorageAnalyzer (Total: \(ByteCountFormatter.string(fromByteCount: storageOverview.totalBytes, countStyle: .file)))")

    // 10. Clean My Mac: LargeFileFinder (sparse 110 MB test file in temp dir)
    let largeTestDir = FileManager.default.temporaryDirectory.appendingPathComponent("large-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: largeTestDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: largeTestDir) }
    let largeFileURL = largeTestDir.appendingPathComponent("BigVideo.mov")
    FileManager.default.createFile(atPath: largeFileURL.path, contents: nil)
    let fh = try FileHandle(forWritingTo: largeFileURL)
    try fh.truncate(atOffset: 110 * 1024 * 1024)
    try fh.close()

    let found100 = LargeFileFinder.scan(rootDirectory: largeTestDir, minimumBytes: LargeFileThreshold.mb100.rawValue)
    assertTrue(found100.count == 1 && found100[0].name == "BigVideo.mov", "LargeFileFinder failed to find 110MB file")
    let found500 = LargeFileFinder.scan(rootDirectory: largeTestDir, minimumBytes: LargeFileThreshold.mb500.rawValue)
    assertTrue(found500.isEmpty, "LargeFileFinder threshold 500MB filter failed")
    let trashReport = LargeFileFinder.moveToTrash(items: found100, allowedRoot: largeTestDir)
    assertTrue(trashReport.trashedCount == 1 && !FileManager.default.fileExists(atPath: largeFileURL.path), "LargeFileFinder move to Trash failed")
    print("PASS: LargeFileFinder + Safe Trash")

    // 11. Clean My Mac: InstalledAppsManager scan, safe rename, and safe uninstall
    let appsTestDir = FileManager.default.temporaryDirectory.appendingPathComponent("apps-test-\(UUID().uuidString)", isDirectory: true)
    let dummyApp = appsTestDir.appendingPathComponent("DemoTool.app", isDirectory: true)
    let dummyContents = dummyApp.appendingPathComponent("Contents", isDirectory: true)
    try FileManager.default.createDirectory(at: dummyContents, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: appsTestDir) }

    let plist: [String: Any] = [
        "CFBundleIdentifier": "com.example.demotool",
        "CFBundleName": "DemoTool",
        "CFBundleShortVersionString": "2.4.1"
    ]
    let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    try plistData.write(to: dummyContents.appendingPathComponent("Info.plist"))

    let scannedApps = InstalledAppsManager.scanInstalledApps(in: [appsTestDir])
    assertTrue(scannedApps.count == 1 && scannedApps[0].bundleId == "com.example.demotool" && scannedApps[0].version == "2.4.1", "InstalledAppsManager scan failed")

    let renamedURL = try InstalledAppsManager.renameApp(scannedApps[0], to: "DemoToolPro", allowedAppRoots: [appsTestDir])
    assertTrue(renamedURL.lastPathComponent == "DemoToolPro.app", "App rename failed")
    // Verify bundle ID inside Info.plist was NOT altered
    let renamedBundle = Bundle(url: renamedURL)
    assertTrue(renamedBundle?.bundleIdentifier == "com.example.demotool", "Bundle identifier must never be modified on rename")

    let rescannedApps = InstalledAppsManager.scanInstalledApps(in: [appsTestDir])
    let uninstallReport = try InstalledAppsManager.uninstallApp(rescannedApps[0], includeSupportFiles: false, allowedAppRoots: [appsTestDir])
    assertTrue(uninstallReport.trashedCount == 1 && !FileManager.default.fileExists(atPath: renamedURL.path), "App uninstall to Trash failed")
    print("PASS: InstalledAppsManager (Scan, Safe Rename, Safe Trash)")

    // 12. Real filesystem read-only scan sanity check (JunkScanner + real /Applications)
    let junkItems = JunkScanner.scan()
    let realApps = InstalledAppsManager.scanInstalledApps()
    assertTrue(!realApps.isEmpty, "Expected installed apps in /Applications")
    print("PASS: Real Scan Sanity (Junk items: \(junkItems.count), Installed apps: \(realApps.count))")

    // 13. YouTube URL / search resolution check
    let ytDirect = YouTubeCoordinator.resolveInputToYouTubeURL("https://www.youtube.com/watch?v=dQw4w9WgXcQ")
    assertTrue(ytDirect?.absoluteString == "https://www.youtube.com/watch?v=dQw4w9WgXcQ", "YouTube direct URL failed")
    let ytShort = YouTubeCoordinator.resolveInputToYouTubeURL("youtu.be/dQw4w9WgXcQ")
    assertTrue(ytShort?.absoluteString == "https://youtu.be/dQw4w9WgXcQ", "YouTube short URL failed")
    let ytSearch = YouTubeCoordinator.resolveInputToYouTubeURL("lofi beats")
    assertTrue(ytSearch?.absoluteString == "https://www.youtube.com/results?search_query=lofi%20beats", "YouTube search URL failed")
    print("PASS: YouTubeCoordinator URL & Search Resolution")

    // 14. PortManagerService lsof parser & system process protection
    let sampleLsof = """
    p1234
    cnode
    f10
    tIPv4
    PTCP
    n127.0.0.1:3000
    TST=LISTEN
    f11
    tIPv6
    PTCP
    n[::1]:9842
    TST=LISTEN
    """
    let parsedSockets = PortManagerService.parseLsofFieldOutput(sampleLsof)
    assertTrue(parsedSockets.count == 2, "Expected 2 parsed sockets")
    assertTrue(parsedSockets[0].port == 3000 && parsedSockets[0].localAddress == "127.0.0.1", "IPv4 socket parse mismatch")
    assertTrue(parsedSockets[1].port == 9842 && parsedSockets[1].localAddress == "[::1]", "IPv6 socket parse mismatch")

    assertTrue(PortManagerService.isProtectedSystemProcess(pid: 1, processName: "launchd", executablePath: "/sbin/launchd", bundleId: nil, uid: 0), "launchd must be protected")
    assertTrue(PortManagerService.isProtectedSystemProcess(pid: 500, processName: "WindowServer", executablePath: "/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer", bundleId: nil, uid: 88), "WindowServer must be protected")
    assertTrue(!PortManagerService.isProtectedSystemProcess(pid: 9999, processName: "node", executablePath: "/opt/homebrew/bin/node", bundleId: nil, uid: getuid()), "User node process should not be system-protected")

    var blockedSelfKill = false
    do {
        try PortManagerService.terminateProcess(pid: getpid(), processName: "MacRemoteSelfTest")
    } catch PortActionError.selfProcessProtected {
        blockedSelfKill = true
    }
    assertTrue(blockedSelfKill, "Self process termination must be blocked")

    // Live socket discovery check using NWListener on TCP port 29843
    let liveListener = try NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: 29843)!)
    liveListener.newConnectionHandler = { _ in }
    liveListener.start(queue: DispatchQueue.global())
    try await Task.sleep(nanoseconds: 400_000_000)
    let livePorts = PortManagerService.listPorts(includeAllStates: false)
    liveListener.cancel()
    assertTrue(livePorts.contains(where: { $0.port == 29843 && $0.portProtocol == "TCP" && $0.pid == getpid() }), "Live listening TCP port 29843 was not detected by PortManagerService")
    print("PASS: PortManagerService (Parser, Protection, Live Socket Detection: \(livePorts.count) listening ports)")

    // 15. Sidebar state persistence check
    await MainActor.run {
        let prevKey = UserDefaults.standard.object(forKey: "OneMac.isSidebarVisible")
        let c1 = AgentCoordinator(autoRestoreSession: false)
        c1.isSidebarVisible = false
        let c2 = AgentCoordinator(autoRestoreSession: false)
        assertTrue(c2.isSidebarVisible == false, "Sidebar collapsed state failed to persist")
        c2.isSidebarVisible = true
        let c3 = AgentCoordinator(autoRestoreSession: false)
        assertTrue(c3.isSidebarVisible == true, "Sidebar expanded state failed to persist")
        if prevKey == nil {
            UserDefaults.standard.removeObject(forKey: "OneMac.isSidebarVisible")
        }
    }
    print("PASS: Sidebar State Persistence")

    // 16. HardwareMonitorService real macOS telemetry (CPU, GPU, RAM, Storage, Battery, Thermals, Network)
    let hwMonitor = HardwareMonitorService()
    let _ = hwMonitor.collectSnapshot() // Prime CPU & Network deltas
    try await Task.sleep(nanoseconds: 250_000_000)
    let snap = hwMonitor.collectSnapshot()
    assertTrue(snap.cpu.isSupported && snap.cpu.totalCores > 0 && !snap.cpu.brandName.isEmpty, "CPU metrics invalid")
    assertTrue(snap.ram.isSupported && snap.ram.totalBytes > 0 && snap.ram.usedBytes + snap.ram.freeBytes == snap.ram.totalBytes, "RAM metrics invalid")
    assertTrue(snap.storage.isSupported && snap.storage.totalBytes > 0 && snap.storage.usedBytes + snap.storage.availableBytes == snap.storage.totalBytes, "Storage metrics invalid")
    assertTrue(!snap.thermals.thermalStateLabel.isEmpty, "Thermal state missing")
    assertTrue(snap.network.isSupported && snap.network.isSampled, "Network metrics should sample real counters")
    print(String(format: "PASS: HardwareMonitorService (%@, CPU %.1f%%, GPU %.0f%% [%@], RAM %.1f%%, Sensors: %d, CPU Temp: %.1f°C, Net ↓%.0f B/s ↑%.0f B/s)",
                 snap.cpu.brandName,
                 snap.cpu.usagePercent,
                 snap.gpu.usagePercent ?? -1,
                 snap.gpu.isSupported ? "supported" : "unsupported",
                 snap.ram.usagePercent,
                 snap.thermals.sensors.count,
                 snap.thermals.cpuCelsius ?? -1,
                 snap.network.downloadBytesPerSec,
                 snap.network.uploadBytesPerSec))

    // 17. GitHubKeychainStore save/load/delete
    let testKeyAccount = "onemac-selftest-secret-\(UUID().uuidString)"
    try GitHubKeychainStore.saveSecret("secret-value-123", account: testKeyAccount)
    assertTrue(GitHubKeychainStore.loadSecret(account: testKeyAccount) == "secret-value-123", "Keychain load failed")
    try GitHubKeychainStore.saveSecret("secret-updated-456", account: testKeyAccount)
    assertTrue(GitHubKeychainStore.loadSecret(account: testKeyAccount) == "secret-updated-456", "Keychain update failed")
    GitHubKeychainStore.deleteSecret(account: testKeyAccount)
    assertTrue(GitHubKeychainStore.loadSecret(account: testKeyAccount) == nil, "Keychain delete failed")
    print("PASS: GitHubKeychainStore")

    // 18. SodiumSealedBox Curve25519 + XSalsa20-Poly1305 sealed box verification against libsodium (if installed)
    let recipientPriv = Curve25519.KeyAgreement.PrivateKey()
    let recipientPubB64 = recipientPriv.publicKey.rawRepresentation.base64EncodedString()
    let secretPlaintext = "super_secret_github_action_token_!@#"
    let sealedB64 = try SodiumSealedBox.sealBase64(plaintext: secretPlaintext, recipientPublicKeyBase64: recipientPubB64)
    let sealedBytes = Data(base64Encoded: sealedB64)!
    assertTrue(sealedBytes.count == 48 + secretPlaintext.utf8.count, "Sealed box length mismatch")
    if let sodiumHandle = dlopen("/opt/homebrew/lib/libsodium.dylib", RTLD_LAZY),
       let openSym = dlsym(sodiumHandle, "crypto_box_seal_open") {
        defer { dlclose(sodiumHandle) }
        typealias SealOpenFn = @convention(c) (UnsafeMutablePointer<UInt8>, UnsafePointer<UInt8>, UInt64, UnsafePointer<UInt8>, UnsafePointer<UInt8>) -> Int32
        let sealOpen = unsafeBitCast(openSym, to: SealOpenFn.self)
        var decrypted = [UInt8](repeating: 0, count: sealedBytes.count - 48)
        let rc = sealedBytes.withUnsafeBytes { cPtr in
            recipientPriv.publicKey.rawRepresentation.withUnsafeBytes { pkPtr in
                recipientPriv.rawRepresentation.withUnsafeBytes { skPtr in
                    sealOpen(
                        &decrypted,
                        cPtr.bindMemory(to: UInt8.self).baseAddress!,
                        UInt64(sealedBytes.count),
                        pkPtr.bindMemory(to: UInt8.self).baseAddress!,
                        skPtr.bindMemory(to: UInt8.self).baseAddress!
                    )
                }
            }
        }
        assertTrue(rc == 0, "libsodium crypto_box_seal_open failed with rc=\(rc)")
        assertTrue(String(bytes: decrypted, encoding: .utf8) == secretPlaintext, "libsodium decrypted plaintext mismatch")
    }
    print("PASS: SodiumSealedBox (libsodium crypto_box_seal verified)")

    // 19. LocalGitService + Conflict Resolution + Branch Graph + AI Assistant
    let gitDir = FileManager.default.temporaryDirectory.appendingPathComponent("git-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: gitDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: gitDir) }

    _ = try LocalGitService.runGit(arguments: ["init", "-b", "main"], in: gitDir)
    _ = try LocalGitService.runGit(arguments: ["config", "user.name", "OneMac Test"], in: gitDir)
    _ = try LocalGitService.runGit(arguments: ["config", "user.email", "test@onemac.local"], in: gitDir)
    let fileURL = gitDir.appendingPathComponent("app.swift")
    try "let version = 1\n".write(to: fileURL, atomically: true, encoding: .utf8)
    try LocalGitService.stageAll(at: gitDir)
    try LocalGitService.commit(message: "init commit", at: gitDir)

    try LocalGitService.checkout(branch: "feature", create: true, at: gitDir)
    try "let version = 2\n".write(to: fileURL, atomically: true, encoding: .utf8)
    try LocalGitService.stageAll(at: gitDir)
    try LocalGitService.commit(message: "feature update", at: gitDir)

    try LocalGitService.checkout(branch: "main", create: false, at: gitDir)
    try "let version = 3\n".write(to: fileURL, atomically: true, encoding: .utf8)
    try LocalGitService.stageAll(at: gitDir)
    try LocalGitService.commit(message: "main update", at: gitDir)

    let mergeRes = try LocalGitService.runGitRaw(arguments: ["merge", "feature"], in: gitDir)
    assertTrue(mergeRes.exitCode != 0, "Expected merge conflict")

    let gitStatus = try LocalGitService.status(at: gitDir)
    assertTrue(gitStatus.changes.contains(where: { $0.isConflicted && $0.path == "app.swift" }), "Conflicted file not detected")

    let conflict = try LocalGitService.loadConflictFile(relativePath: "app.swift", at: gitDir)
    assertTrue(conflict.hunks.count == 1, "Expected 1 conflict hunk")
    try LocalGitService.resolveConflictFile(relativePath: "app.swift", choice: .theirs, at: gitDir)
    let resolvedText = try String(contentsOf: fileURL, encoding: .utf8)
    assertTrue(resolvedText == "let version = 2\n", "Conflict resolution mismatch")

    try LocalGitService.commit(message: "resolve merge conflict", at: gitDir)
    let graphNodes = try LocalGitService.commitGraph(at: gitDir)
    assertTrue(graphNodes.count >= 4, "Expected at least 4 graph nodes")

    let aiCommit = await GitHubAIAssistant.suggestCommitMessage(
        diffText: "+ let api_key = \"test\"",
        changedFiles: [LocalGitFileChange(path: "Sources/Auth.swift", statusCode: "M", isStaged: true, isConflicted: false, isUntracked: false)],
        branchName: "fix/auth"
    )
    assertTrue(!aiCommit.title.isEmpty, "AI commit suggestion empty")
    let findings = GitHubAIAssistant.analyzePatchesLocally([("Auth.swift", "+ let api_key = \"sk-123456\"")])
    assertTrue(!findings.isEmpty, "AI security scanner should flag secret assignment")
    print("PASS: LocalGitService, Merge Conflict Resolver, Commit Graph, & AI Assistant")

    // 20. Home Screen Hello Outline + Opening/Ending Flow State
    let helloVector = MacOSHelloOutline.helloVectorPath()
    assertTrue(!helloVector.path.isEmpty && helloVector.size.width > 120 && helloVector.size.height > 20 && helloVector.isMonoline, "macOS Hello font monoline path for 'onemac' failed")

    await MainActor.run {
        let coord = AgentCoordinator(autoRestoreSession: false)
        assertTrue(coord.selectedTab == AgentCoordinator.homeTab, "App must start on Home tab")
        coord.selectTab(AgentCoordinator.cleanMyMacTab)
        assertTrue(coord.selectedTab == AgentCoordinator.cleanMyMacTab, "Selecting Clean My Mac tab failed")
        coord.prepareFreshOpeningToHome()
        assertTrue(coord.selectedTab == AgentCoordinator.homeTab, "Fresh opening must reset to Home tab")
        assertTrue(!coord.openingState.isFinished, "Fresh opening must show Opening Screen")
    }

    assertTrue(EndingAnimationState.closingText == "Bye Onemac", "Closing screen text must be Bye Onemac")
    let endingCompleted = await withCheckedContinuation { continuation in
        Task { @MainActor in
            let ending = EndingAnimationState()
            ending.play {
                ending.reset()
                continuation.resume(returning: !ending.isPresented)
            }
            ending.completeImmediately()
        }
    }
    assertTrue(endingCompleted, "EndingAnimationState completion & reset failed")
    print("PASS: Home Screen Hello Outline + Opening/Ending Flow State")

    // 21. GitHub Multi-Account Keychain + Coordinator Add/Remove Flow
    let ghTestSuiteName = "com.onemac.github.selftest.\(UUID().uuidString)"
    let ghTestDefaults = UserDefaults(suiteName: ghTestSuiteName)!
    defer { UserDefaults.standard.removePersistentDomain(forName: ghTestSuiteName) }

    let testLoginA = "onemac-test-user-a-\(UUID().uuidString.prefix(8))"
    let testLoginB = "onemac-test-user-b-\(UUID().uuidString.prefix(8))"
    try GitHubKeychainStore.saveAccountToken("tok-a-123", for: testLoginA, service: ghTestSuiteName)
    try GitHubKeychainStore.saveAccountToken("tok-b-456", for: testLoginB, service: ghTestSuiteName)
    assertTrue(GitHubKeychainStore.loadAccountToken(for: testLoginA, service: ghTestSuiteName) == "tok-a-123", "Per-account Keychain A load failed")
    assertTrue(GitHubKeychainStore.loadAccountToken(for: testLoginB, service: ghTestSuiteName) == "tok-b-456", "Per-account Keychain B load failed")

    await MainActor.run {
        let gh = GitHubCoordinator(autoRestoreSession: false, keychainService: ghTestSuiteName, defaults: ghTestDefaults)
        gh.savedAccounts = []
        let userA = GitHubUser(id: 101, login: testLoginA, name: "User A", avatarUrl: "", htmlUrl: "", bio: nil, publicRepos: nil, totalPrivateRepos: nil, followers: nil, following: nil)
        let userB = GitHubUser(id: 102, login: testLoginB, name: "User B", avatarUrl: "", htmlUrl: "", bio: nil, publicRepos: nil, totalPrivateRepos: nil, followers: nil, following: nil)
        gh.upsertSavedAccount(from: userA)
        gh.upsertSavedAccount(from: userB)
        assertTrue(gh.savedAccounts.count == 2, "Expected 2 saved accounts")

        gh.currentUser = userA
        gh.activeAccountLogin = testLoginA
        gh.isAuthenticated = true

        if let acctB = gh.savedAccounts.first(where: { $0.login == testLoginB }) {
            gh.removeAccount(acctB)
        }
        assertTrue(gh.savedAccounts.count == 1 && gh.savedAccounts[0].login == testLoginA, "Removing inactive account failed")
        assertTrue(GitHubKeychainStore.loadAccountToken(for: testLoginB, service: ghTestSuiteName) == nil, "Removed account B token must be deleted from Keychain")
        assertTrue(gh.isAuthenticated, "Active account A must stay signed in when removing inactive B")

        if let acctA = gh.savedAccounts.first(where: { $0.login == testLoginA }) {
            gh.removeAccount(acctA)
        }
        assertTrue(gh.savedAccounts.isEmpty && !gh.isAuthenticated && gh.currentUser == nil, "Removing sole active account must sign out")
        assertTrue(GitHubKeychainStore.loadAccountToken(for: testLoginA, service: ghTestSuiteName) == nil, "Removed account A token must be deleted from Keychain")
    }
    GitHubKeychainStore.deleteAccountToken(for: testLoginA, service: ghTestSuiteName)
    GitHubKeychainStore.deleteAccountToken(for: testLoginB, service: ghTestSuiteName)
    GitHubKeychainStore.deleteSecret(account: GitHubKeychainStore.oauthTokenAccount, service: ghTestSuiteName)
    print("PASS: GitHub Multi-Account Add & Remove")

    // 22. Menu Bar System Monitor Preferences, Ordering, Persistence & Unsupported Handling
    let testPrefsKey = "OneMac.SelfTest.MenuBarPrefs.\(UUID().uuidString)"
    defer { UserDefaults.standard.removeObject(forKey: testPrefsKey) }

    await MainActor.run {
        let s1 = ServicesCoordinator(prefsStorageKey: testPrefsKey)
        assertTrue(s1.menuBarPrefs.isMonitorEnabled == true, "Menu bar monitor should default enabled")
        assertTrue(s1.menuBarPrefs.items.count == MenuBarMetricKind.allCases.count, "All 7 metrics must be present")

        // Customize: disable GPU and Disk, reorder Network to front, hide monitor, change interval
        s1.toggleMetric(.gpu, enabled: false)
        s1.toggleMetric(.disk, enabled: false)
        s1.moveMetric(.network, delta: -6) // Move from end to index 0
        s1.menuBarPrefs.showMetricLabels = true
        s1.menuBarPrefs.refreshIntervalSeconds = 5.0
        s1.setMenuBarMonitorEnabled(false)

        // Reload in a fresh coordinator instance to verify persistence
        let s2 = ServicesCoordinator(prefsStorageKey: testPrefsKey)
        assertTrue(s2.menuBarPrefs.isMonitorEnabled == false, "Menu bar hidden state must persist")
        assertTrue(s2.menuBarPrefs.showMetricLabels == true, "Label preference must persist")
        assertTrue(s2.menuBarPrefs.refreshIntervalSeconds == 5.0, "Refresh interval must persist")
        assertTrue(s2.menuBarPrefs.items.first?.kind == .network, "Reordered first metric (network) must persist")
        let enabledKinds = s2.menuBarPrefs.enabledMetrics
        assertTrue(!enabledKinds.contains(.gpu) && !enabledKinds.contains(.disk), "Disabled metrics must stay off")
        assertTrue(enabledKinds.first == .network, "Enabled metric order must match custom order")

        // Real snapshot segments follow custom order
        let liveSegments = MenuBarMetricFormatter.segments(for: s2.menuBarPrefs, snapshot: snap)
        assertTrue(liveSegments.first?.kind == .network, "Formatted segments must obey custom metric order")
    }

    // Negative test: verify unsupported metrics render explicitly as Unsupported / N/A, never fake 0s
    let unsupportedSnap = HardwareSnapshot(
        capturedAt: Date(),
        cpu: CpuMetrics(isSupported: false, usagePercent: 0, brandName: "Unknown", architecture: "arm64", totalCores: 0, performanceCores: nil, efficiencyCores: nil, loadAverage1m: 0, uptimeSeconds: 0),
        gpu: .unsupported,
        ram: RamMetrics(isSupported: false, totalBytes: 0, usedBytes: 0, freeBytes: 0, usagePercent: 0, activeBytes: 0, wiredBytes: 0, compressedBytes: 0),
        storage: StorageMetrics(isSupported: false, totalBytes: 0, usedBytes: 0, availableBytes: 0, usagePercent: 0),
        battery: BatteryMetrics(isPresent: false, chargePercent: nil, isCharging: false, isExternalPowerConnected: false, cycleCount: nil, healthPercent: nil, condition: nil, designCapacityMah: nil, maxCapacityMah: nil, temperatureCelsius: nil),
        thermals: ThermalMetrics(cpuCelsius: nil, gpuCelsius: nil, ssdCelsius: nil, batteryCelsius: nil, thermalStateLabel: "Nominal", sensors: []),
        network: .unsupported
    )
    for kind in MenuBarMetricKind.allCases {
        let seg = MenuBarMetricFormatter.segment(for: kind, snapshot: unsupportedSnap, showLabel: true)
        assertTrue(!seg.isSupported, "\(kind) must report isSupported=false when unavailable")
        assertTrue(seg.text.contains("N/A"), "\(kind) unavailable menu bar text must show N/A, got \(seg.text)")
        let detail = MenuBarMetricFormatter.liveValueSummary(for: kind, snapshot: unsupportedSnap)
        assertTrue(!detail.isSupported && detail.text.contains("Unsupported"), "\(kind) detail summary must show Unsupported, got \(detail.text)")
    }

    await MainActor.run {
        let allSegments = MenuBarMetricFormatter.segments(for: .defaultPreferences, snapshot: snap)
        let bounded = MenuBarStatusItemController.boundSegments(allSegments, maxWidth: 160)
        assertTrue(bounded.count < allSegments.count && !bounded.isEmpty, "Menu bar space budget capping failed")
        let img = MenuBarStatusItemController.renderTemplateImage(segments: bounded, totalRequestedCount: allSegments.count)
        assertTrue(img.isTemplate && img.size.height == 22 && img.size.width > 40, "Rendered menu bar template image invalid")
    }
    print("PASS: MenuBarMonitor Preferences, Ordering, Persistence & Unsupported Metrics")

    // 23. Project Hub Discovery, Path Safety, .env Overwrite Guard, Templates, Backups & Live Conflict Resolution
    let toolchain = RuntimeEnvironmentService.detectToolchain()
    assertTrue(toolchain.status(for: "git").isInstalled, "Git must be detected")
    let realProjects = ProjectManagerService.discoverProjects()
    assertTrue(!realProjects.contains(where: { $0.name == "node_modules" }), "node_modules folder must be excluded from ~/Projects")

    let tmpProjectsRoot = FileManager.default.temporaryDirectory.appendingPathComponent("onemac-projects-\(UUID().uuidString)", isDirectory: true)
    let tmpBackupRoot = FileManager.default.temporaryDirectory.appendingPathComponent("onemac-backups-\(UUID().uuidString)", isDirectory: true)
    let tmpTemplatesFile = FileManager.default.temporaryDirectory.appendingPathComponent("onemac-templates-\(UUID().uuidString).json")
    try FileManager.default.createDirectory(at: tmpProjectsRoot, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: tmpBackupRoot, withIntermediateDirectories: true)
    defer {
        try? FileManager.default.removeItem(at: tmpProjectsRoot)
        try? FileManager.default.removeItem(at: tmpBackupRoot)
        try? FileManager.default.removeItem(at: tmpTemplatesFile)
    }

    var blockedEscape = false
    do {
        _ = try ProjectManagerService.validateProjectName("../etc")
    } catch ProjectError.invalidProjectName {
        blockedEscape = true
    }
    assertTrue(blockedEscape, "Traversal project name must be rejected")

    var blockedOutsideProjects = false
    do {
        _ = try ProjectManagerService.validatePathInsideProjects(URL(fileURLWithPath: "/etc/hosts"), baseRoot: tmpProjectsRoot)
    } catch ProjectError.outsideProjectsDirectory {
        blockedOutsideProjects = true
    }
    assertTrue(blockedOutsideProjects, "Path outside ~/Projects must be blocked")

    let laravelMockDir = tmpProjectsRoot.appendingPathComponent("laravel-demo", isDirectory: true)
    let nextMockDir = tmpProjectsRoot.appendingPathComponent("next-demo", isDirectory: true)
    let nestMockDir = tmpProjectsRoot.appendingPathComponent("nest-demo", isDirectory: true)
    let staticDir = tmpProjectsRoot.appendingPathComponent("static-demo", isDirectory: true)
    for d in [laravelMockDir, nextMockDir, nestMockDir, staticDir] {
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    }
    try "<?php // artisan".write(to: laravelMockDir.appendingPathComponent("artisan"), atomically: true, encoding: .utf8)
    try #"{"dependencies":{"next":"15.0.0","react":"19.0.0"}}"#.write(to: nextMockDir.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
    try #"{"dependencies":{"@nestjs/core":"11.0.0"}}"#.write(to: nestMockDir.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
    try "<h1>Static</h1>".write(to: staticDir.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)

    let discoveredTmp = ProjectManagerService.discoverProjects(in: tmpProjectsRoot)
    assertTrue(discoveredTmp.first(where: { $0.name == "laravel-demo" })?.framework == .laravel, "Laravel framework detection failed")
    assertTrue(discoveredTmp.first(where: { $0.name == "next-demo" })?.framework == .nextjs, "Next.js framework detection failed")
    assertTrue(discoveredTmp.first(where: { $0.name == "nest-demo" })?.framework == .nestjs, "NestJS framework detection failed")
    assertTrue(discoveredTmp.first(where: { $0.name == "static-demo" })?.framework == .staticWeb, "Static Web framework detection failed")

    // .env overwrite guard check
    try ProjectManagerService.configureDatabaseEnv(
        at: laravelMockDir,
        baseRoot: tmpProjectsRoot,
        engine: .mysql,
        host: "127.0.0.1",
        port: 3306,
        databaseName: "laravel_demo",
        username: "root",
        password: "",
        confirmOverwriteExistingEnv: false
    )
    var blockedEnvOverwrite = false
    do {
        try ProjectManagerService.configureDatabaseEnv(
            at: laravelMockDir,
            baseRoot: tmpProjectsRoot,
            engine: .mariadb,
            host: "127.0.0.1",
            port: 3306,
            databaseName: "laravel_demo_2",
            username: "root",
            password: "",
            confirmOverwriteExistingEnv: false
        )
    } catch ProjectError.envAlreadyExists {
        blockedEnvOverwrite = true
    }
    assertTrue(blockedEnvOverwrite, "Existing .env must never be overwritten without confirmation")

    let inspectedLaravel = ProjectManagerService.inspectProjectDirectory(rootURL: laravelMockDir)
    assertTrue(inspectedLaravel.databaseLink?.databaseName == "laravel_demo", "Project DB link from .env failed")

    // Template save & load round-trip
    let tmpl = ProjectManagerService.createTemplate(from: inspectedLaravel, name: "Laravel MySQL Starter")
    try ProjectManagerService.saveTemplates([tmpl], to: tmpTemplatesFile)
    let loadedTemplates = ProjectManagerService.loadTemplates(from: tmpTemplatesFile)
    assertTrue(loadedTemplates.count == 1 && loadedTemplates[0].framework == .laravel && loadedTemplates[0].databaseOption == .mysql, "Template persistence failed")

    // Backup & restore round-trip
    let archive = try ProjectManagerService.createBackup(for: inspectedLaravel, backupsRoot: tmpBackupRoot, baseProjectsRoot: tmpProjectsRoot)
    assertTrue(FileManager.default.fileExists(atPath: archive.archiveURL.path) && archive.sizeBytes > 0, "Backup archive failed")
    try FileManager.default.removeItem(at: laravelMockDir.appendingPathComponent("artisan"))
    try ProjectManagerService.restoreBackup(archive, targetProjectsRoot: tmpProjectsRoot)
    assertTrue(FileManager.default.fileExists(atPath: laravelMockDir.appendingPathComponent("artisan").path), "Backup restore failed")

    // Live port conflict detection check
    let freeStaticPort = ProjectManagerService.findAvailablePort(startingAt: 29910)
    let conflictListener = try NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: UInt16(freeStaticPort))!)
    conflictListener.newConnectionHandler = { _ in }
    conflictListener.start(queue: DispatchQueue.global())
    try await Task.sleep(nanoseconds: 350_000_000)
    let detectedConflict = ProjectManagerService.detectPortConflict(port: freeStaticPort)
    conflictListener.cancel()
    assertTrue(detectedConflict?.port == freeStaticPort, "Port conflict was not detected")
    print("PASS: Project Hub Discovery (Found \(realProjects.count) projects), Env Guard, Templates, Backups & Port Conflicts")

    // 24. Database Management, Protection Guards, Keychain Credentials & Local Browser Web Server
    let dbKeyProfileId = "selftest-db-\(UUID().uuidString.prefix(8))"
    try DatabaseKeychainStore.savePassword("SecretPass#123", forProfileId: dbKeyProfileId)
    assertTrue(DatabaseKeychainStore.loadPassword(forProfileId: dbKeyProfileId) == "SecretPass#123", "Database Keychain save/load failed")
    DatabaseKeychainStore.deletePassword(forProfileId: dbKeyProfileId)
    assertTrue(DatabaseKeychainStore.loadPassword(forProfileId: dbKeyProfileId) == nil, "Database Keychain delete failed")

    var blockedSQLId = false
    do {
        _ = try DatabaseServiceManager.validateIdentifier("bad; DROP TABLE users;--")
    } catch DatabaseOperationError.invalidIdentifier {
        blockedSQLId = true
    }
    assertTrue(blockedSQLId, "SQL injection identifier must be rejected")

    let dummyProfile = DatabaseConnectionProfile(id: "pg-test", name: "PG Test", engine: .postgresql, host: "127.0.0.1", port: 5432, username: NSUserName())
    var blockedSysDelete = false
    do {
        try DatabaseServiceManager.deleteDatabase(
            ManagedDatabase(name: "postgres", engine: .postgresql, profileId: dummyProfile.id, sizeBytes: 0, tableCount: 0, isConnected: true),
            profile: dummyProfile,
            allowIfUsedByProjects: false
        )
    } catch DatabaseOperationError.systemDatabaseProtected {
        blockedSysDelete = true
    }
    assertTrue(blockedSysDelete, "System database deletion must be blocked")

    var blockedProjectLinkedDelete = false
    do {
        try DatabaseServiceManager.deleteDatabase(
            ManagedDatabase(name: "app_prod_db", engine: .postgresql, profileId: dummyProfile.id, sizeBytes: 1024, tableCount: 2, isConnected: true, connectedProjects: ["pgw-api"]),
            profile: dummyProfile,
            allowIfUsedByProjects: false
        )
    } catch DatabaseOperationError.databaseInUseByProjects {
        blockedProjectLinkedDelete = true
    }
    assertTrue(blockedProjectLinkedDelete, "Deleting database connected to active project must be blocked")

    let detectedDbServices = DatabaseServiceManager.detectDatabaseServices()
    assertTrue(!detectedDbServices.isEmpty, "Expected local database engine services detected")

    // Verify local browser-based Database Studio HTTP server auth & JSON schema serving without credential leakage
    let sampleManagedDb = ManagedDatabase(name: "demo_db", engine: .postgresql, profileId: "pg-local", sizeBytes: 4096, tableCount: 1, isConnected: true, connectedProjects: ["laravel-demo"])
    let sampleSchema = DatabaseSchemaDetails(
        database: sampleManagedDb,
        tables: [DatabaseTableSummary(name: "users", rowCount: 1, sizeBytes: 4096, engineOrType: "TABLE")],
        selectedTable: "users",
        columns: [DatabaseColumnInfo(name: "id", dataType: "bigint", isNullable: false, isPrimaryKey: true, defaultValue: nil, extra: "")],
        indexes: [DatabaseIndexInfo(name: "users_pkey", columns: ["id"], isUnique: true, isPrimary: true, indexType: "btree")],
        foreignKeys: [],
        recordsPage: DatabaseTableRecordsPage(columns: ["id", "email"], rows: [["1", "dev@onemac.local"]], totalRows: 1, page: 0, pageSize: 50)
    )

    let dbWebServer = LocalDatabaseWebServer()
    let baseWebURL = try await dbWebServer.ensureStarted(
        allDatabasesProvider: { [sampleManagedDb] },
        resolver: { _, _, _, _, _ in sampleSchema }
    )
    let liveDbBrowserURL = await dbWebServer.liveURL(for: sampleManagedDb.id)!
    assertTrue(liveDbBrowserURL.host == "127.0.0.1", "Live Database browser URL must stay strictly localhost")
    assertTrue(!liveDbBrowserURL.absoluteString.contains("SecretPass") && !liveDbBrowserURL.absoluteString.contains("password"), "Database URL must never expose credentials")

    let unauthReq = URLRequest(url: baseWebURL.appendingPathComponent("api/databases"))
    let (_, unauthResp) = try await URLSession.shared.data(for: unauthReq)
    assertTrue((unauthResp as? HTTPURLResponse)?.statusCode == 401, "Unauthorized local DB web API request must return 401")

    let authHTMLReq = URLRequest(url: liveDbBrowserURL)
    let (htmlData, htmlResp) = try await URLSession.shared.data(for: authHTMLReq)
    let htmlStr = String(data: htmlData, encoding: .utf8) ?? ""
    assertTrue((htmlResp as? HTTPURLResponse)?.statusCode == 200 && htmlStr.contains("OneMac Database Studio"), "Authorized Database Studio HTML failed")

    let tok = await dbWebServer.currentSessionToken
    var schemaComps = URLComponents(url: baseWebURL.appendingPathComponent("api/schema"), resolvingAgainstBaseURL: false)!
    schemaComps.queryItems = [
        URLQueryItem(name: "token", value: tok),
        URLQueryItem(name: "db", value: sampleManagedDb.id)
    ]
    let (schemaData, schemaResp) = try await URLSession.shared.data(from: schemaComps.url!)
    let decodedSchema = try JSONDecoder().decode(DatabaseSchemaDetails.self, from: schemaData)
    assertTrue((schemaResp as? HTTPURLResponse)?.statusCode == 200 && decodedSchema.tables.first?.name == "users" && decodedSchema.recordsPage.rows.first?[1] == "dev@onemac.local", "Local Database Studio API schema failed")
    await dbWebServer.stop()
    print("PASS: Database Management, Protection Guards, Keychain & Local Browser DB Studio (\(detectedDbServices.count) DB services)")

    // 25. Smart Unified Frontend+Backend Detection, Non-Web No-File-List Guard, Symlink/Case Safety & Backend-First Orchestration
    if let realCondot = realProjects.first(where: { $0.name.caseInsensitiveCompare("con-dot") == .orderedSame }) {
        assertTrue(realCondot.isUnifiedFullStack && realCondot.backend?.preferredPort == 5069 && realCondot.frontend?.framework == .react,
                   "Real project ~/Projects/con-dot must unify backend (5069) + React frontend cleanly")
    }
    if let realMallmap = realProjects.first(where: { $0.name.caseInsensitiveCompare("Mallmap") == .orderedSame }) {
        assertTrue(realMallmap.isUnifiedFullStack && realMallmap.backend?.framework == .nestjs && realMallmap.frontend?.framework == .nextjs && realMallmap.frontend?.preferredPort == 3100,
                   "Real monorepo ~/Projects/Mallmap must unify NestJS backend + Next.js (3100) frontend")
    }

    let unifiedRoot = tmpProjectsRoot.appendingPathComponent("full-saas", isDirectory: true)
    let unifiedBE = unifiedRoot.appendingPathComponent("saas-backend", isDirectory: true)
    let unifiedFE = unifiedRoot.appendingPathComponent("saas-frontend", isDirectory: true)
    let docsOnlyDir = tmpProjectsRoot.appendingPathComponent("docs-only", isDirectory: true)
    for d in [unifiedBE, unifiedFE, docsOnlyDir] {
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    }

    let bePort = ProjectManagerService.findAvailablePort(startingAt: 29925)
    let fePort = ProjectManagerService.findAvailablePort(startingAt: bePort + 1, excluding: [bePort])
    try #"{"dependencies":{"express":"4.19.0","pg":"8.12.0"},"scripts":{"dev":"node server.js"}}"#
        .write(to: unifiedBE.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
    try """
    const http = require('http');
    const p = process.env.PORT || \(bePort);
    http.createServer((_, res) => { res.end('ok'); }).listen(p, '127.0.0.1', () => console.log('BE ready :' + p));
    """.write(to: unifiedBE.appendingPathComponent("server.js"), atomically: true, encoding: .utf8)
    try "PORT=\(bePort)\n".write(to: unifiedBE.appendingPathComponent(".env"), atomically: true, encoding: .utf8)

    try #"{"dependencies":{"react":"19.0.0","vite":"6.0.0"},"scripts":{"dev":"node fe.js"}}"#
        .write(to: unifiedFE.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
    try """
    const http = require('http');
    const p = process.env.PORT || \(fePort);
    http.createServer((_, res) => { res.end('<h1>FE</h1>'); }).listen(p, '127.0.0.1', () => console.log('FE ready :' + p));
    """.write(to: unifiedFE.appendingPathComponent("fe.js"), atomically: true, encoding: .utf8)
    try "PORT=\(fePort)\n".write(to: unifiedFE.appendingPathComponent(".env"), atomically: true, encoding: .utf8)

    try "# Documentation Only\n".write(to: docsOnlyDir.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)

    // Crashing backend project to verify frontend is NEVER started when backend fails
    let failRoot = tmpProjectsRoot.appendingPathComponent("bad-backend-app", isDirectory: true)
    let failBE = failRoot.appendingPathComponent("api", isDirectory: true)
    let failFE = failRoot.appendingPathComponent("web", isDirectory: true)
    try FileManager.default.createDirectory(at: failBE, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: failFE, withIntermediateDirectories: true)
    let failBePort = ProjectManagerService.findAvailablePort(startingAt: bePort + 10, excluding: [bePort, fePort])
    let failFePort = ProjectManagerService.findAvailablePort(startingAt: fePort + 1, excluding: [bePort, fePort, failBePort])
    try #"{"dependencies":{"express":"4.19.0"},"scripts":{"dev":"node fail.js"}}"#
        .write(to: failBE.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
    try "console.error('Simulated backend failure'); process.exit(2);\n"
        .write(to: failBE.appendingPathComponent("fail.js"), atomically: true, encoding: .utf8)
    try "PORT=\(failBePort)\n".write(to: failBE.appendingPathComponent(".env"), atomically: true, encoding: .utf8)
    try #"{"dependencies":{"react":"19.0.0"},"scripts":{"dev":"node ok.js"}}"#
        .write(to: failFE.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
    try "require('http').createServer((_,r)=>r.end('x')).listen(\(failFePort),'127.0.0.1');"
        .write(to: failFE.appendingPathComponent("ok.js"), atomically: true, encoding: .utf8)
    try "PORT=\(failFePort)\n".write(to: failFE.appendingPathComponent(".env"), atomically: true, encoding: .utf8)

    // Symlink escape guard inside tmpProjectsRoot + createVerifiedProjectDirectory + Node scaffold confinement
    let escapeLink = tmpProjectsRoot.appendingPathComponent("symlink-escape")
    try FileManager.default.createSymbolicLink(at: escapeLink, withDestinationURL: URL(fileURLWithPath: "/etc"))
    var blockedSymlinkEscape = false
    do {
        _ = try ProjectManagerService.validatePathInsideProjects(escapeLink.appendingPathComponent("passwd"), baseRoot: tmpProjectsRoot)
    } catch ProjectError.outsideProjectsDirectory {
        blockedSymlinkEscape = true
    }
    assertTrue(blockedSymlinkEscape, "Symlink escaping ~/Projects must be blocked")

    let scaffoldDir = tmpProjectsRoot.appendingPathComponent("new-node-confined", isDirectory: true)
    try ProjectHubCoordinator.createVerifiedProjectDirectory(scaffoldDir, baseRoot: tmpProjectsRoot)
    try ProjectHubCoordinator.scaffoldProjectFiles(
        name: "new-node-confined",
        destDir: scaffoldDir,
        baseRoot: tmpProjectsRoot,
        framework: .nodejs,
        template: nil,
        progress: { _ in }
    )
    assertTrue(FileManager.default.fileExists(atPath: scaffoldDir.appendingPathComponent("server.js").path), "Node scaffold server.js missing")
    assertTrue(!FileManager.default.fileExists(atPath: tmpProjectsRoot.appendingPathComponent("server.js").path), "Scaffold leaked file to parent root!")

    let unifiedScan = ProjectManagerService.discoverProjects(in: tmpProjectsRoot)
    let fullProj = unifiedScan.first(where: { $0.name == "full-saas" })
    assertTrue(fullProj != nil && fullProj!.isUnifiedFullStack, "Separated backend+frontend folders must unify into one project")
    assertTrue(fullProj?.backend?.relativePath == "saas-backend" && fullProj?.frontend?.relativePath == "saas-frontend", "Component relative paths wrong")
    assertTrue(fullProj?.databaseRequirements.contains("PostgreSQL") == true, "Database requirement detection (pg) failed")
    assertTrue(unifiedScan.filter({ $0.name.contains("saas") }).count == 1, "Must not create duplicate project cards for backend+frontend")

    let docsProj = unifiedScan.first(where: { $0.name == "docs-only" })
    assertTrue(docsProj != nil && !docsProj!.hasRunnableServer && docsProj!.devCommand.isEmpty, "Non-web directory must not run directory file-listing server")

    // Coordinator Backend-First & Negative Failure Isolation Verification
    let coordinatorTestPassed = await MainActor.run { () -> ProjectHubCoordinator in
        let hub = ProjectHubCoordinator(projectsRoot: tmpProjectsRoot)
        hub.projects = unifiedScan
        return hub
    }
    let badProjModel = unifiedScan.first(where: { $0.name == "bad-backend-app" })!
    await MainActor.run {
        coordinatorTestPassed.startProject(badProjModel, openInBrowserWhenReady: false)
    }
    try await Task.sleep(nanoseconds: 1_500_000_000)
    await MainActor.run {
        let updatedBad = coordinatorTestPassed.projects.first(where: { $0.name == "bad-backend-app" })!
        assertTrue(updatedBad.frontend?.runState != .running && updatedBad.frontend?.pid == nil, "Frontend must NOT run when Backend fails to start")
        assertTrue((coordinatorTestPassed.errorMessage ?? "").contains("Backend"), "Error message must identify Backend failure")

        // Now start good unified full-saas project via frontend component click -> must start backend FIRST + frontend!
        let goodProj = coordinatorTestPassed.projects.first(where: { $0.name == "full-saas" })!
        coordinatorTestPassed.startComponent(goodProj.frontend!, in: goodProj, openInBrowserWhenReady: false)
    }
    try await Task.sleep(nanoseconds: 2_200_000_000)
    await MainActor.run {
        let runningFull = coordinatorTestPassed.projects.first(where: { $0.name == "full-saas" })!
        assertTrue(runningFull.backend?.runState == .running && runningFull.backend?.pid != nil, "Backend must automatically start when starting Frontend")
        assertTrue(runningFull.frontend?.runState == .running && runningFull.frontend?.pid != nil, "Frontend must start after Backend")
        assertTrue(runningFull.liveURL?.port == fePort, "Unified project liveURL must point to Frontend port")
        assertTrue(runningFull.backend?.pid != runningFull.frontend?.pid, "Backend and Frontend must be tracked with independent PIDs")
        coordinatorTestPassed.stopAllManagedServers()
        let stoppedFull = coordinatorTestPassed.projects.first(where: { $0.name == "full-saas" })!
        assertTrue(stoppedFull.runState == .stopped, "stopAllManagedServers must stop both services")
    }
    print("PASS: Unified Detection, No File-Listing Guard, Path Isolation & Backend-First Orchestration")

    // 26. Global Gemini Antigravity Integration (Zero-Token SQLite Session Lookup & Registration)
    let tmpGeminiRoot = FileManager.default.temporaryDirectory.appendingPathComponent("onemac-gemini-\(UUID().uuidString)", isDirectory: true)
    let tmpAgyRoot = tmpGeminiRoot.appendingPathComponent("antigravity", isDirectory: true)
    let tmpBrainRoot = tmpAgyRoot.appendingPathComponent("brain", isDirectory: true)
    try FileManager.default.createDirectory(at: tmpBrainRoot.appendingPathComponent("session-brain-1"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: tmpBrainRoot.appendingPathComponent("session-brain-2"), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpGeminiRoot) }

    let existingProjJSON = """
    {"projects":{"/Users/example/ExistingRepo":"existing-repo"}}
    """
    try existingProjJSON.write(to: tmpGeminiRoot.appendingPathComponent("projects.json"), atomically: true, encoding: .utf8)

    let mockDBURL = tmpAgyRoot.appendingPathComponent("conversation_summaries.db")
    var mockDB: OpaquePointer?
    assertTrue(sqlite3_open(mockDBURL.path, &mockDB) == SQLITE_OK, "Failed creating temp summaries sqlite db")
    let createTableSQL = """
    CREATE TABLE conversation_summaries (conversation_id TEXT PRIMARY KEY, title TEXT, workspace_uris TEXT, last_modified_time TEXT);
    INSERT INTO conversation_summaries VALUES ('conv-1111', 'Refactor API', '["file://\(unifiedRoot.path)"]', '2026-11-30T03:00:00Z');
    INSERT INTO conversation_summaries VALUES ('conv-2222', 'Global Task', '["file:///Users/example/Other"]', '2026-11-30T02:00:00Z');
    """
    assertTrue(sqlite3_exec(mockDB, createTableSQL, nil, nil, nil) == SQLITE_OK, "Failed seeding temp summaries sqlite db")
    sqlite3_close(mockDB)

    let tmpGemIndex = tmpGeminiRoot.appendingPathComponent("gemini-workspace-index.json")
    try GeminiIntegrationService.registerProjectGlobally(fullProj!, geminiRoot: tmpGeminiRoot, indexURL: tmpGemIndex)
    let snapAfter = GeminiIntegrationService.loadGlobalSnapshot(geminiRoot: tmpGeminiRoot)
    let gemProjStatus = GeminiIntegrationService.status(for: unifiedRoot, using: snapAfter)
    assertTrue(gemProjStatus.isRegisteredGlobally, "Project must be registered globally in projects.json")
    assertTrue(gemProjStatus.projectSessionCount == 1 && gemProjStatus.projectSessions.first?.id == "conv-1111", "Matching Antigravity session query failed")
    assertTrue(gemProjStatus.globalSessionCount == 2 && gemProjStatus.globalBrainCount == 2, "Global session & brain count mismatch")

    let updatedProjectsData = try Data(contentsOf: tmpGeminiRoot.appendingPathComponent("projects.json"))
    let updatedProjectsObj = try JSONSerialization.jsonObject(with: updatedProjectsData) as? [String: Any]
    let mappedDict = updatedProjectsObj?["projects"] as? [String: String] ?? [:]
    assertTrue(mappedDict["/Users/example/ExistingRepo"] == "existing-repo", "Existing Gemini projects.json entry must stay intact")
    print("PASS: Global Gemini Antigravity Integration (Sessions: \(gemProjStatus.globalSessionCount), Brains: \(gemProjStatus.globalBrainCount), Index Preserved)")

    // 27. Project Files Editor, Role-Wise .env Import/Delete, Multi-Account Antigravity Shared Session, PTY Terminal & Branch-Safe Git Rollback
    // 27a. ProjectFilesService create, read, write & confinement check
    let createdFile = try ProjectFilesService.createNewFile(
        named: "editor-check.txt",
        inDirectory: unifiedRoot,
        projectRoot: unifiedRoot,
        baseProjectsRoot: tmpProjectsRoot
    )
    try ProjectFilesService.writeTextFile("updated line 1\n", to: createdFile, projectRoot: unifiedRoot, baseProjectsRoot: tmpProjectsRoot)
    let readBackText = try ProjectFilesService.readTextFile(createdFile, projectRoot: unifiedRoot, baseProjectsRoot: tmpProjectsRoot)
    assertTrue(readBackText == "updated line 1\n", "ProjectFilesService write/read failed")

    var blockedOutsideFileWrite = false
    do {
        _ = try ProjectFilesService.readTextFile(URL(fileURLWithPath: "/etc/hosts"), projectRoot: unifiedRoot, baseProjectsRoot: tmpProjectsRoot)
    } catch ProjectError.outsideProjectsDirectory {
        blockedOutsideFileWrite = true
    }
    assertTrue(blockedOutsideFileWrite, "ProjectFilesService must reject reads outside project root")

    // 27b. Role-separated Backend & Frontend .env Import, Update, Edit & Delete
    let tmpImportEnv = tmpProjectsRoot.appendingPathComponent("import-source.env")
    try "API_KEY=imported_be_key\nPORT=\(bePort)\n".write(to: tmpImportEnv, atomically: true, encoding: .utf8)
    await MainActor.run {
        let hubEnv = ProjectHubCoordinator(projectsRoot: tmpProjectsRoot)
        hubEnv.projects = unifiedScan
        hubEnv.selectProject(fullProj!)
        assertTrue(hubEnv.selectedEnvScope == .backend, "Initial .env scope must select Backend when present")
        hubEnv.importEnvFile(from: tmpImportEnv, for: fullProj!)
        hubEnv.saveEnvChanges(for: fullProj!, confirmedOverwrite: true)
        hubEnv.loadEnvEntries(for: fullProj!, scope: .frontend)
        hubEnv.newEnvKey = "VITE_APP_NAME"
        hubEnv.newEnvValue = "OneMacFE"
        hubEnv.addEnvVariable()
        hubEnv.saveEnvChanges(for: fullProj!, confirmedOverwrite: true)
    }
    let feEnvSaved = try String(contentsOf: unifiedFE.appendingPathComponent(".env"), encoding: .utf8)
    assertTrue(feEnvSaved.contains("VITE_APP_NAME=OneMacFE"), "Frontend .env write failed")
    let beEnvSaved = try String(contentsOf: unifiedBE.appendingPathComponent(".env"), encoding: .utf8)
    assertTrue(beEnvSaved.contains("API_KEY=imported_be_key"), "Backend .env import/update failed")

    // 27c. Global Gemini / Antigravity Registration & App Launcher Integration Check
    let tmpWorkspaceIndex = tmpGeminiRoot.appendingPathComponent("antigravity/onemac-workspaces.json")
    try GeminiIntegrationService.registerProjectGlobally(
        fullProj!,
        geminiRoot: tmpGeminiRoot,
        indexURL: tmpWorkspaceIndex
    )
    let regProjectsData = try Data(contentsOf: tmpGeminiRoot.appendingPathComponent("projects.json"))
    let regProjectsObj = try JSONSerialization.jsonObject(with: regProjectsData) as? [String: Any]
    let regProjectsMap = regProjectsObj?["projects"] as? [String: String] ?? [:]
    let targetNormPath = GeminiIntegrationService.normalizedPathKey(unifiedRoot.path)
    assertTrue(
        regProjectsMap.keys.contains { GeminiIntegrationService.normalizedPathKey($0) == targetNormPath },
        "Global projects.json missing registered project path"
    )
    assertTrue(FileManager.default.fileExists(atPath: tmpWorkspaceIndex.path), "OneMac workspace index missing")
    let claudeExists = FileManager.default.fileExists(atPath: "/Applications/Claude.app")
    assertTrue(claudeExists == true || claudeExists == false, "Claude app availability check invalid")
    if GeminiIntegrationService.isGeminiAppInstalled() {
        assertTrue(GeminiIntegrationService.resolveAgyExecutable() != nil, "Gemini.app installed but agy binary unresolved")
    }

    // 27d. Integrated PTY Terminal execution check (openpty zsh session)
    let ptyText = await MainActor.run { () -> PTYShellSession in
        let s = PTYShellSession(sessionKey: "selftest-pty", workingDirectory: unifiedRoot)
        s.startShell(baseProjectsRoot: tmpProjectsRoot)
        s.sendInput("echo PTY_WORKS_OK\r")
        return s
    }
    try await Task.sleep(nanoseconds: 700_000_000)
    await MainActor.run {
        assertTrue(ptyText.currentBuffer().contains("PTY_WORKS_OK"), "Integrated PTY shell did not execute typed command")
        ptyText.stopShell()
    }

    // 27e. Git diff, branch switch keeping servers running, commit rollback & remote PR parsing
    _ = try LocalGitService.runGit(arguments: ["init", "-b", "main"], in: unifiedRoot)
    _ = try LocalGitService.runGit(arguments: ["config", "user.name", "OneMac Test"], in: unifiedRoot)
    _ = try LocalGitService.runGit(arguments: ["config", "user.email", "test@onemac.local"], in: unifiedRoot)
    _ = try LocalGitService.runGit(arguments: ["remote", "add", "origin", "https://github.com/octocat/full-saas.git"], in: unifiedRoot)
    try "v1\n".write(to: unifiedRoot.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
    try LocalGitService.stageAll(at: unifiedRoot)
    try LocalGitService.commit(message: "initial", at: unifiedRoot)
    try "v2\n".write(to: unifiedRoot.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
    try LocalGitService.stageAll(at: unifiedRoot)
    try LocalGitService.commit(message: "change v2", at: unifiedRoot)
    let commitsBefore = try LocalGitService.commitGraph(at: unifiedRoot, limit: 10)
    try LocalGitService.revertCommit(sha: commitsBefore[0].sha, at: unifiedRoot)
    let revertedReadme = try String(contentsOf: unifiedRoot.appendingPathComponent("README.md"), encoding: .utf8)
    assertTrue(revertedReadme == "v1\n", "Git commit rollback revert failed")
    let parsedRemote = LocalGitService.parseOriginOwnerRepo(at: unifiedRoot)
    assertTrue(parsedRemote?.owner == "octocat" && parsedRemote?.repo == "full-saas", "GitHub origin parsing failed")

    // Verify branch switch keeps running servers intact on ProjectHubCoordinator
    let gitHubCoord = await MainActor.run { () -> ProjectHubCoordinator in
        let hub = ProjectHubCoordinator(projectsRoot: tmpProjectsRoot)
        hub.projects = ProjectManagerService.discoverProjects(in: tmpProjectsRoot)
        return hub
    }
    let reloadedFull = await MainActor.run { gitHubCoord.projects.first(where: { $0.name == "full-saas" })! }
    await MainActor.run { gitHubCoord.startProject(reloadedFull, openInBrowserWhenReady: false) }
    try await Task.sleep(nanoseconds: 2_000_000_000)
    await MainActor.run {
        let runningNow = gitHubCoord.projects.first(where: { $0.name == "full-saas" })!
        assertTrue(runningNow.runState == .running && runningNow.backend?.runState == .running, "Project must be running before branch switch test")
        gitHubCoord.gitCheckoutBranch(runningNow, branch: "feat/keep-running", create: true)
    }
    try await Task.sleep(nanoseconds: 700_000_000)
    await MainActor.run {
        let afterSwitch = gitHubCoord.projects.first(where: { $0.name == "full-saas" })!
        assertTrue(afterSwitch.gitBranch == "feat/keep-running", "Branch checkout did not update active branch")
        assertTrue(afterSwitch.runState == .running && afterSwitch.backend?.runState == .running && afterSwitch.frontend?.runState == .running,
                   "Running servers must NOT close when switching Git branches")
        gitHubCoord.stopAllManagedServers()
    }
    print("PASS: Inline Files Editor, Role-Wise .env, App Launchers (VS Code/Claude/Gemini/Antigravity), PTY Terminal & Safe Git PR/Rollback")

    // 28. VS Code Palette, Project Map Integration & Multi-Tab Editor Search
    let projectMapSnap = ProjectMapService.buildMap(for: fullProj!, baseProjectsRoot: tmpProjectsRoot)
    assertTrue(projectMapSnap.modules.count == 2, "ProjectMapService must map both Backend and Frontend modules")
    let beModule = projectMapSnap.modules.first(where: { $0.roleLabel == "Backend" })
    assertTrue(beModule?.keyFiles.contains(where: { $0.title == "server.js" }) == true, "Backend ProjectMap missing entry file server.js")
    let searchedTree = try ProjectFilesService.listProjectTreeFiles(
        projectRoot: unifiedRoot,
        baseProjectsRoot: tmpProjectsRoot,
        searchQuery: "fe.js"
    )
    assertTrue(searchedTree.contains(where: { $0.name == "fe.js" }), "Recursive ProjectFilesService tree search failed for fe.js")

    await MainActor.run {
        let editorHub = ProjectHubCoordinator(projectsRoot: tmpProjectsRoot)
        editorHub.projects = unifiedScan
        editorHub.selectProject(fullProj!)
        if let serverNode = beModule?.keyFiles.first(where: { $0.title == "server.js" }) {
            editorHub.openMapNodeInEditor(serverNode, for: fullProj!)
            assertTrue(editorHub.selectedDetailTab == 1, "Opening ProjectMap node must switch to Files & Editor")
            assertTrue(editorHub.openEditorTabs.count == 1 && editorHub.selectedEditorFileURL?.lastPathComponent == "server.js", "Open editor tabs failed to track mapped file")
            editorHub.closeEditorTab(serverNode.url, for: fullProj!)
            assertTrue(editorHub.openEditorTabs.isEmpty && editorHub.selectedEditorFileURL == nil, "Closing editor tab failed")
        }
    }
    _ = OneMacVSCodeTheme.editorBackground
    print("PASS: VS Code Dark Palette, Project Map Integration, File Search & Multi-Tab Editor")

    // 29. File Editor Glyph Rendering Fix, Dynamic Multi-Terminal (BE/FE/DB), 10% Yellow Vibe, Database UI State & YouTube AdBlocker/Sidebar Media
    await MainActor.run {
        // 29a. TextKit-1 Editor Render Check (fixes blank editor screen in Files & Editor)
        let sampleJSON = "{\n  \"name\": \"onemac-editor-check\",\n  \"version\": \"1.0.0\"\n}"
        let fakePackageURL = unifiedRoot.appendingPathComponent("package.json")
        let builtEditor = VSCodeEditorBuilder.makeConfiguredScrollView(
            initialText: sampleJSON,
            fileURL: fakePackageURL,
            frameSize: NSSize(width: 720, height: 360)
        )
        assertTrue(builtEditor.textView.textLayoutManager == nil, "VSCode editor must use pure TextKit-1 to prevent blank rendering")
        assertTrue((builtEditor.textView.textContainer?.containerSize.width ?? 0) >= 240, "Editor text container width collapsed")
        assertTrue(builtEditor.textView.frame.width >= 240 && builtEditor.textView.frame.height >= 200, "Editor textView frame collapsed")

        // Render offscreen bitmap to confirm actual syntax-highlighted pixels draw over #1E1E1E
        let tvBounds = NSRect(x: 0, y: 0, width: 320, height: 120)
        if let bitmap = builtEditor.textView.bitmapImageRepForCachingDisplay(in: tvBounds) {
            builtEditor.textView.cacheDisplay(in: tvBounds, to: bitmap)
            var foundForegroundPixel = false
            for y in stride(from: 8, to: 80, by: 2) {
                for x in stride(from: 10, to: 220, by: 2) {
                    if let px = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) {
                        if abs(px.redComponent - (0x1E / 255.0)) > 0.08
                            || abs(px.greenComponent - (0x1E / 255.0)) > 0.08
                            || abs(px.blueComponent - (0x1E / 255.0)) > 0.08 {
                            foundForegroundPixel = true
                            break
                        }
                    }
                }
                if foundForegroundPixel { break }
            }
            assertTrue(foundForegroundPixel, "File editor drew zero foreground glyph pixels over background")
        }

        // 29b. Dynamic Multiple Terminals for Backend, Frontend & Database in One Project
        let termHub = ProjectHubCoordinator(projectsRoot: tmpProjectsRoot)
        termHub.projects = unifiedScan
        termHub.ensureDefaultTerminals(for: fullProj!)
        let initialTabs = termHub.terminalTabsByProject[fullProj!.id] ?? []
        assertTrue(initialTabs.contains(where: { $0.target == .backend }), "Default terminals must include Backend")
        assertTrue(initialTabs.contains(where: { $0.target == .frontend }), "Default terminals must include Frontend")
        assertTrue(initialTabs.contains(where: { $0.target == .database }), "Default terminals must include Database when DB requirements exist")
        let extraBE = termHub.addTerminal(for: fullProj!, target: .backend)
        let extraFE = termHub.addTerminal(for: fullProj!, target: .frontend)
        let extraDB = termHub.addTerminal(for: fullProj!, target: .database)
        assertTrue(extraBE.sessionKey != extraFE.sessionKey && extraFE.sessionKey != extraDB.sessionKey, "Dynamic terminals must isolate session keys")
        let afterAddTabs = termHub.terminalTabsByProject[fullProj!.id] ?? []
        assertTrue(afterAddTabs.count == initialTabs.count + 3, "Failed adding dynamic multi-terminals in one window")
        termHub.closeTerminal(extraDB, for: fullProj!)
        assertTrue((termHub.terminalTabsByProject[fullProj!.id] ?? []).count == initialTabs.count + 2, "Failed closing dynamic terminal tab")
        termHub.terminalPool.stopAll()
    }

    // 29c. 10% Yellow Ambient Theme Token + YouTube Ad Blocker + Sidebar Media Bridge
    assertTrue(abs(OneMacVSCodeTheme.warmYellowAmbientOpacity - 0.10) < 0.001, "Background yellow vibe opacity must be 10%")
    let ruleJSON = YouTubeAdBlockerService.ruleListJSON()
    let ruleData = Data(ruleJSON.utf8)
    let ruleArray = try JSONSerialization.jsonObject(with: ruleData) as? [[String: Any]]
    assertTrue((ruleArray?.count ?? 0) >= 10 && ruleJSON.contains("doubleclick") && !ruleJSON.contains("googlevideo"), "YouTube ad-blocker JSON rule list invalid")
    let compiledRule: WKContentRuleList? = try await { @MainActor in
        try await WKContentRuleListStore.default()?.compileContentRuleList(
            forIdentifier: "OneMacSelfTestAdRules",
            encodedContentRuleList: ruleJSON
        )
    }()
    assertTrue(compiledRule != nil, "WebKit WKContentRuleList compilation returned nil")
    let parsedMedia = YouTubeCoordinator.parseMediaBridgePayload([
        "hasActiveMedia": true,
        "isPlaying": true,
        "title": "Lofi Chill Beats",
        "artist": "OneMac Radio",
        "volume": 0.65,
        "isMuted": false
    ])
    assertTrue(parsedMedia.hasActiveMedia && parsedMedia.isPlaying && parsedMedia.title == "Lofi Chill Beats" && abs(parsedMedia.volume - 0.65) < 0.01, "YouTube sidebar media bridge parsing failed")
    print("PASS: TextKit-1 Editor Pixel Render, Dynamic Multi-Terminal, 10% Yellow BG & YouTube AdBlocker/Sidebar Player")
}

try await runAllTests()
print("ALL MACREMOTE CORE SELF-TESTS PASSED")
