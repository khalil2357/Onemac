import SwiftUI
import AppKit

/// Exact palette tokens derived from VS Code's active "Visual Studio Dark" theme (`dark_vs.json` & `dark_plus.json`).
public enum OneMacVSCodeTheme {
    // Workbench surfaces
    public static let editorBackground = Color(red: 0x1E / 255.0, green: 0x1E / 255.0, blue: 0x1E / 255.0)          // #1E1E1E
    public static let sideBarBackground = Color(red: 0x25 / 255.0, green: 0x25 / 255.0, blue: 0x26 / 255.0)         // #252526
    public static let headerBackground = Color(red: 0x32 / 255.0, green: 0x32 / 255.0, blue: 0x33 / 255.0)          // #323233
    public static let tabBarBackground = Color(red: 0x2D / 255.0, green: 0x2D / 255.0, blue: 0x2D / 255.0)          // #2D2D2D
    public static let tabSelectedBackground = Color(red: 0x37 / 255.0, green: 0x37 / 255.0, blue: 0x3D / 255.0)     // #37373D
    public static let inactiveSelection = Color(red: 0x3A / 255.0, green: 0x3D / 255.0, blue: 0x41 / 255.0)         // #3A3D41
    public static let activeLineBackground = Color(red: 0x2A / 255.0, green: 0x2D / 255.0, blue: 0x2E / 255.0)      // #2A2D2E
    public static let inputBackground = Color(red: 0x3C / 255.0, green: 0x3C / 255.0, blue: 0x3C / 255.0)           // #3C3C3C

    // Borders & dividers
    public static let border = Color(red: 0x30 / 255.0, green: 0x30 / 255.0, blue: 0x31 / 255.0)                    // #303031
    public static let borderStrong = Color(red: 0x45 / 255.0, green: 0x45 / 255.0, blue: 0x45 / 255.0)              // #454545

    // Accents & status
    public static let accent = Color(red: 0x00 / 255.0, green: 0x7A / 255.0, blue: 0xCC / 255.0)                    // #007ACC
    public static let accentHover = Color(red: 0x00 / 255.0, green: 0x78 / 255.0, blue: 0xD4 / 255.0)               // #0078D4
    public static let remoteGreen = Color(red: 0x16 / 255.0, green: 0x82 / 255.0, blue: 0x5D / 255.0)               // #16825D
    public static let runningGreen = Color(red: 0x36 / 255.0, green: 0x94 / 255.0, blue: 0x32 / 255.0)              // #369432

    // Foregrounds
    public static let foreground = Color(red: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD4 / 255.0)                // #D4D4D4
    public static let menuForeground = Color(red: 0xCC / 255.0, green: 0xCC / 255.0, blue: 0xCC / 255.0)            // #CCCCCC
    public static let mutedForeground = Color(red: 0xBB / 255.0, green: 0xBB / 255.0, blue: 0xBB / 255.0)           // #BBBBBB
    public static let placeholderForeground = Color(red: 0xA6 / 255.0, green: 0xA6 / 255.0, blue: 0xA6 / 255.0)     // #A6A6A6
    public static let lineNumberForeground = Color(red: 0x85 / 255.0, green: 0x85 / 255.0, blue: 0x85 / 255.0)      // #858585

    // Syntax token colors
    public static let syntaxComment = Color(red: 0x6A / 255.0, green: 0x99 / 255.0, blue: 0x55 / 255.0)             // #6A9955
    public static let syntaxKeyword = Color(red: 0x56 / 255.0, green: 0x9C / 255.0, blue: 0xD6 / 255.0)             // #569CD6
    public static let syntaxControl = Color(red: 0xC5 / 255.0, green: 0x86 / 255.0, blue: 0xC0 / 255.0)             // #C586C0
    public static let syntaxType = Color(red: 0x4E / 255.0, green: 0xC9 / 255.0, blue: 0xB0 / 255.0)                // #4EC9B0
    public static let syntaxFunction = Color(red: 0xDC / 255.0, green: 0xDC / 255.0, blue: 0xAA / 255.0)            // #DCDCAA
    public static let syntaxVariable = Color(red: 0x9C / 255.0, green: 0xDC / 255.0, blue: 0xFE / 255.0)            // #9CDCFE
    public static let syntaxConstant = Color(red: 0x4F / 255.0, green: 0xC1 / 255.0, blue: 0xFF / 255.0)            // #4FC1FF
    public static let syntaxString = Color(red: 0xCE / 255.0, green: 0x91 / 255.0, blue: 0x78 / 255.0)              // #CE9178
    public static let syntaxNumber = Color(red: 0xB5 / 255.0, green: 0xCE / 255.0, blue: 0xA8 / 255.0)              // #B5CEA8
    public static let syntaxRegex = Color(red: 0xD1 / 255.0, green: 0x69 / 255.0, blue: 0x69 / 255.0)               // #D16969
    public static let syntaxError = Color(red: 0xF4 / 255.0, green: 0x47 / 255.0, blue: 0x47 / 255.0)               // #F44747

