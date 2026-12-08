import SwiftUI

public struct MacRemoteLogo: View {
    @Environment(\.colorScheme) private var colorScheme
    public let size: CGFloat

    public init(size: CGFloat = 44) {
        self.size = size
    }

    public var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: colorScheme == .dark
                            ? [Color(red: 0.08, green: 0.16, blue: 0.36), Color(red: 0.04, green: 0.54, blue: 0.78)]
                            : [Color(red: 0.12, green: 0.32, blue: 0.78), Color(red: 0.06, green: 0.66, blue: 0.86)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                        .strokeBorder(
                            colorScheme == .dark ? Color.white.opacity(0.22) : Color.black.opacity(0.10),
                            lineWidth: max(1, size * 0.03)
                        )
                )
                .shadow(
                    color: (colorScheme == .dark ? Color.cyan : Color.blue).opacity(0.28),
                    radius: size * 0.16,
                    y: size * 0.06
                )

            // Mac Display
            RoundedRectangle(cornerRadius: size * 0.09, style: .continuous)
                .strokeBorder(Color.white.opacity(0.92), lineWidth: max(1.4, size * 0.055))
                .frame(width: size * 0.56, height: size * 0.38)
                .offset(x: -size * 0.09, y: -size * 0.08)

            // Stand
            RoundedRectangle(cornerRadius: size * 0.03, style: .continuous)
                .fill(Color.white.opacity(0.88))
                .frame(width: size * 0.22, height: max(2, size * 0.05))
                .offset(x: -size * 0.09, y: size * 0.16)

            // Overlapping Smartphone Remote Badge
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.08, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.16, green: 0.86, blue: 0.84), Color(red: 0.06, green: 0.48, blue: 0.92)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: size * 0.08, style: .continuous)
                            .strokeBorder(Color.white, lineWidth: max(1.2, size * 0.045))
                    )
                Image(systemName: "cursorarrow")
                    .font(.system(size: size * 0.18, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: size * 0.30, height: size * 0.46)
            .offset(x: size * 0.20, y: size * 0.12)
        }
        .frame(width: size, height: size)
    }
}
