import Foundation

public enum SafetyValidationError: Error, LocalizedError, Equatable {
    case protectedSystemPath(String)
    case outsideAllowedUserScope(String)
    case selfAppProtected
    case doesNotExist(String)
    case invalidAppName(String)

    public var errorDescription: String? {
        switch self {
        case .protectedSystemPath(let path):
            return "Blocked: \(path) is a protected macOS system path."
        case .outsideAllowedUserScope(let path):
            return "Blocked: \(path) is outside safe user-deletable locations."
        case .selfAppProtected:
            return "Blocked: OneMac cannot modify or uninstall itself."
        case .doesNotExist(let path):
            return "Item no longer exists: \(path)"
        case .invalidAppName(let reason):
            return reason
        }
    }
}

public enum SafetyPolicy {
    private static let forbiddenExactPaths: Set<String> = [
        "/",
        "/System",
        "/Applications",
        "/Applications/Utilities",
        "/Library",
        "/Users",
        "/bin",
        "/sbin",
        "/usr",
        "/etc",
        "/var",
        "/private",
        "/private/var",
        "/private/etc",
        "/cores",
        "/dev"
    ]

    private static let forbiddenPrefixes: [String] = [
        "/System/",
        "/usr/",
        "/bin/",
        "/sbin/",
        "/Library/Apple/",
        "/private/var/db/",
        "/private/var/protected/",
        "/private/etc/",
        "/Applications/Utilities/"
    ]

    private static let protectedBundleIdPrefixes: [String] = [
        "com.apple.",
        "com.macremote.agent"
    ]

    public static func validateDeletable(_ url: URL, allowedRoots: [URL]? = nil) throws {
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        let path = resolved.path
        let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().standardizedFileURL.path

        if path == home {
            throw SafetyValidationError.protectedSystemPath(path)
        }
        if forbiddenExactPaths.contains(path) {
            throw SafetyValidationError.protectedSystemPath(path)
        }
        for prefix in forbiddenPrefixes where path.hasPrefix(prefix) {
            throw SafetyValidationError.protectedSystemPath(path)
        }

        let selfBundlePath = Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL.path
        if Bundle.main.bundleURL.pathExtension == "app" &&
            (path == selfBundlePath || path.hasPrefix(selfBundlePath + "/")) {
            throw SafetyValidationError.selfAppProtected
        }

        if let bundle = Bundle(url: resolved), let bid = bundle.bundleIdentifier {
            for protectedPrefix in protectedBundleIdPrefixes where bid.hasPrefix(protectedPrefix) {
                if bid == "com.macremote.agent" {
                    throw SafetyValidationError.selfAppProtected
                }
                throw SafetyValidationError.protectedSystemPath(path)
            }
        }

        if let allowedRoots {
            let matchesRoot = allowedRoots.contains { root in
                let rootResolved = root.resolvingSymlinksInPath().standardizedFileURL.path
                let normalizedRoot = rootResolved.hasSuffix("/") ? rootResolved : rootResolved + "/"
                return path != rootResolved && path.hasPrefix(normalizedRoot)
            }
            if !matchesRoot {
                throw SafetyValidationError.outsideAllowedUserScope(path)
            }
        }

        guard FileManager.default.fileExists(atPath: path) else {
            throw SafetyValidationError.doesNotExist(path)
        }
    }

    public static func moveToTrash(_ items: [(url: URL, size: Int64)], allowedRoots: [URL]? = nil) -> CleanOperationReport {
        var trashedCount = 0
        var freedBytes: Int64 = 0
        var failures: [String] = []

        for item in items {
            do {
                try validateDeletable(item.url, allowedRoots: allowedRoots)
                var resultingURL: NSURL?
                try FileManager.default.trashItem(at: item.url, resultingItemURL: &resultingURL)
                trashedCount += 1
                freedBytes += max(0, item.size)
            } catch {
                failures.append("\(item.url.lastPathComponent): \(error.localizedDescription)")
            }
        }

        return CleanOperationReport(trashedCount: trashedCount, freedBytes: freedBytes, failures: failures)
    }

    public static func directorySize(at url: URL, checkCancellation: Bool = true) -> Int64 {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey, .isSymbolicLinkKey]
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }

        if !isDir.boolValue {
            let vals = try? url.resourceValues(forKeys: Set(keys))
            return Int64(vals?.totalFileAllocatedSize ?? vals?.fileSize ?? 0)
        }

        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: keys,
            options: [],
            errorHandler: { _, _ in true }
        ) else {
            return 0
        }

        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if checkCancellation && Task.isCancelled { break }
            guard let vals = try? fileURL.resourceValues(forKeys: Set(keys)),
                  vals.isSymbolicLink != true,
                  vals.isRegularFile == true else {
                continue
            }
            total += Int64(vals.totalFileAllocatedSize ?? vals.fileSize ?? 0)
        }
        return total
    }
}
