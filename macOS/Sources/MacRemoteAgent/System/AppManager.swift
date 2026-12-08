import Foundation
import AppKit
import ApplicationServices

public enum AppManager {

    public static func listRunningApps() -> [AppInfo] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .map { app in
                AppInfo(
                    pid: app.processIdentifier,
                    name: app.localizedName ?? "Unknown",
                    bundleId: app.bundleIdentifier,
                    isActive: app.isActive,
                    isHidden: app.isHidden
                )
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    @discardableResult
    public static func launchApp(nameOrBundleId: String) async -> Bool {
        let query = nameOrBundleId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return false }

        // 1. Try bundle ID directly
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: query) {
            return await openApplication(at: url)
        }

        // 2. Search standard application directories
        let searchDirs = [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/System/Applications"),
            URL(fileURLWithPath: "/System/Applications/Utilities"),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")
        ]

        let normalized = query.lowercased().replacingOccurrences(of: ".app", with: "")
        var bestMatch: URL?

        for dir in searchDirs {
            guard let items = try? FileManager.default.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { continue }

            for item in items where item.pathExtension.lowercased() == "app" {
                let base = item.deletingPathExtension().lastPathComponent.lowercased()
                if base == normalized {
                    return await openApplication(at: item)
                }
                if bestMatch == nil && base.contains(normalized) {
                    bestMatch = item
                }
            }
        }

        if let bestMatch {
            return await openApplication(at: bestMatch)
        }
        return false
    }

    private static func openApplication(at url: URL) async -> Bool {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        return await withCheckedContinuation { continuation in
            NSWorkspace.shared.openApplication(at: url, configuration: config) { app, error in
                continuation.resume(returning: app != nil && error == nil)
            }
        }
    }

    public static func performAction(pid: Int32, action: String) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return false }
        switch action.lowercased() {
        case "activate", "switch":
            return app.activate(options: [.activateAllWindows])
        case "hide":
            return app.hide()
        case "unhide":
            return app.unhide()
        case "minimize":
            return minimizeFrontWindow(pid: pid)
        case "close":
            return closeFrontWindow(pid: pid)
        case "quit":
            return app.terminate()
        case "forcequit":
            return app.forceTerminate()
        default:
            return false
        }
    }

    private static func minimizeFrontWindow(pid: Int32) -> Bool {
        let appElement = AXUIElementCreateApplication(pid)
        var focusedWindow: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &focusedWindow) == .success,
              let win = focusedWindow else {
            return false
        }
        return AXUIElementSetAttributeValue(win as! AXUIElement, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success
    }

    private static func closeFrontWindow(pid: Int32) -> Bool {
        let appElement = AXUIElementCreateApplication(pid)
        var focusedWindow: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &focusedWindow) == .success,
              let win = focusedWindow else {
            return false
        }
        var closeButton: CFTypeRef?
        guard AXUIElementCopyAttributeValue(win as! AXUIElement, kAXCloseButtonAttribute as CFString, &closeButton) == .success,
              let btn = closeButton else {
            return false
        }
        return AXUIElementPerformAction(btn as! AXUIElement, kAXPressAction as CFString) == .success
    }
}
