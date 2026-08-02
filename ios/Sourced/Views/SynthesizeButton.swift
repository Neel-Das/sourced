import SwiftUI

/// The primary action in the app, and the only saturated surface in it.
///
/// Everything else is a reading surface — paper white, hairlines, quality
/// colour reserved for describing evidence. This is the one control that *does*
/// something, so it earns the one filled, coloured, moving element: a violet
/// capsule outside the green/ochre quality ramp, so an action can never be
/// mistaken for an evidence rating.
///
/// Three motions, each with a job:
///   • a slow sheen crossing the fill, marking it as live and generative
///   • sparkles that breathe, so the control reads as active before it's tapped
///   • a press that scales and deepens, confirming the tap landed
/// All are suppressed under Reduce Motion, where the capsule stays static.
struct SynthesizeButton: View {
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8 * scale) {
                Image(systemName: "sparkles")
                    .font(.system(size: 15 * scale, weight: .semibold))
                Text("Synthesize")
                    .font(.system(size: 16 * scale, weight: .semibold))
                    .tracking(0.2)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15 * scale)
        }
        .buttonStyle(SynthesizeButtonStyle(reduceMotion: reduceMotion))
        .accessibilityLabel("Synthesize the evidence")
    }
}

private struct SynthesizeButtonStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed

        configuration.label
            .background {
                ZStack {
                    Capsule().fill(
                        LinearGradient(colors: [Theme.action, Theme.actionDeep],
                                       startPoint: .topLeading,
                                       endPoint: .bottomTrailing)
                    )
                    if !reduceMotion {
                        Sheen().clipShape(Capsule())
                    }
                }
            }
            // Tinted rather than neutral shadow, so the capsule reads as
            // glowing from its own colour instead of casting a grey drop.
            .shadow(color: Theme.action.opacity(pressed ? 0.18 : 0.34),
                    radius: pressed ? 5 : 12, x: 0, y: pressed ? 2 : 6)
            .scaleEffect(pressed ? 0.965 : 1)
            .brightness(pressed ? -0.05 : 0)
            .animation(.spring(duration: 0.28, bounce: 0.28), value: pressed)
    }
}

/// A slow highlight sweeping across the fill. Signals "this generates
/// something" without a spinner, and reads as light moving over a surface.
private struct Sheen: View {
    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            // 3.4s sweep, then a pause — a continuous shimmer would be noise.
            let cycle = 3.4
            let phase = t.truncatingRemainder(dividingBy: cycle) / cycle
            GeometryReader { geo in
                let w = geo.size.width
                LinearGradient(
                    colors: [.white.opacity(0), .white.opacity(0.28), .white.opacity(0)],
                    startPoint: .leading, endPoint: .trailing
                )
                .frame(width: w * 0.45)
                // Travels from just off the leading edge to past the trailing
                // one; eased so it accelerates through the middle.
                .offset(x: -w * 0.5 + w * 1.6 * easeInOut(min(phase * 1.7, 1)))
                .blur(radius: 6)
            }
        }
        .allowsHitTesting(false)
    }

    private func easeInOut(_ x: Double) -> Double {
        x < 0.5 ? 2 * x * x : 1 - pow(-2 * x + 2, 2) / 2
    }
}
