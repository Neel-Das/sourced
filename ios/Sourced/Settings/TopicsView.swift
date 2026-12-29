import SwiftUI

/// Which topics the suggested questions are drawn from.
struct TopicsView: View {
    @ObservedObject private var preferences: Preferences = .shared

    var body: some View {
        SettingsPage(title: "Topics") {
            Text("Suggested questions come from the topics you pick. With none picked, they come from all of them.")
                .bodyText()
                .foregroundStyle(Theme.muted)

            VStack(spacing: 0) {
                ForEach(Interest.allCases) { topic in
                    if topic != Interest.allCases.first { Rule() }
                    row(topic)
                }
            }
        }
        .sensoryFeedback(.selection, trigger: preferences.interests)
    }

    private func row(_ topic: Interest) -> some View {
        let isChosen = preferences.interests.contains(topic)
        return Button {
            preferences.interests.formSymmetricDifference([topic])
        } label: {
            HStack(spacing: 12) {
                Text(topic.title)
                    .metaText(17)
                    .foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "checkmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .opacity(isChosen ? 1 : 0)
                    .animation(Motion.release, value: isChosen)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 14)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .accessibilityIdentifier("topics.\(topic.rawValue)")
    }
}
