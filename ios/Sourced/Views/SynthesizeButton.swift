import SwiftUI

/// The primary action in the app, and the only saturated surface in it.
///
/// Everything else is a reading surface — paper white, hairlines, quality
/// colour reserved for describing evidence. This is the one control that *does*
/// something, so it earns the one filled, coloured, moving element: a cyan-to-
/// blue capsule matching the liquid loader it summons, and well clear of the
/// green/ochre quality ramp so an action is never read as an evidence rating.
///
/// Motion is split between two states:
///   • at rest, a slow sheen crossing the fill — alive, but quiet
///   • on press, a ripple flooding out from the centre and a pop on the icon,
///     so the tap produces an event rather than just a dimming
/// Both are suppressed under Reduce Motion.
struct SynthesizeButton: View {
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    /// Advanced on each tap; drives one ripple + icon pop per press.
    @State private var pulse = 0

    var body: some View {
        Button {
            if !reduceMotion { pulse += 1 }
            action()
        } label: {
            HStack(spacing: 8 * scale) {
                Image(systemName: "sparkles")
                    .font(.system(size: 15 * scale, weight: .semibold))
                    .symbolEffect(.bounce, value: pulse)
                Text("synthesize")
                    .font(.system(size: 16 * scale, weight: .semibold))
                    .tracking(0.2)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15 * scale)
        }
        .buttonStyle(SynthesizeButtonStyle(reduceMotion: reduceMotion, pulse: pulse))
        .accessibilityLabel("Synthesize the evidence")
    }
}

private struct SynthesizeButtonStyle: ButtonStyle {
    let reduceMotion: Bool
    let pulse: Int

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
                        Sheen()
                        Ripple(trigger: pulse)
                    }
                }
                .clipShape(Capsule())
            }
            // Tinted rather than neutral shadow, so the capsule reads as
            // glowing from its own colour instead of casting a grey drop.
            .shadow(color: Theme.action.opacity(pressed ? 0.20 : 0.36),
                    radius: pressed ? 5 : 12, x: 0, y: pressed ? 2 : 6)
            .scaleEffect(pressed ? 0.965 : 1)
            .brightness(pressed ? -0.04 : 0)
            .animation(.spring(duration: 0.28, bounce: 0.28), value: pressed)
    }
}

/// A bright wavefront flooding out from the centre on each press, then fading.
/// Reads as the surface reacting to the touch — the same liquid language as
/// the loader the button leads into.
private struct Ripple: View {
    let trigger: Int
    @State private var progress: CGFloat = 1   // 1 = finished / invisible

    var body: some View {
        GeometryReader { geo in
            let maxDim = max(geo.size.width, geo.size.height) * 1.25
            Circle()
                .fill(
                    RadialGradient(
                        colors: [.white.opacity(0.45), .white.opacity(0.10), .clear],
                        center: .center, startRadius: 0, endRadius: maxDim / 2
                    )
                )
                .frame(width: maxDim, height: maxDim)
                .scaleEffect(progress)
                // Fades as it expands, so the wavefront thins out rather than
                // stopping abruptly at the capsule edge.
                .opacity(Double(1 - progress))
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
                .blur(radius: 3)
        }
        .allowsHitTesting(false)
        .onChange(of: trigger) { _, _ in
            progress = 0.15
            withAnimation(.easeOut(duration: 0.55)) { progress = 1 }
        }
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
