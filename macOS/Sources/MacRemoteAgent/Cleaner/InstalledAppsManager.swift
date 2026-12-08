import Foundation
import AppKit

public enum InstalledAppsManager {
    public static func defaultSearchDirectories() -> [URL] {
        [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        ]
    }

    public static func scanInstalledApps(
        in directories: [URL] = defaultSearchDirectories(),
        onProgress: (@Sendable (String) -> Void)? = nil
    ) -> [InstalledAppItem] {
        let fm = FileManager.default
        let runningBundleIds = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier })
        let selfPath = Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL.path

        var apps: [InstalledAppItem] = []
        var seenPaths = Set<String>()

        for dir in directories {
            if Task.isCancelled { return apps }
            guard let contents = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { continue }

            for appURL in contents where appURL.pathExtension.lowercased() == "app" {
                if Task.isCancelled { return apps }
                let resolved = appURL.resolvingSymlinksInPath().standardizedFileURL
                guard !seenPaths.contains(resolved.path) else { continue }
                seenPaths.insert(resolved.path)

                onProgress?("Inspecting \(resolved.deletingPathExtension().lastPathComponent)…")

                let bundle = Bundle(url: resolved)
                let bundleId = bundle?.bundleIdentifier
                let version = (bundle?.infoDictionary?["CFBundleShortVersionString"] as? String)
                    ?? (bundle?.infoDictionary?["CFBundleVersion"] as? String)
                    ?? "—"
                let displayName = resolved.deletingPathExtension().lastPathComponent
                let size = SafetyPolicy.directorySize(at: resolved)
                let icon = NSWorkspace.shared.icon(forFile: resolved.path)
                let isSystem = resolved.path.hasPrefix("/System/") || (bundleId?.hasPrefix("com.apple.") == true)
                let isSelf = (Bundle.main.bundleURL.pathExtension == "app" && resolved.path == selfPath) || bundleId == "com.macremote.agent"
                let parentDir = resolved.deletingLastPathComponent()
                let isWritable = fm.isWritableFile(atPath: parentDir.path) && fm.isDeletableFile(atPath: resolved.path) && !isSystem && !isSelf
                let isRunning = bundleId.map { runningBundleIds.contains($0) } ?? false
                let related = (isSystem || isSelf) ? [] : findRelatedSupportFiles(bundleId: bundleId, appName: displayName)

                apps.append(
                    InstalledAppItem(
                        url: resolved,
                        name: displayName,
                        bundleId: bundleId,
                        version: version,
                        size: size,
                        icon: icon,
                        isUserWritable: isWritable,
                        isSystemApp: isSystem,
                        isSelfApp: isSelf,
                        isRunning: isRunning,
                        relatedSupportURLs: related
                    )
                )
            }
        }

        return apps.sorted { $0.size > $1.size }
    }

    public static func findRelatedSupportFiles(bundleId: String?, appName: String) -> [URL] {
        let fm = FileManager.default
        let lib = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library", isDirectory: true)
        var candidates: [URL] = []

        if let bundleId, !bundleId.isEmpty, !bundleId.hasPrefix("com.apple."), bundleId != "com.macremote.agent" {
            candidates.append(lib.appendingPathComponent("Caches/\(bundleId)"))
            candidates.append(lib.appendingPathComponent("Preferences/\(bundleId).plist"))
            candidates.append(lib.appendingPathComponent("Saved Application State/\(bundleId).savedState"))
            candidates.append(lib.appendingPathComponent("Application Support/\(bundleId)"))
            candidates.append(lib.appendingPathComponent("Logs/\(bundleId)"))
        }
        if !appName.isEmpty, appName != "OneMac" {
            candidates.append(lib.appendingPathComponent("Application Support/\(appName)"))
        }

        var existing: [URL] = []
        var seen = Set<String>()
        for url in candidates {
            let resolved = url.resolvingSymlinksInPath().standardizedFileURL
            if !seen.contains(resolved.path), fm.fileExists(atPath: resolved.path) {
                seen.insert(resolved.path)
                existing.append(resolved)
            }
        }
        return existing
    }

    public static func openApp(_ app: InstalledAppItem) {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: app.url, configuration: config) { _, _ in }
    }

    public static func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Safely renames the `.app` bundle directory on disk without altering `Info.plist`, bundle ID, or signed binaries.
    public static func renameApp(
        _ app: InstalledAppItem,
        to newDisplayName: String,
        allowedAppRoots: [URL] = defaultSearchDirectories()
    ) throws -> URL {
        let trimmed = newDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ".app", with: "", options: [.caseInsensitive, .anchored])
        guard !trimmed.isEmpty, !trimmed.contains("/"), !trimmed.contains(":"), trimmed != ".", trimmed != ".." else {
            throw SafetyValidationError.invalidAppName("Enter a valid application name without '/' or ':'.")
        }
        guard !app.isSelfApp else {
            throw SafetyValidationError.selfAppProtected
        }
        guard !app.isSystemApp else {
            throw SafetyValidationError.protectedSystemPath(app.url.path)
        }
        if app.isRunning {
            throw SafetyValidationError.invalidAppName("Quit \(app.name) before renaming it.")
        }

        try SafetyPolicy.validateDeletable(app.url, allowedRoots: allowedAppRoots)

        let destination = app.url.deletingLastPathComponent().appendingPathComponent("\(trimmed).app")
        if FileManager.default.fileExists(atPath: destination.path) {
            throw SafetyValidationError.invalidAppName("\(trimmed).app already exists in this folder.")
        }

        try FileManager.default.moveItem(at: app.url, to: destination)
        return destination
    }

    public static func uninstallApp(
        _ app: InstalledAppItem,
        includeSupportFiles: Bool,
        allowedAppRoots: [URL] = defaultSearchDirectories()
    ) throws -> CleanOperationReport {
        guard !app.isSelfApp else {
            throw SafetyValidationError.selfAppProtected
        }
        guard !app.isSystemApp else {
            throw SafetyValidationError.protectedSystemPath(app.url.path)
        }
        if app.isRunning {
            throw SafetyValidationError.invalidAppName("Quit \(app.name) before uninstalling it.")
        }

        var targets: [(url: URL, size: Int64)] = [(app.url, app.size)]
        let libRoot = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library", isDirectory: true)
        var allowedRoots = allowedAppRoots
        allowedRoots.append(libRoot)

        if includeSupportFiles {
            for supportURL in app.relatedSupportURLs {
                let sz = SafetyPolicy.directorySize(at: supportURL, checkCancellation: false)
                targets.append((supportURL, sz))
            }
        }

        return SafetyPolicy.moveToTrash(targets, allowedRoots: allowedRoots)
    }
}
