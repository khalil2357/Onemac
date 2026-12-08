import SwiftUI
import CoreText
import CoreGraphics

@MainActor
public final class HomeAnimationState: ObservableObject {
    @Published public var drawProgress: CGFloat = 0
    @Published public var fillOpacity: Double = 0
    @Published public var flourishProgress: CGFloat = 0
    @Published public var cardsVisible: Bool = false
    @Published public var hoveredShortcutTag: Int?

    private var generation: UInt64 = 0
    private var hasPlayedOnce = false
    public let welcomeCaption: String

    public init() {
        self.welcomeCaption = Host.current().localizedName ?? "Welcome to OneMac"
    }

    public func playIfNeeded() {
        if !hasPlayedOnce {
            playFromStart()
        }
    }

    public func reset() {
        generation &+= 1
        hasPlayedOnce = false
        drawProgress = 0
        fillOpacity = 0
        flourishProgress = 0
        cardsVisible = false
        hoveredShortcutTag = nil
    }

    public func playFromStart() {
        generation &+= 1
        let currentGen = generation
        hasPlayedOnce = true

        drawProgress = 0
        fillOpacity = 0
        flourishProgress = 0
        cardsVisible = false

        DispatchQueue.main.async { [weak self] in
            guard let self, self.generation == currentGen else { return }
            withAnimation(.easeInOut(duration: 1.45)) {
                self.drawProgress = 1.0
            }
            withAnimation(.easeInOut(duration: 0.95).delay(0.25)) {
                self.flourishProgress = 1.0
            }
            withAnimation(.easeInOut(duration: 0.65).delay(0.45)) {
                self.fillOpacity = 1.0
            }
            withAnimation(.spring(response: 0.50, dampingFraction: 0.84).delay(0.28)) {
                self.cardsVisible = true
            }
        }

        // Watchdog guarantees Home hero & shortcut cards are always visible
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.9) { [weak self] in
            guard let self, self.generation == currentGen else { return }
            if self.drawProgress < 1.0 { self.drawProgress = 1.0 }
            if self.flourishProgress < 1.0 { self.flourishProgress = 1.0 }
            if self.fillOpacity < 1.0 { self.fillOpacity = 1.0 }
            if !self.cardsVisible { self.cardsVisible = true }
        }
    }
}

public struct HelloVectorData: Sendable {
    public let path: Path
    public let size: CGSize
    public let isMonoline: Bool
    public let baseFontSize: CGFloat

    public init(path: Path, size: CGSize, isMonoline: Bool, baseFontSize: CGFloat) {
        self.path = path
        self.size = size
        self.isMonoline = isMonoline
        self.baseFontSize = baseFontSize
    }
}

public enum MacOSHelloOutline {
    private static let appleHelloFontPath =
        "/System/Library/PrivateFrameworks/SetupAssistantSupportUI.framework/Versions/A/Resources/MacintoshSkeletal.otf"

    public static func helloVectorPath(fontSize: CGFloat = 112) -> HelloVectorData {
        buildPath(text: "onemac", fontSize: fontSize)
    }

    public static func buildPath(text: String, fontSize: CGFloat = 112) -> HelloVectorData {
        if let skeletalFont = loadAppleHelloFont(fontSize: fontSize) {
            let built = buildSkeletalStrokePath(text: text, font: skeletalFont, fontSize: fontSize)
            if !built.path.isEmpty && built.size.width > 0 {
                return built
            }
        }
        return buildFallbackOutlinePath(text: text, fontSize: fontSize)
    }

    private static func loadAppleHelloFont(fontSize: CGFloat) -> CTFont? {
        let url = URL(fileURLWithPath: appleHelloFontPath)
        guard FileManager.default.fileExists(atPath: url.path),
              let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
              let first = descriptors.first else {
            return nil
        }
        return CTFontCreateWithFontDescriptor(first, fontSize, nil)
    }

    private static func buildSkeletalStrokePath(text: String, font: CTFont, fontSize: CGFloat) -> HelloVectorData {
        let attr = NSAttributedString(
            string: text,
            attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]
        )
        let line = CTLineCreateWithAttributedString(attr)
        let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
        let scalars = Array(text.unicodeScalars)

