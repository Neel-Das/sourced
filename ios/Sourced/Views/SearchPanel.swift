import SwiftUI
import SwiftData

/// Search, resting on top of the keyboard: type, or tap one of three questions
/// beneath. Those are what you asked lately, or somewhere to start.
struct SearchPanel: View {
    @Binding var query: String
    /// False while something covers the panel, which then has no business
    /// holding the keyboard up.
    let isActive: Bool
    let onSearch: (String) -> Void

    @Query(sort: \SearchHistoryItem.lastRun, order: .reverse)
    private var history: [SearchHistoryItem]
    @ObservedObject private var preferences = Preferences.shared
    @FocusState private var isFocused: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 46
    /// Set by submitting too little, cleared by typing more.
    @State private var isTooShort = false

    private static let shape = UnevenRoundedRectangle(
        topLeadingRadius: 30, topTrailingRadius: 30, style: .continuous)

    var body: some View {
        VStack(spacing: 8) {
            field
            if let problem {
                Text(problem)
                    .metaText(14)
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 18)
                    .transition(.opacity)
                    .accessibilityIdentifier("search.problem")
            }
            suggestions
        }
        .frame(maxWidth: 640)
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .frame(maxWidth: .infinity)
        // Past this the keyboard leaves no room for the question itself.
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .background {
            PanelBackdrop()
                .clipShape(Self.shape)
                .overlay(Self.shape.stroke(.white.opacity(0.14), lineWidth: Theme.hairline))
                .shadow(color: .black.opacity(0.12), radius: 24, y: -4)
                .ignoresSafeArea(edges: .bottom)
                // Carries on under the keyboard, whose own corners are round.
                .ignoresSafeArea(.keyboard)
        }
        .animation(Motion.release, value: problem)
        .onAppear { isFocused = isActive }
        .onChange(of: isActive) { isFocused = isActive }
        .onChange(of: query) { isTooShort = false }
    }

    private var problem: String? {
        let length = query.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count
        if length > SearchViewModel.longest {
            return "Too long by \(length - SearchViewModel.longest). Try a shorter question."
        }
        return isTooShort ? "Ask in a few more letters." : nil
    }

    private func submit() {
        guard TabStore.canAsk(query) else {
            // Return lowers the keyboard on its own; there is more to type.
            isFocused = true
            isTooShort = problem == nil
            return
        }
        onSearch(query)
    }

    private var field: some View {
        HStack(spacing: 8) {
            TextField("", text: $query,
                      prompt: Text("Ask a health question").foregroundStyle(.white.opacity(0.6)))
                .metaText(17)
                .focused($isFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onSubmit(submit)
                .accessibilityLabel("Ask a health question")
                .accessibilityIdentifier("search.field")
            if !query.isEmpty {
                Button {
                    query = ""
                    isFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(Theme.faint)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Clear")
                .accessibilityIdentifier("search.clear")
                .transition(.opacity)
            }
        }
        .tint(.white)
        .padding(.leading, 18)
        .padding(.trailing, 4)
        .frame(minHeight: 50)
        .background(.white.opacity(0.13), in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.16), lineWidth: Theme.hairline))
        .animation(Motion.release, value: query.isEmpty)
        .layoutPriority(1)
    }

    @ViewBuilder
    private var suggestions: some View {
        if typeSize.isAccessibilitySize {
            // Three large rows would cover History and Settings on a small phone.
            // The part of a second one says there is more to scroll to.
            ScrollView { list }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: rowHeight * 1.6)
        } else {
            // Always three rows tall, so the field stays put while typing.
            list.frame(height: rowHeight * 3, alignment: .top)
                .padding(.bottom, 6)
        }
    }

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                Button { onSearch(row.question) } label: {
                    HStack(spacing: 14) {
                        Image(systemName: row.isRecent ? "clock" : "magnifyingglass")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Theme.muted)
                            .frame(width: 20)
                            .accessibilityHidden(true)
                        Text(row.question)
                            .metaText(16)
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: rowHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle())
                .accessibilityIdentifier("suggestion.\(index + 1)")
            }
        }
    }

    private struct Row: Identifiable {
        let question: String
        var isRecent = false
        var id: String { question }
    }

    /// Past questions first, then starting points, narrowed by what is typed.
    private var rows: [Row] {
        let typed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let all = history.map { Row(question: $0.query, isRecent: true) }
            + preferences.starterQuestions.map { Row(question: $0) }
        var seen: Set<String> = [typed]
        let matches = all.filter { row in
            let question = row.question.lowercased()
            return (typed.isEmpty || question.contains(typed)) && seen.insert(question).inserted
        }
        return Array(matches.prefix(3))
    }
}