    // AppKit NSColor helpers for integrated NSTextView / PTY terminal
    public static let nsEditorBackground = NSColor(srgbRed: 0x1E / 255.0, green: 0x1E / 255.0, blue: 0x1E / 255.0, alpha: 1.0)
    public static let nsSideBarBackground = NSColor(srgbRed: 0x25 / 255.0, green: 0x25 / 255.0, blue: 0x26 / 255.0, alpha: 1.0)
    public static let nsActiveLineBackground = NSColor(srgbRed: 0x2A / 255.0, green: 0x2D / 255.0, blue: 0x2E / 255.0, alpha: 1.0)
    public static let nsSelectionBackground = NSColor(srgbRed: 0x26 / 255.0, green: 0x4F / 255.0, blue: 0x78 / 255.0, alpha: 1.0)
    public static let nsBorder = NSColor(srgbRed: 0x30 / 255.0, green: 0x30 / 255.0, blue: 0x31 / 255.0, alpha: 1.0)
    public static let nsForeground = NSColor(srgbRed: 0xD4 / 255.0, green: 0xD4 / 255.0, blue: 0xD4 / 255.0, alpha: 1.0)
    public static let nsLineNumber = NSColor(srgbRed: 0x85 / 255.0, green: 0x85 / 255.0, blue: 0x85 / 255.0, alpha: 1.0)
    public static let nsLineNumberActive = NSColor(srgbRed: 0xC6 / 255.0, green: 0xC6 / 255.0, blue: 0xC6 / 255.0, alpha: 1.0)
    public static let nsComment = NSColor(srgbRed: 0x6A / 255.0, green: 0x99 / 255.0, blue: 0x55 / 255.0, alpha: 1.0)
    public static let nsKeyword = NSColor(srgbRed: 0x56 / 255.0, green: 0x9C / 255.0, blue: 0xD6 / 255.0, alpha: 1.0)
    public static let nsControl = NSColor(srgbRed: 0xC5 / 255.0, green: 0x86 / 255.0, blue: 0xC0 / 255.0, alpha: 1.0)
    public static let nsType = NSColor(srgbRed: 0x4E / 255.0, green: 0xC9 / 255.0, blue: 0xB0 / 255.0, alpha: 1.0)
    public static let nsFunction = NSColor(srgbRed: 0xDC / 255.0, green: 0xDC / 255.0, blue: 0xAA / 255.0, alpha: 1.0)
    public static let nsVariable = NSColor(srgbRed: 0x9C / 255.0, green: 0xDC / 255.0, blue: 0xFE / 255.0, alpha: 1.0)
    public static let nsString = NSColor(srgbRed: 0xCE / 255.0, green: 0x91 / 255.0, blue: 0x78 / 255.0, alpha: 1.0)
    public static let nsNumber = NSColor(srgbRed: 0xB5 / 255.0, green: 0xCE / 255.0, blue: 0xA8 / 255.0, alpha: 1.0)

    // Subtle 10% warm yellow vibe accent (#F2CC50 / VS Code warm gold)
    public static let warmYellowAccent = Color(red: 0.95, green: 0.80, blue: 0.31)
    public static let warmYellowAmbientOpacity: Double = 0.10
}