        let combined = CGMutablePath()
        for run in runs {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            var indices = [CFIndex](repeating: 0, count: count)
            CTRunGetGlyphs(run, CFRangeMake(0, count), &glyphs)
            CTRunGetPositions(run, CFRangeMake(0, count), &positions)
            CTRunGetStringIndices(run, CFRangeMake(0, count), &indices)

            for i in 0..<count {
                guard let glyphPath = CTFontCreatePathForGlyph(font, glyphs[i], nil) else { continue }
                var subpaths: [[CGPoint]] = []
                var current: [CGPoint] = []
                var highestY: CGFloat = -.infinity
                var highestX: CGFloat = 0

                glyphPath.applyWithBlock { elem in
                    let pts = elem.pointee.points
                    switch elem.pointee.type {
                    case .moveToPoint:
                        if !current.isEmpty { subpaths.append(current) }
                        let raw = pts[0]
                        if raw.y > highestY { highestY = raw.y; highestX = raw.x }
                        current = [CGPoint(x: positions[i].x + raw.x, y: -(positions[i].y + raw.y))]
                    case .addLineToPoint:
                        let raw = pts[0]
                        if raw.y > highestY { highestY = raw.y; highestX = raw.x }
                        current.append(CGPoint(x: positions[i].x + raw.x, y: -(positions[i].y + raw.y)))
                    case .closeSubpath:
                        if !current.isEmpty {
                            subpaths.append(current)
                            current = []
                        }
                    default:
                        break
                    }
                }
                if !current.isEmpty {
                    subpaths.append(current)
                }

                for sp in subpaths {
                    combined.addPath(catmullRomPath(from: sp))
                }

                let strIndex = indices[i]
                if strIndex >= 0 && strIndex < scalars.count && (scalars[strIndex] == "i" || scalars[strIndex] == "j") && highestY.isFinite {
                    let dotX = positions[i].x + highestX + fontSize * 0.025
                    let dotY = -(positions[i].y + highestY + fontSize * 0.16)
                    combined.move(to: CGPoint(x: dotX, y: dotY))
                    combined.addLine(to: CGPoint(x: dotX + 0.5, y: dotY - 0.2))
                }
            }
        }

        let bbox = combined.boundingBoxOfPath
        guard !bbox.isEmpty, bbox.width > 0, bbox.height > 0 else {
            return HelloVectorData(path: Path(), size: .zero, isMonoline: true, baseFontSize: fontSize)
        }
        var shift = CGAffineTransform(translationX: -bbox.minX, y: -bbox.minY)
        let normalized = combined.copy(using: &shift) ?? combined
        return HelloVectorData(path: Path(normalized), size: bbox.size, isMonoline: true, baseFontSize: fontSize)
    }

    private static func catmullRomPath(from points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard points.count >= 2 else {
            if let first = points.first {
                path.move(to: first)
                path.addLine(to: first)
            }
            return path
        }
        if points.count == 2 {
            path.move(to: points[0])
            path.addLine(to: points[1])
            return path
        }
        path.move(to: points[0])
        for i in 0..<(points.count - 1) {
            let p0 = i > 0 ? points[i - 1] : points[i]
            let p1 = points[i]
            let p2 = points[i + 1]
            let p3 = (i + 2 < points.count) ? points[i + 2] : points[i + 1]
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6.0, y: p1.y + (p2.y - p0.y) / 6.0)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6.0, y: p2.y - (p3.y - p1.y) / 6.0)
            path.addCurve(to: p2, control1: c1, control2: c2)
        }
        return path
    }

    private static func buildFallbackOutlinePath(text: String, fontSize: CGFloat) -> HelloVectorData {
        let candidates = ["SnellRoundhand-Black", "SnellRoundhand-Bold", "SnellRoundhand", "BrushScriptMT"]
        var selectedFont: CTFont = CTFontCreateWithName("SnellRoundhand-Black" as CFString, fontSize, nil)
        for name in candidates {
            let candidate = CTFontCreateWithName(name as CFString, fontSize, nil)
            let psName = CTFontCopyPostScriptName(candidate) as String
            if psName == name || psName.localizedCaseInsensitiveContains("Snell") {
                selectedFont = candidate
                break
            }
        }

        let attr = NSAttributedString(
            string: text,
            attributes: [NSAttributedString.Key(kCTFontAttributeName as String): selectedFont]
        )
        let line = CTLineCreateWithAttributedString(attr)
        let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []

        let combined = CGMutablePath()
        for run in runs {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRangeMake(0, count), &glyphs)
            CTRunGetPositions(run, CFRangeMake(0, count), &positions)

            let runAttrs = CTRunGetAttributes(run) as NSDictionary
            let runFontAny = runAttrs[kCTFontAttributeName as String]
            let runFont: CTFont = (runFontAny != nil) ? (runFontAny as! CTFont) : selectedFont

            for i in 0..<count {
                if let glyphPath = CTFontCreatePathForGlyph(runFont, glyphs[i], nil) {
                    let transform = CGAffineTransform(translationX: positions[i].x, y: -positions[i].y)
                        .scaledBy(x: 1, y: -1)
                    combined.addPath(glyphPath, transform: transform)
                }
            }
        }

        let bbox = combined.boundingBoxOfPath
        guard !bbox.isEmpty, bbox.width > 0, bbox.height > 0 else {
            return HelloVectorData(path: Path(), size: .zero, isMonoline: false, baseFontSize: fontSize)
        }
        var shift = CGAffineTransform(translationX: -bbox.minX, y: -bbox.minY)
        let normalized = combined.copy(using: &shift) ?? combined
        return HelloVectorData(path: Path(normalized), size: bbox.size, isMonoline: false, baseFontSize: fontSize)
    }
}

