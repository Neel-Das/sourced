import SwiftUI

/// The one solid control in the bar. Everything beside it is glass, so the
/// action worth taking on a page of results is plain without extra colour.
struct SynthesizeButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Synthesize", systemImage: "sparkles")
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
        }
        .buttonStyle(PillButtonStyle())
        .accessibilityLabel("Synthesize the evidence")
        .accessibilityIdentifier("bar.synthesize")
    }
}
