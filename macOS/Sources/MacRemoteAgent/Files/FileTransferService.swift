import Foundation
import CryptoKit

public enum FileServiceError: Error, LocalizedError {
    case accessDenied
    case notFound
    case invalidTransfer
    case checksumMismatch

    public var errorDescription: String? {
        switch self {
        case .accessDenied: return "Path is outside the allowed root directory"
        case .notFound: return "File or directory not found"
        case .invalidTransfer: return "Invalid or unknown file transfer session"
        case .checksumMismatch: return "Uploaded file SHA-256 checksum mismatch"
        }
    }
}

private final class ActiveUpload {
    let targetURL: URL
    let handle: FileHandle
    let expectedSize: Int64
    let expectedSha256: String?
    var receivedBytes: Int64 = 0

    init(targetURL: URL, handle: FileHandle, expectedSize: Int64, expectedSha256: String?) {
        self.targetURL = targetURL
        self.handle = handle
        self.expectedSize = expectedSize
        self.expectedSha256 = expectedSha256
    }
}

public final class FileTransferService: @unchecked Sendable {
    public let rootDirectory: URL
    private let lock = NSLock()
    private var uploads: [UUID: ActiveUpload] = [:]

    public init(rootDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.rootDirectory = rootDirectory.resolvingSymlinksInPath().standardizedFileURL
    }

    public func resolveSafeURL(for path: String?) throws -> URL {
        let candidate: URL
        if let path, !path.isEmpty, path != "~" {
            if path.hasPrefix("~/") {
                let rel = String(path.dropFirst(2))
                candidate = rootDirectory.appendingPathComponent(rel)
            } else if path.hasPrefix("/") {
                candidate = URL(fileURLWithPath: path)
            } else {
                candidate = rootDirectory.appendingPathComponent(path)
            }
        } else {
            candidate = rootDirectory
        }

        let resolved = candidate.resolvingSymlinksInPath().standardizedFileURL
        let rootPath = rootDirectory.path.hasSuffix("/") ? rootDirectory.path : rootDirectory.path + "/"
        guard resolved.path == rootDirectory.path || resolved.path.hasPrefix(rootPath) else {
            throw FileServiceError.accessDenied
        }
        return resolved
    }

    public func listDirectory(at path: String?) throws -> (resolvedPath: String, items: [FileItem]) {
        let url = try resolveSafeURL(for: path)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            throw FileServiceError.notFound
        }

        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        let contents = try FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        )

        let items: [FileItem] = contents.compactMap { itemURL in
            guard let values = try? itemURL.resourceValues(forKeys: Set(keys)) else { return nil }
            let dir = values.isDirectory ?? false
            let size = Int64(values.fileSize ?? 0)
            let mod = Int64((values.contentModificationDate ?? Date()).timeIntervalSince1970 * 1000)
            return FileItem(
                name: itemURL.lastPathComponent,
                path: itemURL.path,
                isDirectory: dir,
                size: size,
                modifiedAt: mod
            )
        }.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory && !rhs.isDirectory
            }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }

        return (url.path, items)
    }

    public func createDirectory(at path: String) throws {
        let url = try resolveSafeURL(for: path)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    public func deleteItem(at path: String) throws {
        let url = try resolveSafeURL(for: path)
        guard url.path != rootDirectory.path else {
            throw FileServiceError.accessDenied
        }
        var resultingURL: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resultingURL)
    }

    public func streamFileForDownload(
        path: String,
        chunkSize: Int = 64 * 1024,
        onMeta: (_ transferId: UUID, _ fileName: String, _ fileSize: Int64, _ sha256: String) -> Void,
        onChunk: (_ binaryFrame: Data) -> Void
    ) throws {
        let url = try resolveSafeURL(for: path)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else {
            throw FileServiceError.notFound
        }

        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let fileSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let sha = try computeSHA256(at: url)
        let transferId = UUID()

        onMeta(transferId, url.lastPathComponent, fileSize, sha)

        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        var offset: UInt64 = 0
        while true {
            let chunk = handle.readData(ofLength: chunkSize)
            if chunk.isEmpty { break }
            let frame = BinaryFrameCodec.encodeFileChunk(transferId: transferId, offset: offset, chunk: chunk)
            onChunk(frame)
            offset += UInt64(chunk.count)
        }
    }

    public func beginUpload(
        directoryPath: String?,
        fileName: String,
        expectedSize: Int64,
        expectedSha256: String?
    ) throws -> UUID {
        let safeFileName = URL(fileURLWithPath: fileName).lastPathComponent
        let baseDir: URL
        if let directoryPath, !directoryPath.isEmpty {
            baseDir = try resolveSafeURL(for: directoryPath)
        } else {
            baseDir = rootDirectory.appendingPathComponent("Downloads/MacRemote", isDirectory: true)
            try FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
        }

        let targetURL = baseDir.appendingPathComponent(safeFileName)
        let resolvedTarget = try resolveSafeURL(for: targetURL.path)
        FileManager.default.createFile(atPath: resolvedTarget.path, contents: nil)
        let handle = try FileHandle(forWritingTo: resolvedTarget)

        let transferId = UUID()
        let upload = ActiveUpload(
            targetURL: resolvedTarget,
            handle: handle,
            expectedSize: expectedSize,
            expectedSha256: expectedSha256
        )

        lock.lock()
        uploads[transferId] = upload
        lock.unlock()
        return transferId
    }

    public func appendUploadChunk(transferId: UUID, offset: UInt64, data: Data) throws {
        lock.lock()
        guard let upload = uploads[transferId] else {
            lock.unlock()
            throw FileServiceError.invalidTransfer
        }
        lock.unlock()

        try upload.handle.seek(toOffset: offset)
        try upload.handle.write(contentsOf: data)
        upload.receivedBytes += Int64(data.count)
    }

    public func finishUpload(transferId: UUID) throws -> URL {
        lock.lock()
        guard let upload = uploads.removeValue(forKey: transferId) else {
            lock.unlock()
            throw FileServiceError.invalidTransfer
        }
        lock.unlock()

        try upload.handle.close()

        if let expected = upload.expectedSha256, !expected.isEmpty {
            let actual = try computeSHA256(at: upload.targetURL)
            if actual.lowercased() != expected.lowercased() {
                try? FileManager.default.removeItem(at: upload.targetURL)
                throw FileServiceError.checksumMismatch
            }
        }
        return upload.targetURL
    }

    private func computeSHA256(at url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = handle.readData(ofLength: 256 * 1024)
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
