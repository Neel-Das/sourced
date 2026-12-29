import SwiftUI

/// The app's mark: a citation bracket around a single point. The same drawing
/// as the icon, so its proportions match `scripts/make_app_icon.swift`.
struct SourceMark: View {
    var size: CGFloat = 132

    var body: some View {
        ZStack {
            bracket
            bracket.scaleEffect(x: -1)
            Circle()
                .frame(width: size * 0.338, height: size * 0.338)
        }
        .frame(width: size, height: size)
        .foregroundStyle(Theme.ink)
        .accessibilityHidden(true)
    }

    private var bracket: some View {
        SourceBracket()
            .stroke(style: StrokeStyle(lineWidth: size * 0.122, lineCap: .round))
    }
}

/// The left half of the mark; the right half is its reflection.
struct SourceBracket: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let edge = rect.midX - side * 0.434, tip = edge + side * 0.181
        let top = rect.midY - side * 0.425, bottom = rect.midY + side * 0.425
        var path = Path()
        path.move(to: CGPoint(x: tip, y: top))
        path.addArc(tangent1End: CGPoint(x: edge, y: top),
                    tangent2End: CGPoint(x: edge, y: bottom), radius: side * 0.114)
        path.addArc(tangent1End: CGPoint(x: edge, y: bottom),
                    tangent2End: CGPoint(x: tip, y: bottom), radius: side * 0.114)
        path.addLine(to: CGPoint(x: tip, y: bottom))
        return path
    }
}
