import SwiftUI

/// The first setup page and an empty chat share the same opening. Everything is readable
/// on the first frame, even when the user starts typing immediately.
struct Intro: View {
    let title: String
    let detail: String
    var zoom: CGFloat = 1

    @ScaledMetric(relativeTo: .title) private var titleSize: CGFloat = 32
    @ScaledMetric(relativeTo: .subheadline) private var detailSize: CGFloat = 15
    @Environment(\.verticalSizeClass) private var height
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let compact = height == .compact || type.isAccessibilitySize
        VStack(spacing: compact ? 8 : 14) {
            if !compact { IntroMark() }
            Text(title)
                .font(.system(size: titleSize * zoom, weight: .medium, design: .serif))
                .foregroundStyle(Dusk.ink)
                .accessibilityAddTraits(.isHeader)
            Text(detail)
                .font(Dusk.text(detailSize * zoom))
                .lineSpacing(detailSize * zoom * 0.2)
                .foregroundStyle(Dusk.secondary)
                .frame(maxWidth: 400 * zoom)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Lift the cube off the app icon and rest it above two ripples in the theme's colours.
private struct IntroMark: View {
    var body: some View {
        ZStack(alignment: .bottom) {
            Ellipse()
                .stroke(Dusk.accent.opacity(0.15), lineWidth: 1)
                .frame(width: 124, height: 20)
            Ellipse()
                .stroke(Dusk.accent.opacity(0.35), lineWidth: 1)
                .frame(width: 68, height: 10)
                .padding(.bottom, 5)
            DuskCube(size: 86)
                .shadow(color: Dusk.iris.opacity(0.3), radius: 16, y: 6)
                .padding(.bottom, 12)
        }
        .accessibilityHidden(true)
    }
}

/// The same mark introduces a chat and identifies the replies in it.
struct DuskCube: View {
    let size: CGFloat

    var body: some View {
        Image("mark")
            .resizable()
            .frame(width: size, height: size)
            .clipShape(Cube())
            .accessibilityHidden(true)
    }

    /// The six corners of the mark in the square artwork. The cube spans 3/4 of its height.
    private struct Cube: Shape {
        func path(in rect: CGRect) -> Path {
            let radius = rect.height * 0.375
            var path = Path()
            for corner in 0..<6 {
                let angle = CGFloat(corner) * .pi / 3
                let point = CGPoint(x: rect.midX + sin(angle) * radius, y: rect.midY - cos(angle) * radius)
                if corner == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            path.closeSubpath()
            return path
        }
    }
}
