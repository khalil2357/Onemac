import Foundation

public enum JunkScanner {
    public static func allowedJunkRoots() -> [URL] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let lib = home.appendingPathComponent("Library", isDirectory: true)
        var roots: [URL] = [
            lib.appendingPathComponent("Caches", isDirectory: true),
            lib.appendingPathComponent("Logs", isDirectory: true),
            lib.appendingPathComponent("Developer/Xcode/DerivedData", isDirectory: true),
            URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true),
            URL(fileURLWithPath: "/Library/Caches", isDirectory: true),
            URL(fileURLWithPath: "/private/tmp", isDirectory: true)
        ]
        if let userTemp = URL(string: NSTemporaryDirectory()) {
            roots.append(userTemp)
        }
        return roots
    }

    public static func scan(onProgress: (@Sendable (String) -> Void)? = nil) -> [JunkItem] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let lib = home.appendingPathComponent("Library", isDirectory: true)
        let userCaches = lib.appendingPathComponent("Caches", isDirectory: true)
        let userLogs = lib.appendingPathComponent("Logs", isDirectory: true)

        var results: [JunkItem] = []

        // 1. Browser Caches
        let browserTargets: [(String, URL)] = [
            ("Safari Cache", userCaches.appendingPathComponent("com.apple.Safari")),
            ("Google Chrome Cache", userCaches.appendingPathComponent("Google/Chrome")),
            ("Firefox Cache", userCaches.appendingPathComponent("Firefox")),
            ("Brave Browser Cache", userCaches.appendingPathComponent("BraveSoftware/Brave-Browser")),
            ("Microsoft Edge Cache", userCaches.appendingPathComponent("Microsoft Edge")),
            ("Arc Browser Cache", userCaches.appendingPathComponent("company.thebrowser.Browser"))
        ]
        var coveredCacheNames: Set<String> = ["Google", "Firefox", "BraveSoftware", "Microsoft Edge", "company.thebrowser.Browser", "com.apple.Safari", "TemporaryItems", "Homebrew"]

        for (label, url) in browserTargets {
            if Task.isCancelled { return results }
            onProgress?("Scanning \(label)…")
            guard fm.fileExists(atPath: url.path) else { continue }
            let size = SafetyPolicy.directorySize(at: url)
            if size > 4096 {
                let mod = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
                results.append(JunkItem(url: url, name: label, category: .browserCaches, size: size, modifiedAt: mod))
            }
        }

        // 2. Application Caches (~/Library/Caches/* + readable /Library/Caches/*)
        let skipCachePrefixes = ["com.apple.bird", "com.apple.icloud", "CloudKit", "com.macremote.agent"]
        coveredCacheNames.formUnion(skipCachePrefixes)

        for cacheRoot in [userCaches, URL(fileURLWithPath: "/Library/Caches", isDirectory: true)] {
            if Task.isCancelled { return results }
            onProgress?("Scanning \(cacheRoot.path)…")
            guard let children = try? fm.contentsOfDirectory(
                at: cacheRoot,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for itemURL in children {
                if Task.isCancelled { return results }
                let name = itemURL.lastPathComponent
                if cacheRoot == userCaches && coveredCacheNames.contains(name) { continue }
                if skipCachePrefixes.contains(where: { name.hasPrefix($0) }) { continue }
                guard fm.isDeletableFile(atPath: itemURL.path) else { continue }
                let size = SafetyPolicy.directorySize(at: itemURL)
                if size > 64 * 1024 {
                    let mod = (try? itemURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
                    results.append(JunkItem(url: itemURL, name: name, category: .appCaches, size: size, modifiedAt: mod))
                }
            }
        }

        // 3. Logs & Diagnostics
        if !Task.isCancelled {
            onProgress?("Scanning Logs & Diagnostics…")
            if let logChildren = try? fm.contentsOfDirectory(
                at: userLogs,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) {
                for logURL in logChildren {
                    if Task.isCancelled { return results }
                    let size = SafetyPolicy.directorySize(at: logURL)
                    if size > 1024 {
                        let mod = (try? logURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
                        results.append(JunkItem(url: logURL, name: logURL.lastPathComponent, category: .logs, size: size, modifiedAt: mod))
                    }
                }
            }
        }

        // 4. Temporary Files (user-owned only)
        if !Task.isCancelled {
            onProgress?("Scanning Temporary Files…")
            let uid = getuid()
            let tempRoots = [
                URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true),
                userCaches.appendingPathComponent("TemporaryItems", isDirectory: true),
                URL(fileURLWithPath: "/private/tmp", isDirectory: true)
            ]
            var seenTempPaths = Set<String>()
            for tRoot in tempRoots {
                let resolvedRoot = tRoot.resolvingSymlinksInPath().path
                guard !seenTempPaths.contains(resolvedRoot) else { continue }
                seenTempPaths.insert(resolvedRoot)
                guard let tempChildren = try? fm.contentsOfDirectory(
                    at: tRoot,
                    includingPropertiesForKeys: [.contentModificationDateKey],
                    options: []
                ) else { continue }
                for itemURL in tempChildren {
                    if Task.isCancelled { return results }
                    guard let attrs = try? fm.attributesOfItem(atPath: itemURL.path),
                          let owner = attrs[.ownerAccountID] as? NSNumber,
                          owner.uint32Value == uid,
                          fm.isDeletableFile(atPath: itemURL.path) else {
                        continue
                    }
                    let size = SafetyPolicy.directorySize(at: itemURL)
                    if size > 1024 {
                        let mod = (attrs[.modificationDate] as? Date) ?? Date()
                        results.append(JunkItem(url: itemURL, name: itemURL.lastPathComponent, category: .tempFiles, size: size, modifiedAt: mod))
                    }
                }
            }
        }

        // 5. Developer Caches (unchecked by default for safety)
        if !Task.isCancelled {
            onProgress?("Scanning Developer Caches…")
            let devTargets: [(String, URL)] = [
                ("Xcode DerivedData", lib.appendingPathComponent("Developer/Xcode/DerivedData")),
                ("Homebrew Download Cache", userCaches.appendingPathComponent("Homebrew"))
            ]
            for (label, url) in devTargets {
                if Task.isCancelled { return results }
                guard fm.fileExists(atPath: url.path) else { continue }
                let size = SafetyPolicy.directorySize(at: url)
                if size > 1024 * 1024 {
                    let mod = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
                    results.append(JunkItem(url: url, name: label, category: .developerCaches, size: size, modifiedAt: mod, isSelected: false))
                }
            }
        }

        return results.sorted { $0.size > $1.size }
    }

    public static func clean(items: [JunkItem]) -> CleanOperationReport {
        let pairs = items.map { ($0.url, $0.size) }
        return SafetyPolicy.moveToTrash(pairs, allowedRoots: allowedJunkRoots())
    }
}
