import SwiftUI
import SwiftData

/// Search, resting on top of the keyboard: type, or tap one of three questions
/// beneath. Those are what you asked lately, or somewhere to start.
struct SearchPanel: View {
    @Binding var query: String
    let onSearch: (String) -> Void

    @Query(sort: \SearchHistoryItem.lastRun, order: .reverse)
    private var history: [SearchHistoryItem]
    @FocusState private var isFocused: Bool

    private static let starters = [
        "how much protein is optimal for muscle growth",
        "how does caffeine affect sleep quality",
        "does creatine affect kidney function",
        "does running lower blood pressure",
        "is it ok to lift weights every day",
        "does intermittent fasting help fat loss",
        "does magnesium improve sleep",
    ]
    private static let rowHeight: CGFloat = 46

    private static let shape = UnevenRoundedRectangle(
        topLeadingRadius: 30, topTrailingRadius: 30, style: .continuous)

    var body: some View {
        VStack(spacing: 8) {
            field
            suggestions
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .background {
            PanelBackdrop()
                .clipShape(Self.shape)
                .overlay(Self.shape.stroke(.white.opacity(0.14), lineWidth: Theme.hairline))
                .shadow(color: .black.opacity(0.12), radius: 24, y: -4)
                .ignoresSafeArea(edges: .bottom)
                // Carries on under the keyboard, whose own corners are round.
                .ignoresSafeArea(.keyboard)
        }
        .onAppear { isFocused = true }
    }

    private var field: some View {
        HStack(spacing: 8) {
            TextField("", text: $query,
                      prompt: Text("Ask a health question").foregroundStyle(.white.opacity(0.6)))
                .font(.system(size: 17))
                .focused($isFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onSubmit { onSearch(query) }
                .accessibilityIdentifier("search.field")
            if !query.isEmpty {
                Button {
                    query = ""
                    isFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(Theme.faint)
                        .frame(width: 32, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Clear")
                .transition(.opacity)
            }
        }
        .tint(.white)
        .padding(.leading, 18)
        .padding(.trailing, 10)
        .frame(minHeight: 50)
        .background(.white.opacity(0.13), in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.16), lineWidth: Theme.hairline))
        .animation(Motion.release, value: query.isEmpty)
    }

    private var suggestions: some View {
        VStack(spacing: 0) {
            ForEach(rows) { row in
                Button { onSearch(row.question) } label: {
                    HStack(spacing: 14) {
                        Image(systemName: row.isRecent ? "clock" : "magnifyingglass")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Theme.muted)
                            .frame(width: 20)
                            .accessibilityHidden(true)
                        Text(row.question)
                            .font(.system(size: 16))
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: Self.rowHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle())
            }
        }
        // Always three rows tall, so the field stays put while typing.
        .frame(height: Self.rowHeight * 3, alignment: .top)
        .padding(.bottom, 6)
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
            + Self.starters.map { Row(question: $0) }
        var seen: Set<String> = [typed]
        let matches = all.filter { row in
            let question = row.question.lowercased()
            return (typed.isEmpty || question.contains(typed)) && seen.insert(question).inserted
        }
        return Array(matches.prefix(3))
    }
}
