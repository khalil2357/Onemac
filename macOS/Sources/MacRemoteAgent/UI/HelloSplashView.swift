import SwiftUI

public enum OneMacPalette {
    public static func baseBackground(colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? OneMacVSCodeTheme.editorBackground
            : Color(red: 0.96, green: 0.97, blue: 0.98)
    }

    public static func gradientColors(colorScheme: ColorScheme) -> [Color] {
        if colorScheme == .dark {
            return [
                OneMacVSCodeTheme.syntaxConstant,
                OneMacVSCodeTheme.accent,
                OneMacVSCodeTheme.syntaxType,
                OneMacVSCodeTheme.syntaxControl
            ]
        } else {
            return [
                OneMacVSCodeTheme.accent,
                Color(red: 0.02, green: 0.32, blue: 0.65),
                OneMacVSCodeTheme.remoteGreen,
                Color(red: 0.00, green: 0.48, blue: 0.80)
            ]
        }
    }

    public static func linearGradient(time: TimeInterval, colorScheme: ColorScheme) -> LinearGradient {
        let shift = 0.5 + 0.5 * sin(time * 1.7)
        return LinearGradient(
            colors: gradientColors(colorScheme: colorScheme),
            startPoint: UnitPoint(x: -0.25 + shift * 0.5, y: 0),
            endPoint: UnitPoint(x: 0.75 + shift * 0.5, y: 1)
        )
    }
}

public struct OneMacAuroraBackground: View {
    public let animated: Bool
    @Environment(\.colorScheme) private var colorScheme

    public init(animated: Bool = true) {
        self.animated = animated
    }

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 12.0, paused: !animated)) { timeline in
            let t = animated ? timeline.date.timeIntervalSinceReferenceDate : 0.0
            auroraLayer(time: t)
        }
        .ignoresSafeArea(.all)
    }

    private func auroraLayer(time: TimeInterval) -> some View {
        let x1 = 0.28 + 0.16 * sin(time * 0.85)
        let y1 = 0.30 + 0.14 * cos(time * 0.70)
        let x2 = 0.72 + 0.16 * cos(time * 0.75)
        let y2 = 0.65 + 0.14 * sin(time * 0.95)
        let x3 = 0.50 + 0.18 * sin(time * 0.55)
        let y3 = 0.76 + 0.10 * cos(time * 1.05)

        return ZStack {
            OneMacPalette.baseBackground(colorScheme: colorScheme)

            RadialGradient(
                colors: [
                    OneMacVSCodeTheme.accent.opacity(colorScheme == .dark ? 0.20 : 0.14),
                    Color.clear
                ],
                center: UnitPoint(x: x1, y: y1),
                startRadius: 24,
                endRadius: 460
            )

            RadialGradient(
                colors: [
                    OneMacVSCodeTheme.syntaxType.opacity(colorScheme == .dark ? 0.14 : 0.10),
                    Color.clear
                ],
                center: UnitPoint(x: x2, y: y2),
                startRadius: 24,
                endRadius: 480
            )

            RadialGradient(
                colors: [
                    OneMacVSCodeTheme.syntaxControl.opacity(colorScheme == .dark ? 0.10 : 0.08),
                    Color.clear
                ],
                center: UnitPoint(x: x3, y: y3),
                startRadius: 20,
                endRadius: 400
            )
        }
    }
}

@MainActor
public final class OpeningAnimationState: ObservableObject {
    @Published public var isFinished = false
    @Published public var isFadingOut = false
    @Published public var visibleCharacterCount: Int = 0
    @Published public var strokeProgress: CGFloat = 0

    private var generation: UInt64 = 0
    private var hasStarted = false
    private let titleCharacters = Array("Onemac")

    public init() {}

    public func startIfNeeded() {
        guard !hasStarted else { return }
        hasStarted = true
        runSequence()
    }

    public func restart() {
        generation &+= 1
        hasStarted = true
        isFinished = false
        isFadingOut = false
        visibleCharacterCount = 0
        strokeProgress = 0
        runSequence()
    }

    public func resetToPending() {
        generation &+= 1
        hasStarted = false
        isFinished = false
        isFadingOut = false
        visibleCharacterCount = 0
        strokeProgress = 0
    }

