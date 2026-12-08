import Foundation
import AppKit

public enum CleanerTab: Int, CaseIterable, Identifiable, Sendable {
    case storage = 0
    case junk = 1
    case largeFiles = 2
    case applications = 3

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .storage: return "Storage"
        case .junk: return "Junk Scanner"
        case .largeFiles: return "Large Files"
        case .applications: return "Applications"
        }
    }

    public var iconName: String {
        switch self {
        case .storage: return "internaldrive"
        case .junk: return "sparkles"
        case .largeFiles: return "doc.text.magnifyingglass"
        case .applications: return "square.grid.2x2"
        }
    }
}

public enum JunkCategory: String, CaseIterable, Identifiable, Sendable {
    case appCaches = "Application Caches"
    case browserCaches = "Browser Caches"
    case logs = "Logs & Diagnostics"
    case tempFiles = "Temporary Files"
    case developerCaches = "Developer Caches"

    public var id: String { rawValue }

    public var iconName: String {
        switch self {
        case .appCaches: return "square.stack.3d.up"
        case .browserCaches: return "globe"
        case .logs: return "doc.plaintext"
        case .tempFiles: return "clock.arrow.circlepath"
        case .developerCaches: return "hammer"
        }
    }
}

public struct JunkItem: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let url: URL
    public let category: JunkCategory
    public let size: Int64
    public let modifiedAt: Date
    public var isSelected: Bool

    public init(
        url: URL,
        name: String,
        category: JunkCategory,
        size: Int64,
        modifiedAt: Date,
        isSelected: Bool = true
    ) {
        self.id = url.path
        self.url = url
        self.name = name
        self.category = category
        self.size = size
        self.modifiedAt = modifiedAt
        self.isSelected = isSelected
    }
}

public enum LargeFileThreshold: Int64, CaseIterable, Identifiable, Sendable {
    case mb100 = 104_857_600
    case mb500 = 524_288_000
    case gb1 = 1_073_741_824

    public var id: Int64 { rawValue }

    public var label: String {
        switch self {
        case .mb100: return "> 100 MB"
        case .mb500: return "> 500 MB"
        case .gb1: return "> 1 GB"
        }
    }
}

public enum LargeFileSortOrder: String, CaseIterable, Identifiable, Sendable {
    case sizeDesc = "Largest First"
    case sizeAsc = "Smallest First"
    case dateDesc = "Newest First"
    case nameAsc = "Name A–Z"

    public var id: String { rawValue }
}

public struct LargeFileItem: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let url: URL
    public let size: Int64
    public let fileType: String
    public let modifiedAt: Date
    public var isSelected: Bool

    public init(
        url: URL,
        name: String,
        size: Int64,
        fileType: String,
        modifiedAt: Date,
        isSelected: Bool = false
    ) {
        self.id = url.path
        self.url = url
        self.name = name
        self.size = size
        self.fileType = fileType
        self.modifiedAt = modifiedAt
        self.isSelected = isSelected
    }
}

public enum AppSortOrder: String, CaseIterable, Identifiable, Sendable {
    case sizeDesc = "Largest First"
    case nameAsc = "Name A–Z"
    case versionDesc = "Version"

    public var id: String { rawValue }
}

public struct InstalledAppItem: Identifiable, @unchecked Sendable {
    public let id: String
    public var name: String
    public var url: URL
    public let bundleId: String?
    public let version: String
    public let size: Int64
    public let icon: NSImage
    public let isUserWritable: Bool
    public let isSystemApp: Bool
    public let isSelfApp: Bool
    public let isRunning: Bool
    public let relatedSupportURLs: [URL]

    public init(
        url: URL,
        name: String,
        bundleId: String?,
        version: String,
        size: Int64,
        icon: NSImage,
        isUserWritable: Bool,
        isSystemApp: Bool,
        isSelfApp: Bool,
        isRunning: Bool,
        relatedSupportURLs: [URL]
    ) {
        self.id = url.path
        self.url = url
        self.name = name
        self.bundleId = bundleId
        self.version = version
        self.size = size
        self.icon = icon
        self.isUserWritable = isUserWritable
        self.isSystemApp = isSystemApp
        self.isSelfApp = isSelfApp
        self.isRunning = isRunning
        self.relatedSupportURLs = relatedSupportURLs
    }
}

public struct StorageSegment: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let bytes: Int64
    public let colorName: String

    public init(id: String, title: String, bytes: Int64, colorName: String) {
        self.id = id
        self.title = title
        self.bytes = bytes
        self.colorName = colorName
    }
}

public struct StorageOverview: Sendable {
    public let totalBytes: Int64
    public let usedBytes: Int64
    public let availableBytes: Int64
    public let applicationsBytes: Int64
    public let cachesBytes: Int64
    public let documentsBytes: Int64
    public let downloadsBytes: Int64
    public let recoverableBytes: Int64
    public let segments: [StorageSegment]

    public init(
        totalBytes: Int64,
        usedBytes: Int64,
        availableBytes: Int64,
        applicationsBytes: Int64,
        cachesBytes: Int64,
        documentsBytes: Int64,
        downloadsBytes: Int64,
        recoverableBytes: Int64,
        segments: [StorageSegment]
    ) {
        self.totalBytes = totalBytes
        self.usedBytes = usedBytes
        self.availableBytes = availableBytes
        self.applicationsBytes = applicationsBytes
        self.cachesBytes = cachesBytes
        self.documentsBytes = documentsBytes
        self.downloadsBytes = downloadsBytes
        self.recoverableBytes = recoverableBytes
        self.segments = segments
    }
}

public struct CleanOperationReport: Sendable {
    public let trashedCount: Int
    public let freedBytes: Int64
    public let failures: [String]
}