private struct HelloVectorShape: Shape {
    let vectorData: HelloVectorData

    func path(in rect: CGRect) -> Path {
        let sourceSize = vectorData.size
        guard sourceSize.width > 0, sourceSize.height > 0, rect.width > 0, rect.height > 0 else {
            return Path()
        }
        let scale = min(rect.width / sourceSize.width, rect.height / sourceSize.height)
        let drawnWidth = sourceSize.width * scale
        let drawnHeight = sourceSize.height * scale
        let dx = rect.minX + (rect.width - drawnWidth) / 2
        let dy = rect.minY + (rect.height - drawnHeight) / 2
        let transform = CGAffineTransform(translationX: dx, y: dy).scaledBy(x: scale, y: scale)
        return vectorData.path.applying(transform)
    }
}

private struct HomeShortcutDescriptor: Identifiable {
    let id: Int
    let title: String
    let subtitle: String
    let shortcutLabel: String
    let accentColors: [Color]
}

public struct HomeView: View {
    @ObservedObject var coordinator: AgentCoordinator
    @ObservedObject var state: HomeAnimationState
    @ObservedObject var openingState: OpeningAnimationState
    @Environment(\.colorScheme) private var colorScheme

    private let helloOutline: HelloVectorData = MacOSHelloOutline.helloVectorPath(fontSize: 112)

    private let shortcuts: [HomeShortcutDescriptor] = [
        HomeShortcutDescriptor(
            id: AgentCoordinator.cleanMyMacTab,
            title: "Clean My Mac",
            subtitle: "Junk cleanup, large files, apps & storage analysis",
            shortcutLabel: "⌘1",
            accentColors: [OneMacVSCodeTheme.accent, OneMacVSCodeTheme.syntaxControl]
        ),
        HomeShortcutDescriptor(
            id: AgentCoordinator.githubTab,
            title: "GitHub",
            subtitle: "Repos, local Git graph, PRs, Actions, SSH & AI review",
            shortcutLabel: "⌘4",
            accentColors: [OneMacVSCodeTheme.syntaxConstant, OneMacVSCodeTheme.accent]
        ),
        HomeShortcutDescriptor(
            id: AgentCoordinator.servicesTab,
            title: "Services",
            subtitle: "Live CPU, RAM, battery, thermal sensors & open ports",
            shortcutLabel: "⌘3",
            accentColors: [OneMacVSCodeTheme.syntaxType, OneMacVSCodeTheme.remoteGreen]
        ),
        HomeShortcutDescriptor(
            id: AgentCoordinator.youtubeTab,
            title: "YouTube",
            subtitle: "Full-width ad-free player & instant video search",
            shortcutLabel: "⌘2",
            accentColors: [OneMacVSCodeTheme.syntaxString, OneMacVSCodeTheme.accent]
        )
    ]

    public init(coordinator: AgentCoordinator, state: HomeAnimationState) {
        self.coordinator = coordinator
        self.state = state
        self.openingState = coordinator.openingState
    }

    public var body: some View {
        ZStack {
            OneMacAuroraBackground(
                animated: openingState.isFinished && coordinator.selectedTab == AgentCoordinator.homeTab
            )

            ScrollView(showsIndicators: false) {
                VStack(spacing: 30) {
                    TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !openingState.isFinished || coordinator.selectedTab != AgentCoordinator.homeTab)) { timeline in
                        helloHero(time: timeline.date.timeIntervalSinceReferenceDate)
                    }

                    shortcutGrid
                }
                .padding(.top, 56)
                .padding(.horizontal, 32)
                .padding(.bottom, 32)
                .frame(maxWidth: 780)
                .frame(maxWidth: .infinity)
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .onAppear {
            if openingState.isFinished {
                state.playIfNeeded()
            }
        }
        .onChange(of: openingState.isFinished) { _, finished in
            if finished && coordinator.selectedTab == AgentCoordinator.homeTab {
                state.playFromStart()
            }
        }
    }

