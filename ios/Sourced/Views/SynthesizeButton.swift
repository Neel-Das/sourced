import SwiftUI

/// The primary action in the app, and the only saturated surface in it.
///
/// Everything else is a reading surface — paper white, hairlines, quality
/// colour reserved for describing evidence. This is the one control that *does*
/// something, so it earns the one filled, coloured element: a cyan-to-
/// blue capsule matching the liquid loader it summons, and well clear of the
/// green/ochre quality ramp so an action is never read as an evidence rating.
///
/// It holds still until touched. The colour already marks it as the primary
/// action, and it sits over text people are reading, so it moves only in
/// answer to a press: the capsule sinks slightly and its shadow tightens.
struct SynthesizeButton: View {
    let action: () -> Void

    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8 * scale) {
                Image(systemName: "sparkles")
                    .font(.system(size: 15 * scale, weight: .semibold))
                Text("synthesize")
                    .font(.system(size: 16 * scale, weight: .semibold))
                    .tracking(0.2)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15 * scale)
        }
        .buttonStyle(SynthesizeButtonStyle())
        .accessibilityLabel("Synthesize the evidence")
    }
}

private struct SynthesizeButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed

        configuration.label
            .background {
                Capsule().fill(
                    LinearGradient(colors: [Theme.action, Theme.actionDeep],
                                   startPoint: .topLeading,
                                   endPoint: .bottomTrailing)
                )
            }
            // Tinted rather than neutral, so the lift belongs to the capsule
            // instead of reading as a grey drop.
            .shadow(color: Theme.action.opacity(pressed ? 0.16 : 0.24),
                    radius: pressed ? 4 : 9, x: 0, y: pressed ? 2 : 4)
            .scaleEffect(pressed ? 0.975 : 1)
            .brightness(pressed ? -0.05 : 0)
            .animation(Motion.press(pressed), value: pressed)
    }
}
