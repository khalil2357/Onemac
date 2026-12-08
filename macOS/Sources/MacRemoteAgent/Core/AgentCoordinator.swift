import Foundation
import SwiftUI
import AppKit

@MainActor
public final class AgentCoordinator: ObservableObject {
    public static let homeTab = -1
    public static let cleanMyMacTab = 0
    public static let youtubeTab = 1
    public static let servicesTab = 2
    public static let githubTab = 3
    public static let projectHubTab = 4
    public static let databaseTab = 5

    private static let sidebarVisibilityKey = "OneMac.isSidebarVisible"
    private static let sidebarWidthKey = "OneMac.mainSidebarWidth"

    @Published public var selectedTab: Int = AgentCoordinator.homeTab
    @Published public var isSidebarVisible: Bool {
        didSet {
            UserDefaults.standard.set(isSidebarVisible, forKey: Self.sidebarVisibilityKey)
        }
    }
    @Published public var mainSidebarWidth: CGFloat {
        didSet {
            UserDefaults.standard.set(Double(mainSidebarWidth), forKey: Self.sidebarWidthKey)
        }
    }
    @Published public var launchAtLogin = false
    @Published public var errorMessage: String?

    public let cleaner = CleanerCoordinator()
    public let youtube = YouTubeCoordinator()
    public let services = ServicesCoordinator()
    public let github: GitHubCoordinator
    public let projectHub = ProjectHubCoordinator()
    public let databaseManager = DatabaseCoordinator()
    public var portManager: PortManagerCoordinator { services.portManager }
    public let openingState = OpeningAnimationState()
    public let homeState = HomeAnimationState()
    public let endingState = EndingAnimationState()

    public weak var mainWindow: NSWindow?
    private var isClosingWindowAfterEnding = false
    private var isTerminating = false

    public init(autoRestoreSession: Bool = true) {
        self.github = GitHubCoordinator(autoRestoreSession: autoRestoreSession)
        if UserDefaults.standard.object(forKey: Self.sidebarVisibilityKey) != nil {
            self.isSidebarVisible = UserDefaults.standard.bool(forKey: Self.sidebarVisibilityKey)
        } else {
            self.isSidebarVisible = true
        }
        let savedW = UserDefaults.standard.double(forKey: Self.sidebarWidthKey)
        self.mainSidebarWidth = (savedW >= 150 && savedW <= 360) ? CGFloat(savedW) : 206
        launchAtLogin = LaunchAtLoginManager.isEnabled()
        projectHub.bind(databaseCoordinator: databaseManager, githubCoordinator: github)
    }

    public func selectTab(_ tab: Int) {
        selectedTab = tab
        if tab == Self.homeTab && openingState.isFinished {
            homeState.playFromStart()
        }
    }

    public func prepareFreshOpeningToHome() {
        isClosingWindowAfterEnding = false
        endingState.reset()
        selectedTab = Self.homeTab
        homeState.reset()
        openingState.restart()
    }

    public func triggerEndingAndCloseWindow(_ window: NSWindow) {
        if endingState.isPresented || isClosingWindowAfterEnding {
            return
        }
        isClosingWindowAfterEnding = true
        openingState.isFinished = true
        endingState.play { [weak self, weak window] in
            guard let self else { return }
            self.finishWindowClose(window)
        }
    }

    public func triggerEndingForApplicationQuit(completion: @escaping @MainActor () -> Void) {
        isTerminating = true
        openingState.isFinished = true
        projectHub.stopAllManagedServers()
        databaseManager.stopWebServer()
        if endingState.isPresented {
            endingState.appendCompletion(completion)
            return
        }
        endingState.play { [weak self] in
            self?.isClosingWindowAfterEnding = false
            completion()
        }
    }

    private func finishWindowClose(_ window: NSWindow?) {
        if isTerminating {
            return
        }
        guard let window else {
            isClosingWindowAfterEnding = false
            endingState.reset()
            selectedTab = Self.homeTab
            homeState.reset()
            openingState.resetToPending()
            return
        }

        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.16
            window.animator().alphaValue = 0
        }, completionHandler: { [weak self, weak window] in
            Task { @MainActor [weak self, weak window] in
                guard let self, !self.isTerminating else { return }
                if let window {
                    window.close()
                    window.alphaValue = 1.0
                }
                self.isClosingWindowAfterEnding = false
                self.endingState.reset()
                self.selectedTab = Self.homeTab
                self.homeState.reset()
                self.openingState.resetToPending()
            }
        })
    }

    public func toggleSidebar() {
        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
            isSidebarVisible.toggle()
        }
    }

    public func toggleLaunchAtLogin(_ enabled: Bool) {
        do {
            try LaunchAtLoginManager.setEnabled(enabled)
            launchAtLogin = enabled
        } catch {
            errorMessage = "Launch at login error: \(error.localizedDescription)"
        }
    }

    public func toggleFullScreen() {
        NSApp.keyWindow?.toggleFullScreen(nil)
    }
}
