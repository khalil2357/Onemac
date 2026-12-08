import SwiftUI
import AppKit

public struct DashboardView: View {
    @ObservedObject var coordinator: AgentCoordinator
    @ObservedObject private var openingState: OpeningAnimationState
    @ObservedObject private var endingState: EndingAnimationState
    @ObservedObject private var youtube: YouTubeCoordinator
    @Environment(\.colorScheme) private var colorScheme

    public init(coordinator: AgentCoordinator) {
        self.coordinator = coordinator
        self.openingState = coordinator.openingState
        self.endingState = coordinator.endingState
        self.youtube = coordinator.youtube
    }

    public var body: some View {
        ZStack(alignment: .topLeading) {
            OneMacMinimalGradientBackground()

            HStack(spacing: 0) {
                sidebarView
                    .frame(width: coordinator.isSidebarVisible ? coordinator.mainSidebarWidth : 0)
                    .opacity(coordinator.isSidebarVisible ? 1 : 0)
                    .clipped()
                    .allowsHitTesting(coordinator.isSidebarVisible)

                if coordinator.isSidebarVisible {
                    OneMacVerticalSplitHandle(
                        width: $coordinator.mainSidebarWidth,
                        minWidth: 150,
                        maxWidth: 320,
                        onDoubleTap: { coordinator.toggleSidebar() }
                    )
                    .transition(.opacity)
                }

                ZStack {
                    if youtube.hasLoadedSession || coordinator.selectedTab == AgentCoordinator.youtubeTab {
                        YouTubeView(coordinator: coordinator.youtube)
                            .ignoresSafeArea(.container, edges: .top)
                            .opacity(coordinator.selectedTab == AgentCoordinator.youtubeTab ? 1 : 0.001)
                            .allowsHitTesting(coordinator.selectedTab == AgentCoordinator.youtubeTab)
                            .zIndex(coordinator.selectedTab == AgentCoordinator.youtubeTab ? 2 : 0)
                    }

                    if coordinator.selectedTab != AgentCoordinator.youtubeTab {
                        Group {
                            switch coordinator.selectedTab {
                            case AgentCoordinator.homeTab:
                                HomeView(coordinator: coordinator, state: coordinator.homeState)
                                    .ignoresSafeArea(.container, edges: .top)
                            case AgentCoordinator.cleanMyMacTab:
                                CleanMyMacView(cleaner: coordinator.cleaner)
                                    .padding(.top, 28)
                                    .padding(.horizontal, 12)
                                    .padding(.bottom, 10)
                                    .oneMacLiquidGlass(cornerRadius: 16, interactive: false, tintOpacity: 0.04)
                            case AgentCoordinator.servicesTab:
                                ServicesView(services: coordinator.services)
                                    .padding(.top, 28)
                                    .padding(.horizontal, 12)
                                    .padding(.bottom, 10)
                                    .oneMacLiquidGlass(cornerRadius: 16, interactive: false, tintOpacity: 0.04)
                            case AgentCoordinator.githubTab:
                                GitHubRootView(github: coordinator.github)
                                    .padding(.top, 28)
                                    .padding(.horizontal, 12)
                                    .padding(.bottom, 10)
                                    .oneMacLiquidGlass(cornerRadius: 16, interactive: false, tintOpacity: 0.04)
                            case AgentCoordinator.projectHubTab:
                                ProjectHubView(
                                    hub: coordinator.projectHub,
                                    db: coordinator.databaseManager,
                                    github: coordinator.github,
                                    onOpenDatabaseTab: {
                                        coordinator.selectTab(AgentCoordinator.databaseTab)
                                    }
                                )
                                .padding(.top, coordinator.isSidebarVisible ? 4 : 26)
                                .padding(.horizontal, 2)
                                .padding(.bottom, 2)
                            default:
                                DatabaseManagementView(
                                    db: coordinator.databaseManager,
                                    hub: coordinator.projectHub
                                )
                                .padding(.top, coordinator.isSidebarVisible ? 4 : 26)
                                .padding(.horizontal, 2)
                                .padding(.bottom, 2)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(OneMacMinimalGradientBackground())
                        .zIndex(1)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(.spring(response: 0.28, dampingFraction: 0.88), value: coordinator.selectedTab)
            }
            .animation(.spring(response: 0.30, dampingFraction: 0.86), value: coordinator.isSidebarVisible)

            if !openingState.isFinished && !endingState.isPresented {
                HelloSplashView(state: openingState)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .zIndex(10)
            }

            if endingState.isPresented {
                EndingSplashView(state: endingState)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .zIndex(20)
            }
        }
        .preferredColorScheme(.dark)
        .tint(OneMacVSCodeTheme.accent)
        .ignoresSafeArea(.container, edges: .top)
        .background(
            WindowFullScreenConfigurator(coordinator: coordinator)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
        )
        .frame(minWidth: 640, minHeight: 440)
    }

    private var sidebarView: some View {
        VStack(alignment: .leading, spacing: 5) {
            Spacer().frame(height: 30)

            sidebarButton(title: "Home", tag: AgentCoordinator.homeTab)
            sidebarButton(title: "Clean My Mac", tag: AgentCoordinator.cleanMyMacTab)
            sidebarButton(title: "YouTube", tag: AgentCoordinator.youtubeTab)
            sidebarButton(title: "Services", tag: AgentCoordinator.servicesTab)
            sidebarButton(title: "GitHub", tag: AgentCoordinator.githubTab)
            sidebarButton(title: "Project Hub", tag: AgentCoordinator.projectHubTab)
            sidebarButton(title: "Database Management", tag: AgentCoordinator.databaseTab)

            Spacer()

            if youtube.nowPlaying.hasActiveMedia {
                sidebarYouTubePlayerCard
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .oneMacLiquidGlass(cornerRadius: 16, interactive: false, tintOpacity: 0.06)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: youtube.nowPlaying.hasActiveMedia)
    }

    private var sidebarYouTubePlayerCard: some View {
        let track = youtube.nowPlaying
        return VStack(alignment: .leading, spacing: 8) {
            Button {
                coordinator.selectTab(AgentCoordinator.youtubeTab)
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(track.isPlaying ? OneMacVSCodeTheme.runningGreen : OneMacVSCodeTheme.warmYellowAccent)
                        .frame(width: 7, height: 7)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(track.title.isEmpty ? "YouTube Playing" : track.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(OneMacVSCodeTheme.foreground)
                            .lineLimit(1)
                        if !track.artist.isEmpty {
                            Text(track.artist)
                                .font(.caption2)
                                .foregroundStyle(OneMacVSCodeTheme.placeholderForeground)
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                }
            }
            .buttonStyle(.plain)

            HStack(spacing: 10) {
                Button {
                    youtube.previousTrack()
                } label: {
                    Image(systemName: "backward.fill")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(OneMacVSCodeTheme.foreground)
                .help("Previous")

                Button {
                    youtube.togglePlayPause()
                } label: {
                    Image(systemName: track.isPlaying ? "pause.fill" : "play.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 22)
                        .background(OneMacVSCodeTheme.accent, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(track.isPlaying ? "Pause" : "Play")

                Button {
                    youtube.nextTrack()
                } label: {
                    Image(systemName: "forward.fill")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(OneMacVSCodeTheme.foreground)
                .help("Next")

                Spacer()

                Button {
                    youtube.toggleMute()
                } label: {
                    Image(systemName: volumeIconName(track))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(track.isMuted ? OneMacVSCodeTheme.syntaxError : OneMacVSCodeTheme.syntaxVariable)
                }
                .buttonStyle(.borderless)
                .help(track.isMuted ? "Unmute" : "Mute")
            }

            Slider(
                value: Binding(
                    get: { track.isMuted ? 0.0 : track.volume },
                    set: { youtube.setVolume($0) }
                ),
                in: 0.0...1.0
            )
            .controlSize(.mini)
            .tint(OneMacVSCodeTheme.accent)
        }
        .padding(10)
        .background(OneMacVSCodeTheme.editorBackground.opacity(0.92), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(OneMacVSCodeTheme.borderStrong, lineWidth: 0.75)
        )
    }

    private func volumeIconName(_ track: YouTubeNowPlayingState) -> String {
        if track.isMuted || track.volume <= 0.01 {
            return "speaker.slash.fill"
        }
        if track.volume < 0.45 {
            return "speaker.wave.1.fill"
        }
        return "speaker.wave.2.fill"
    }

    private func sidebarButton(title: String, tag: Int) -> some View {
        let isSelected = coordinator.selectedTab == tag
        return Button {
            coordinator.selectTab(tag)
        } label: {
            Text(title)
                .font(.body.weight(isSelected ? .semibold : .regular))
                .lineLimit(1)
                .foregroundStyle(sidebarTextColor(isSelected: isSelected))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(sidebarSelectionFill)
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(
                                    Color.white.opacity(colorScheme == .dark ? 0.34 : 0.45),
                                    lineWidth: 0.9
                                )
                        )
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func sidebarTextColor(isSelected: Bool) -> Color {
        if isSelected {
            return .white
        }
        return OneMacVSCodeTheme.menuForeground
    }

    private var sidebarSelectionFill: AnyShapeStyle {
        AnyShapeStyle(
            LinearGradient(
                colors: [OneMacVSCodeTheme.accent, OneMacVSCodeTheme.accentHover.opacity(0.88)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
    }
}

private struct WindowFullScreenConfigurator: NSViewRepresentable {
    @ObservedObject var coordinator: AgentCoordinator

    @MainActor
    final class WindowHookCoordinator: NSObject {
        weak var agentCoordinator: AgentCoordinator?
        weak var hookedWindow: NSWindow?
        var keyMonitor: Any?

        init(agentCoordinator: AgentCoordinator) {
            self.agentCoordinator = agentCoordinator
        }

        @objc func handleCloseButton(_ sender: Any?) {
            guard let window = hookedWindow, let agentCoordinator else { return }
            agentCoordinator.triggerEndingAndCloseWindow(window)
        }

        func attach(to window: NSWindow, coordinator: AgentCoordinator) {
            self.agentCoordinator = coordinator
            coordinator.mainWindow = window
            window.identifier = NSUserInterfaceItemIdentifier("OneMacDashboardWindow")
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.collectionBehavior.insert(.fullScreenPrimary)

            if hookedWindow !== window {
                hookedWindow = window
                if let closeBtn = window.standardWindowButton(.closeButton) {
                    closeBtn.target = self
                    closeBtn.action = #selector(handleCloseButton(_:))
                }
                if keyMonitor == nil {
                    keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                        guard Thread.isMainThread else { return event }
                        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                        let chars = event.charactersIgnoringModifiers?.lowercased()
                        guard flags == .command, chars == "w" else { return event }
                        let consumed: Bool = MainActor.assumeIsolated {
                            guard let self,
                                  let win = self.hookedWindow,
                                  let agentCoordinator = self.agentCoordinator,
                                  NSApp.keyWindow === win,
                                  win.attachedSheet == nil else {
                                return false
                            }
                            agentCoordinator.triggerEndingAndCloseWindow(win)
                            return true
                        }
                        return consumed ? nil : event
                    }
                }
            }
        }

        func detach() {
            if let monitor = keyMonitor {
                NSEvent.removeMonitor(monitor)
                keyMonitor = nil
            }
        }
    }

    func makeCoordinator() -> WindowHookCoordinator {
        WindowHookCoordinator(agentCoordinator: coordinator)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            context.coordinator.attach(to: window, coordinator: coordinator)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            guard let window = nsView.window else { return }
            context.coordinator.attach(to: window, coordinator: coordinator)
        }
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: WindowHookCoordinator) {
        coordinator.detach()
    }
}
