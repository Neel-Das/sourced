import SwiftUI

/// Offers a question with its typos put right. One tap corrects it and searches.
struct SpellingBubble: View {
    let correction: SpellingCorrection
    let onAccept: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    private static let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)

    var body: some View {
        Button(action: onAccept) {
            HStack(spacing: 12) {
                Text(wording)
                    .metaText(17)
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.leading)
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 3)
                Image(systemName: "arrow.right")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.paper)
                    .frame(width: 34, height: 34)
                    // Plain white: glass dims the system's own colours.
                    .background(.white, in: Circle())
            }
            .padding(.leading, 18)
            .padding(.trailing, 9)
            .padding(.vertical, 8)
            .frame(minHeight: 52)
            .contentShape(Self.shape)
            .modifier(BubbleSurface(shape: Self.shape))
        }
        .buttonStyle(ChromePressStyle())
        // Past this it would cover History and Settings on a small phone.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityLabel("Did you mean \(correction.question)? Correct and search")
        .accessibilityIdentifier("search.correction")
        .task {
            // After VoiceOver has finished with the key that was pressed.
            guard (try? await Task.sleep(for: .milliseconds(500))) != nil else { return }
            var spoken = AttributedString("Did you mean \(correction.question)?")
            spoken.accessibilitySpeechAnnouncementPriority = .high
            AccessibilityNotification.Announcement(spoken).post()
        }
    }

    private var wording: AttributedString {
        correction.excerpt(longest: typeSize.isAccessibilitySize ? 40 : 80).reduce(into: AttributedString()) { text, piece in
            var part = AttributedString(piece.text)
            if piece.isChanged {
                part.inlinePresentationIntent = .stronglyEmphasized
                part.foregroundColor = .white
            }
            text += part
        }
    }
}

/// Whether a correction is showing, for whatever is behind it to make way.
struct OffersCorrection: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// Glass in the panel's own colour, so it reads over a page as well as the sky.
private struct BubbleSurface: ViewModifier {
    let shape: RoundedRectangle
    private static let tint = Color(red: 0.66, green: 0.22, blue: 0.22)

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.tint(Self.tint.opacity(0.95)).interactive(), in: shape)
        } else {
            content
                .background(Self.tint.opacity(0.95), in: shape)
                .background(.regularMaterial, in: shape)
                .overlay(shape.stroke(.white.opacity(0.2), lineWidth: Theme.hairline))
                .shadow(color: .black.opacity(0.18), radius: 14, y: 4)
        }
    }
}
