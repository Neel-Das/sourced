import SwiftUI

/// Light passing slowly over something that is still on its way. The one
/// loading motion in the app; still under Reduce Motion.
private struct Shimmer: ViewModifier {
    let isActive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let period = 1.8

    func body(content: Content) -> some View {
        content.mask {
            if isActive && !reduceMotion {
                TimelineView(.animation) { context in
                    let t = context.date.timeIntervalSinceReferenceDate
                    let p = t.truncatingRemainder(dividingBy: Self.period) / Self.period
                    // Starts and ends fully outside, so the loop has no seam.
                    let x = -0.8 + 2.6 * p
                    LinearGradient(colors: [.black.opacity(0.4), .black, .black.opacity(0.4)],
                                   startPoint: UnitPoint(x: x - 0.6, y: 0.4),
                                   endPoint: UnitPoint(x: x + 0.6, y: 0.6))
                }
            } else {
                Color.black
            }
        }
    }
}

extension View {
    func shimmering(_ isActive: Bool = true) -> some View {
        modifier(Shimmer(isActive: isActive))
    }
}

/// Soft bars standing where lines of text will be.
struct PlaceholderLines: View {
    let widths: [CGFloat]
    var height: CGFloat = 13
    var spacing: CGFloat = 11

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            ForEach(Array(widths.enumerated()), id: \.offset) { _, width in
                GeometryReader { geo in
                    Capsule()
                        .fill(Theme.tile)
                        .frame(width: geo.size.width * width)
                }
                .frame(height: height)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Holds a placeholder back for a moment, so an answer that is already there
/// arrives without a flash of loading before it.
struct DelayedAppear: ViewModifier {
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .onAppear { withAnimation(Motion.state.delay(0.15)) { shown = true } }
    }
}
