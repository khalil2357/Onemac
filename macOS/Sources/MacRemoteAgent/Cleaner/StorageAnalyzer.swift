import Foundation

public enum StorageAnalyzer {
    public static func analyze(estimatedRecoverableBytes: Int64 = 0) -> StorageOverview {
        let fm = FileManager.default
        let rootURL = URL(fileURLWithPath: "/")
        let resourceKeys: Set<URLResourceKey> = [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey
        ]

        var totalBytes: Int64 = 0
        var availableBytes: Int64 = 0

        if let values = try? rootURL.resourceValues(forKeys: resourceKeys) {
            totalBytes = Int64(values.volumeTotalCapacity ?? 0)
            if let important = values.volumeAvailableCapacityForImportantUsage {
                availableBytes = important
            } else if let avail = values.volumeAvailableCapacity {
                availableBytes = Int64(avail)
            }
        }

        if totalBytes == 0,
           let attrs = try? fm.attributesOfFileSystem(forPath: "/"),
           let total = (attrs[.systemSize] as? NSNumber)?.int64Value,
           let free = (attrs[.systemFreeSize] as? NSNumber)?.int64Value {
            totalBytes = total
            availableBytes = free
        }

        let usedBytes = max(0, totalBytes - availableBytes)

        let home = fm.homeDirectoryForCurrentUser
        let appsBytes = SafetyPolicy.directorySize(at: URL(fileURLWithPath: "/Applications"))
            + SafetyPolicy.directorySize(at: home.appendingPathComponent("Applications"))
        let cachesBytes = SafetyPolicy.directorySize(at: home.appendingPathComponent("Library/Caches"))
            + SafetyPolicy.directorySize(at: home.appendingPathComponent("Library/Logs"))
        let documentsBytes = SafetyPolicy.directorySize(at: home.appendingPathComponent("Documents"))
            + SafetyPolicy.directorySize(at: home.appendingPathComponent("Desktop"))
        let downloadsBytes = SafetyPolicy.directorySize(at: home.appendingPathComponent("Downloads"))

        let accounted = appsBytes + cachesBytes + documentsBytes + downloadsBytes
        let otherBytes = max(0, usedBytes - accounted)

        let segments = [
            StorageSegment(id: "apps", title: "Applications", bytes: appsBytes, colorName: "blue"),
            StorageSegment(id: "caches", title: "Caches & Logs", bytes: cachesBytes, colorName: "orange"),
            StorageSegment(id: "docs", title: "Documents & Desktop", bytes: documentsBytes, colorName: "purple"),
            StorageSegment(id: "downloads", title: "Downloads", bytes: downloadsBytes, colorName: "teal"),
            StorageSegment(id: "system", title: "macOS & Other Data", bytes: otherBytes, colorName: "gray")
        ]

        return StorageOverview(
            totalBytes: totalBytes,
            usedBytes: usedBytes,
            availableBytes: availableBytes,
            applicationsBytes: appsBytes,
            cachesBytes: cachesBytes,
            documentsBytes: documentsBytes,
            downloadsBytes: downloadsBytes,
            recoverableBytes: estimatedRecoverableBytes,
            segments: segments
        )
    }
}
