import Foundation
import UniformTypeIdentifiers

public enum LargeFileFinder {
    private static let skippedFolderNames: Set<String> = [
        "Library",
        ".Trash",
        ".git",
        "node_modules",
        ".build",
        ".gradle"
    ]

    public static func scan(
        rootDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        minimumBytes: Int64 = LargeFileThreshold.mb100.rawValue,
        onProgress: (@Sendable (String) -> Void)? = nil
    ) -> [LargeFileItem] {
        let fm = FileManager.default
        let resolvedRoot = rootDirectory.resolvingSymlinksInPath().standardizedFileURL
        let keys: [URLResourceKey] = [
            .isRegularFileKey,
            .isDirectoryKey,
            .isPackageKey,
            .isSymbolicLinkKey,
            .fileSizeKey,
            .totalFileAllocatedSizeKey,
            .contentModificationDateKey,
            .contentTypeKey
        ]

        guard let enumerator = fm.enumerator(
            at: resolvedRoot,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { _, _ in true }
        ) else {
            return []
        }

        var items: [LargeFileItem] = []
        var scannedCount = 0

        for case let fileURL as URL in enumerator {
            if Task.isCancelled { break }
            guard let vals = try? fileURL.resourceValues(forKeys: Set(keys)),
                  vals.isSymbolicLink != true else {
                continue
            }

            if vals.isDirectory == true {
                let name = fileURL.lastPathComponent
                if skippedFolderNames.contains(name) ||
                    name.hasSuffix(".photoslibrary") ||
                    name.hasSuffix(".app") {
                    enumerator.skipDescendants()
                }
                continue
            }

            guard vals.isRegularFile == true else { continue }
            scannedCount += 1
            if scannedCount % 500 == 0 {
                onProgress?("Scanned \(scannedCount) files…")
            }

            let size = Int64(vals.fileSize ?? vals.totalFileAllocatedSize ?? 0)
            guard size >= minimumBytes else { continue }

            let typeLabel = vals.contentType?.localizedDescription ?? fileURL.pathExtension.uppercased()
            let modified = vals.contentModificationDate ?? Date()

            items.append(
                LargeFileItem(
                    url: fileURL,
                    name: fileURL.lastPathComponent,
                    size: size,
                    fileType: typeLabel.isEmpty ? "File" : typeLabel,
                    modifiedAt: modified
                )
            )
        }

        return items.sorted { $0.size > $1.size }
    }

    public static func moveToTrash(
        items: [LargeFileItem],
        allowedRoot: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> CleanOperationReport {
        let pairs = items.map { ($0.url, $0.size) }
        return SafetyPolicy.moveToTrash(pairs, allowedRoots: [allowedRoot])
    }
}