    private func runSequence() {
        let currentGen = generation
        Task { @MainActor in
            for idx in 1...titleCharacters.count {
                try? await Task.sleep(nanoseconds: 105_000_000)
                if generation != currentGen || isFinished || isFadingOut { return }
                withAnimation(.spring(response: 0.48, dampingFraction: 0.72)) {
                    visibleCharacterCount = idx
                }
            }

            withAnimation(.easeInOut(duration: 0.8)) {
                strokeProgress = 1.0
            }

            try? await Task.sleep(nanoseconds: 1_150_000_000)
            if generation != currentGen { return }
            dismiss()
        }

        // Watchdog ensures opening splash can never remain stuck
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
            guard let self, self.generation == currentGen else { return }
            self.isFinished = true
        }
    }

    public func dismiss() {
        guard !isFinished else { return }
        let currentGen = generation
        if !isFadingOut {
            withAnimation(.easeInOut(duration: 0.45)) {
                isFadingOut = true
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.48) { [weak self] in
            guard let self, self.generation == currentGen else { return }
            self.isFinished = true
        }
    }
}

@MainActor
public final class EndingAnimationState: ObservableObject {
    public nonisolated static let closingText = "Bye Onemac"

    @Published public var isPresented = false
    @Published public var overlayOpacity: Double = 0
    @Published public var contentOpacity: Double = 1
    @Published public var isFadingOut = false
    @Published public var visibleCharacterCount: Int = 0
    @Published public var strokeProgress: CGFloat = 0

    private var generation: UInt64 = 0
    private var completionHandlers: [@MainActor () -> Void] = []
    private var hasCompletedCurrentPlay = false
    private let titleCharacters = Array(EndingAnimationState.closingText)

    public init() {}

    public func appendCompletion(_ handler: @escaping @MainActor () -> Void) {
        if hasCompletedCurrentPlay {
            handler()
        } else {
            completionHandlers.append(handler)
        }
    }

    public func play(onComplete: @escaping @MainActor () -> Void) {
        if isPresented {
            appendCompletion(onComplete)
            return
        }
        generation &+= 1
        let currentGen = generation
        hasCompletedCurrentPlay = false
        completionHandlers = [onComplete]
        visibleCharacterCount = 0
        strokeProgress = 0
        isFadingOut = false
        contentOpacity = 1
        overlayOpacity = 0
        isPresented = true

        withAnimation(.easeOut(duration: 0.22)) {
            overlayOpacity = 1
        }

        Task { @MainActor in
            for idx in 1...titleCharacters.count {
                try? await Task.sleep(nanoseconds: 65_000_000)
                if generation != currentGen || hasCompletedCurrentPlay { return }
                withAnimation(.spring(response: 0.44, dampingFraction: 0.74)) {
                    visibleCharacterCount = idx
                }
            }

            withAnimation(.easeInOut(duration: 0.60)) {
                strokeProgress = 1.0
            }

            try? await Task.sleep(nanoseconds: 780_000_000)
            if generation != currentGen || hasCompletedCurrentPlay { return }

            withAnimation(.easeInOut(duration: 0.35)) {
                isFadingOut = true
                contentOpacity = 0
            }

            try? await Task.sleep(nanoseconds: 360_000_000)
            if generation != currentGen { return }
            finishCurrentPlay()
        }

        // Watchdog guarantees close/quit completes even if frame callbacks stall
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.1) { [weak self] in
            guard let self, self.generation == currentGen else { return }
            self.finishCurrentPlay()
        }
    }

    public func completeImmediately() {
        guard isPresented else { return }
        finishCurrentPlay()
    }

    public func reset() {
        generation &+= 1
        completionHandlers.removeAll()
        hasCompletedCurrentPlay = false
        isPresented = false
        overlayOpacity = 0
        contentOpacity = 1
        isFadingOut = false
        visibleCharacterCount = 0
        strokeProgress = 0
    }

    private func finishCurrentPlay() {
        guard !hasCompletedCurrentPlay else { return }
        hasCompletedCurrentPlay = true
        let handlers = completionHandlers
        completionHandlers.removeAll()
        for handler in handlers {
            handler()
        }
    }
}

