import SwiftUI

/// A section label that doubles as a disclosure control, with its content
/// collapsed underneath.
///
/// The detail view is a stack of these. Keeping them collapsed by default means
/// a paper opens as a readable title page rather than a wall of prose, and the
/// reader expands the layer they want — the finding, the method, or the raw
/// abstract.
struct CollapsibleSection<Content: View>: View {
    let title: String
    /// Optional short note beside the chevron — used to flag that a section is
    /// still loading or has nothing in it, so the reader knows whether tapping
    /// is worth it before they tap.
    var trailingNote: String? = nil
    @Binding var isExpanded: Bool
    @ViewBuilder var content: () -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : Motion.disclosure) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Text(title)
                        .metaText(17, weight: .semibold)
                        .foregroundStyle(Theme.ink)
                    Spacer(minLength: 8)
                    if let note = trailingNote {
                        Text(note)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.faint)
                            .transition(.opacity)
                    }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.muted)
                        .rotationEffect(.degrees(isExpanded ? 0 : -90))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(isExpanded ? "Collapses this section" : "Expands this section")

            if isExpanded {
                content()
                    .padding(.top, 12)
                    .transition(.opacity)
            }
        }
        // Text is revealed by the opening edge rather than drawn over the
        // section below while the height catches up.
        .clipped()
    }
}

/// Body copy for a collapsible section: plain-language prose, or a quiet note
/// when the abstract did not state what the section asks for.
struct SectionProse: View {
    let text: String
    /// Shown when `text` is empty. Phrased as a limit of the source, never as
    /// an app failure, because that distinction is the product.
    let fallback: String
    var size: CGFloat = 16

    var body: some View {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Text(fallback)
                .serifText(14)
                .foregroundStyle(Theme.faint)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(text)
                .serifText(size)
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
