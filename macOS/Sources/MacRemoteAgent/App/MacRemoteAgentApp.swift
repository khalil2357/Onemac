import SwiftUI
import AppKit
import MacRemoteCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var onOpenDashboard: (() -> Void)?
    var onPrepareFreshOpening: (() -> Void)?
    var onBeginEndingForQuit: ((@escaping @MainActor () -> Void) -> Void)?

    private var allowImmediateTerminate = false
    private var menuBarController: MenuBarStatusItemController?

    func configureMenuBarIfNeeded(coordinator: AgentCoordinator, onOpenDashboard: @escaping () -> Void) {
        self.onOpenDashboard = onOpenDashboard
        if menuBarController == nil {
            menuBarController = MenuBarStatusItemController(
                coordinator: coordinator,
                onOpenDashboard: onOpenDashboard
            )
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        menuBarController?.teardown()
        menuBarController = nil
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        let existing = findDashboardWindow()
        let dashboardVisible = existing?.isVisible == true
        if !flag || !dashboardVisible {
            onPrepareFreshOpening?()
        }
        if let existing {
            if existing.isMiniaturized {
                existing.deminiaturize(nil)
            }
            existing.alphaValue = 1.0
            existing.makeKeyAndOrderFront(nil)
        } else {
            onOpenDashboard?()
        }
        NSApp.activate(ignoringOtherApps: true)
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if allowImmediateTerminate {
            return .terminateNow
        }
        guard let onBeginEndingForQuit else {
            return .terminateNow
        }

        if let existing = findDashboardWindow() {
            if existing.isMiniaturized {
                existing.deminiaturize(nil)
            }
            existing.alphaValue = 1.0
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            onBeginEndingForQuit { [weak self] in
                self?.allowImmediateTerminate = true
                NSApp.reply(toApplicationShouldTerminate: true)
            }
        } else {
            onOpenDashboard?()
            NSApp.activate(ignoringOtherApps: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                guard let self else {
                    NSApp.reply(toApplicationShouldTerminate: true)
                    return
                }
                if let win = self.findDashboardWindow() {
                    win.alphaValue = 1.0
                    win.makeKeyAndOrderFront(nil)
                }
                if let beginEnding = self.onBeginEndingForQuit {
                    beginEnding { [weak self] in
                        self?.allowImmediateTerminate = true
                        NSApp.reply(toApplicationShouldTerminate: true)
                    }
                } else {
                    NSApp.reply(toApplicationShouldTerminate: true)
                }
            }
        }
        return .terminateLater
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func findDashboardWindow() -> NSWindow? {
        NSApp.windows.first(where: { $0.identifier?.rawValue == "OneMacDashboardWindow" })
            ?? NSApp.windows.first(where: { $0.canBecomeKey && $0.level == .normal })
    }
}

@main
struct MacRemoteAgentApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var coordinator = AgentCoordinator()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("OneMac", id: "dashboard") {
            DashboardView(coordinator: coordinator)
                .preferredColorScheme(.dark)
                .tint(OneMacVSCodeTheme.accent)
                .onAppear {
                    wireDelegateCallbacks()
                    NSApp.activate(ignoringOtherApps: true)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .sidebar) {
                Button(coordinator.isSidebarVisible ? "Hide Sidebar" : "Show Sidebar") {
                    coordinator.toggleSidebar()
                }
                .keyboardShortcut("k", modifiers: [.command])

                Button(coordinator.services.menuBarPrefs.isMonitorEnabled ? "Hide Menu Bar Monitor" : "Show Menu Bar Monitor") {
                    coordinator.services.setMenuBarMonitorEnabled(!coordinator.services.menuBarPrefs.isMonitorEnabled)
                }
            }
            CommandMenu("Navigate") {
                Button("Home") {
                    coordinator.selectTab(AgentCoordinator.homeTab)
                }
                .keyboardShortcut("0", modifiers: [.command])

                Button("Clean My Mac") {
                    coordinator.selectTab(AgentCoordinator.cleanMyMacTab)
                }
                .keyboardShortcut("1", modifiers: [.command])

                Button("YouTube") {
                    coordinator.selectTab(AgentCoordinator.youtubeTab)
                }
                .keyboardShortcut("2", modifiers: [.command])

                Button("Services") {
                    coordinator.selectTab(AgentCoordinator.servicesTab)
                }
                .keyboardShortcut("3", modifiers: [.command])

                Button("GitHub") {
                    coordinator.selectTab(AgentCoordinator.githubTab)
                }
                .keyboardShortcut("4", modifiers: [.command])

                Button("Project Hub") {
                    coordinator.selectTab(AgentCoordinator.projectHubTab)
                }
                .keyboardShortcut("5", modifiers: [.command])

                Button("Database Management") {
                    coordinator.selectTab(AgentCoordinator.databaseTab)
                }
                .keyboardShortcut("6", modifiers: [.command])
            }
        }
    }

    private func wireDelegateCallbacks() {
        let reopenBlock: () -> Void = {
            openWindow(id: "dashboard")
            NSApp.activate(ignoringOtherApps: true)
        }
        appDelegate.configureMenuBarIfNeeded(
            coordinator: coordinator,
            onOpenDashboard: reopenBlock
        )
        appDelegate.onPrepareFreshOpening = {
            coordinator.prepareFreshOpeningToHome()
        }
        appDelegate.onBeginEndingForQuit = { completion in
            coordinator.triggerEndingForApplicationQuit(completion: completion)
        }
    }
}