public struct HelloSplashView: View {
    @ObservedObject var state: OpeningAnimationState
    @Environment(\.colorScheme) private var colorScheme
    private let letters = Array("Onemac")

    public init(state: OpeningAnimationState) {
        self.state = state
    }

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: state.isFinished || state.isFadingOut)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            ZStack {
                OneMacAuroraBackground(animated: !state.isFinished && !state.isFadingOut)

                OnemacWordmarkStage(
                    letters: letters,
                    visibleCharacterCount: state.visibleCharacterCount,
                    strokeProgress: state.strokeProgress,
                    isFadingOut: state.isFadingOut,
                    time: t,
                    colorScheme: colorScheme
                )
            }
        }
        .opacity(state.isFadingOut ? 0 : 1)
        .allowsHitTesting(!state.isFadingOut && !state.isFinished)
        .contentShape(Rectangle())
        .onTapGesture {
            state.dismiss()
        }
        .onAppear {
            state.startIfNeeded()
        }
    }
}

public struct EndingSplashView: View {
    @ObservedObject var state: EndingAnimationState
    @Environment(\.colorScheme) private var colorScheme
    private let letters = Array(EndingAnimationState.closingText)

    public init(state: EndingAnimationState) {
        self.state = state
    }

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !state.isPresented)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            ZStack {
                OneMacAuroraBackground(animated: state.isPresented)

                OnemacWordmarkStage(
                    letters: letters,
                    visibleCharacterCount: state.visibleCharacterCount,
                    strokeProgress: state.strokeProgress,
                    isFadingOut: state.isFadingOut,
                    time: t,
                    colorScheme: colorScheme
                )
                .opacity(state.contentOpacity)
            }
        }
        .opacity(state.overlayOpacity)
        .allowsHitTesting(state.isPresented)
        .contentShape(Rectangle())
        .onTapGesture {
            state.completeImmediately()
        }
    }
}

private struct OnemacWordmarkStage: View {
    let letters: [Character]
    let visibleCharacterCount: Int
    let strokeProgress: CGFloat
    let isFadingOut: Bool
    let time: TimeInterval
    let colorScheme: ColorScheme

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 2) {
                ForEach(Array(letters.enumerated()), id: \.offset) { index, ch in
                    let revealed = index < visibleCharacterCount
                    Text(String(ch))
                        .font(.system(size: 76, weight: .bold, design: .rounded))
                        .foregroundStyle(OneMacPalette.linearGradient(time: time, colorScheme: colorScheme))
                        .opacity(revealed ? 1 : 0)
                        .offset(y: revealed ? 0 : 28)
                        .scaleEffect(revealed ? 1.0 : 0.80)
                }
            }

            HelloFlourishLine()
                .trim(from: 0, to: strokeProgress)
                .stroke(
                    OneMacPalette.linearGradient(time: time, colorScheme: colorScheme),
                    style: StrokeStyle(lineWidth: 4.8, lineCap: .round, lineJoin: .round)
                )
                .frame(width: letters.count > 7 ? 320 : 260, height: 24)
                .shadow(
                    color: (colorScheme == .dark ? Color.cyan : Color.blue).opacity(0.42),
                    radius: 12,
                    y: 4
                )
        }
        .scaleEffect(isFadingOut ? 1.05 : 1.0)
    }
}

public struct HelloFlourishLine: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        var path = Path()
        let w = rect.width
        let h = rect.height
        path.move(to: CGPoint(x: w * 0.04, y: h * 0.55))
        path.addCurve(
            to: CGPoint(x: w * 0.52, y: h * 0.26),
            control1: CGPoint(x: w * 0.18, y: h * 0.98),
            control2: CGPoint(x: w * 0.34, y: h * 0.04)
        )
        path.addCurve(
            to: CGPoint(x: w * 0.96, y: h * 0.44),
            control1: CGPoint(x: w * 0.68, y: h * 0.48),
            control2: CGPoint(x: w * 0.84, y: h * 0.90)
        )
        return path
    }
}