    private func helloHero(time: TimeInterval) -> some View {
        let gradient = OneMacPalette.linearGradient(time: time, colorScheme: colorScheme)
        let primaryGlow = OneMacVSCodeTheme.accent.opacity(colorScheme == .dark ? 0.34 : 0.24)
        let floatY = 2.0 * sin(time * 1.4)

        return VStack(spacing: 14) {
            Text(state.welcomeCaption)
                .font(.caption.weight(.medium))
                .tracking(1.1)
                .textCase(.uppercase)
                .foregroundStyle(colorScheme == .dark ? Color.white.opacity(0.65) : Color.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(
                    (colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05)),
                    in: Capsule()
                )

            Group {
                if helloOutline.size.width > 0 {
                    let shape = HelloVectorShape(vectorData: helloOutline)
                    GeometryReader { geo in
                        let insetW = max(1, geo.size.width - 16)
                        let insetH = max(1, geo.size.height - 16)
                        let scale = min(insetW / helloOutline.size.width, insetH / helloOutline.size.height)

                        ZStack {
                            if helloOutline.isMonoline {
                                let strokeWidth = max(3.6, 8.2 * scale)
                                shape
                                    .trim(from: 0, to: state.drawProgress)
                                    .stroke(
                                        gradient,
                                        style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round, lineJoin: .round)
                                    )
                            } else {
                                shape
                                    .fill(gradient)
                                    .opacity(state.fillOpacity)

                                shape
                                    .trim(from: 0, to: state.drawProgress)
                                    .stroke(
                                        gradient,
                                        style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round)
                                    )
                                    .opacity(max(0.28, 1.0 - state.fillOpacity * 0.68))
                            }
                        }
                        .padding(8)
                        .frame(width: geo.size.width, height: geo.size.height)
                    }
                    .frame(maxWidth: 720)
                    .frame(height: 84)
                } else {
                    Text("onemac")
                        .font(.custom("SnellRoundhand-Black", size: 64))
                        .foregroundStyle(gradient)
                        .opacity(max(Double(state.drawProgress), state.fillOpacity))
                }
            }
            .shadow(color: primaryGlow, radius: 18, y: 6)
            .offset(y: floatY)
            .contentShape(Rectangle())
            .onTapGesture {
                state.playFromStart()
            }

            HelloFlourishLine()
                .trim(from: 0, to: state.flourishProgress)
                .stroke(
                    gradient,
                    style: StrokeStyle(lineWidth: 4.4, lineCap: .round, lineJoin: .round)
                )
                .frame(width: 260, height: 22)
                .shadow(color: primaryGlow, radius: 10, y: 4)
        }
    }

    private var shortcutGrid: some View {
        let columns = [
            GridItem(.flexible(minimum: 220), spacing: 16),
            GridItem(.flexible(minimum: 220), spacing: 16)
        ]

        return LazyVGrid(columns: columns, spacing: 16) {
            ForEach(shortcuts) { item in
                shortcutCard(item)
            }
        }
        .opacity(state.cardsVisible ? 1 : 0)
        .offset(y: state.cardsVisible ? 0 : 14)
    }

    private func shortcutCard(_ item: HomeShortcutDescriptor) -> some View {
        let isHovered = state.hoveredShortcutTag == item.id
        let surfaceFill = colorScheme == .dark
            ? (isHovered ? OneMacVSCodeTheme.tabSelectedBackground : OneMacVSCodeTheme.sideBarBackground.opacity(0.88))
            : Color.white.opacity(isHovered ? 0.86 : 0.68)
        let strokeColor = colorScheme == .dark
            ? (isHovered ? OneMacVSCodeTheme.accent.opacity(0.85) : OneMacVSCodeTheme.borderStrong.opacity(0.75))
            : Color.black.opacity(isHovered ? 0.18 : 0.08)

        return Button {
            coordinator.selectTab(item.id)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 8) {
                    Text(item.title)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(colorScheme == .dark ? Color.white : Color.primary)

                    Spacer()

                    Text(item.shortcutLabel)
                        .font(.caption.monospaced().weight(.semibold))
                        .foregroundStyle(colorScheme == .dark ? Color.white.opacity(0.78) : Color.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            (colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.06)),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                }

                Text(item.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(colorScheme == .dark ? Color.white.opacity(0.72) : Color.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: 98, alignment: .topLeading)
            .background(surfaceFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(strokeColor, lineWidth: 1)
            )
            .shadow(
                color: (item.accentColors.first ?? .accentColor).opacity(isHovered ? 0.25 : 0.08),
                radius: isHovered ? 16 : 8,
                y: isHovered ? 6 : 3
            )
            .scaleEffect(isHovered ? 1.015 : 1.0)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.spring(response: 0.24, dampingFraction: 0.8)) {
                state.hoveredShortcutTag = hovering ? item.id : (state.hoveredShortcutTag == item.id ? nil : state.hoveredShortcutTag)
            }
        }
    }
}