public struct OneMacMinimalGradientBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    public init() {}

    public var body: some View {
        ZStack {
            LinearGradient(
                colors: colorScheme == .dark
                    ? [
                        OneMacVSCodeTheme.editorBackground,
                        OneMacVSCodeTheme.sideBarBackground,
                        Color(red: 0.145, green: 0.142, blue: 0.125)
                    ]
                    : [
                        Color(red: 0.965, green: 0.968, blue: 0.975),
                        Color(red: 0.955, green: 0.958, blue: 0.962),
                        Color(red: 0.972, green: 0.968, blue: 0.952)
                    ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            RadialGradient(
                colors: [
                    OneMacVSCodeTheme.accent.opacity(colorScheme == .dark ? 0.06 : 0.04),
                    Color.clear
                ],
                center: .topLeading,
                startRadius: 20,
                endRadius: 540
            )

            // 10% warm yellow atmosphere
            RadialGradient(
                colors: [
                    OneMacVSCodeTheme.warmYellowAccent.opacity(OneMacVSCodeTheme.warmYellowAmbientOpacity),
                    Color.clear
                ],
                center: .topTrailing,
                startRadius: 18,
                endRadius: 680
            )

            RadialGradient(
                colors: [
                    OneMacVSCodeTheme.warmYellowAccent.opacity(0.06),
                    Color.clear
                ],
                center: UnitPoint(x: 0.38, y: 0.88),
                startRadius: 20,
                endRadius: 520
            )

            RadialGradient(
                colors: [
                    OneMacVSCodeTheme.remoteGreen.opacity(colorScheme == .dark ? 0.04 : 0.03),
                    Color.clear
                ],
                center: .bottomTrailing,
                startRadius: 20,
                endRadius: 520
            )
        }
        .ignoresSafeArea(.all)
    }
}

public struct OneMacLiquidGlassModifier: ViewModifier {
    let cornerRadius: CGFloat
    let interactive: Bool
    let tintOpacity: Double
    @Environment(\.colorScheme) private var colorScheme

    public init(cornerRadius: CGFloat = 16, interactive: Bool = false, tintOpacity: Double = 0.07) {
        self.cornerRadius = cornerRadius
        self.interactive = interactive
        self.tintOpacity = tintOpacity
    }

    public func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(macOS 26.0, *) {
            content
                .background {
                    shape.fill(
                        colorScheme == .dark
                            ? OneMacVSCodeTheme.sideBarBackground.opacity(0.62 + tintOpacity)
                            : Color.white.opacity(0.75)
                    )
                }
                .glassEffect(
                    interactive ? .regular.interactive() : .regular,
                    in: shape
                )
                .overlay(
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                OneMacVSCodeTheme.borderStrong.opacity(colorScheme == .dark ? 0.85 : 0.45),
                                OneMacVSCodeTheme.border.opacity(colorScheme == .dark ? 0.85 : 0.25)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.75
                    )
                )
        } else {
            content
                .background {
                    shape
                        .fill(OneMacVSCodeTheme.sideBarBackground.opacity(colorScheme == .dark ? 0.72 : 0.12))
                        .background(.ultraThinMaterial, in: shape)
                }
                .overlay(
                    shape.strokeBorder(
                        OneMacVSCodeTheme.borderStrong.opacity(colorScheme == .dark ? 0.75 : 0.35),
                        lineWidth: 0.75
                    )
                )
        }
    }
}

public extension View {
    func oneMacLiquidGlass(
        cornerRadius: CGFloat = 16,
        interactive: Bool = false,
        tintOpacity: Double = 0.07
    ) -> some View {
        modifier(OneMacLiquidGlassModifier(cornerRadius: cornerRadius, interactive: interactive, tintOpacity: tintOpacity))
    }
}

private final class SplitDragAnchor {
    var startWidth: CGFloat?
}

public struct OneMacVerticalSplitHandle: View {
    @Binding var width: CGFloat
    let minWidth: CGFloat
    let maxWidth: CGFloat
    let inverted: Bool
    let onDoubleTap: (() -> Void)?
    private let anchor = SplitDragAnchor()
    @Environment(\.colorScheme) private var colorScheme

    public init(
        width: Binding<CGFloat>,
        minWidth: CGFloat,
        maxWidth: CGFloat,
        inverted: Bool = false,
        onDoubleTap: (() -> Void)? = nil
    ) {
        self._width = width
        self.minWidth = minWidth
        self.maxWidth = maxWidth
        self.inverted = inverted
        self.onDoubleTap = onDoubleTap
    }

    public var body: some View {
        Rectangle()
            .fill(colorScheme == .dark ? OneMacVSCodeTheme.border : Color.black.opacity(0.08))
            .frame(width: 1)
            .padding(.horizontal, 1.5)
            .frame(width: 4)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside {
                    NSCursor.resizeLeftRight.push()
                } else {
                    NSCursor.pop()
                }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        if anchor.startWidth == nil {
                            anchor.startWidth = width
                        }
                        let base = anchor.startWidth ?? width
                        let delta = inverted ? -value.translation.width : value.translation.width
                        width = min(maxWidth, max(minWidth, base + delta))
                    }
                    .onEnded { _ in
                        anchor.startWidth = nil
                    }
            )
            .onTapGesture(count: 2) {
                onDoubleTap?()
            }
    }
}
