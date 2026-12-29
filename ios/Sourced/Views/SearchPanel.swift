import SwiftUI
import SwiftData

/// A subject you can start from without typing.
struct Topic: Identifiable, Hashable {
    let name: String
    let symbol: String
    let questions: [String]
    var id: String { name }

    static let all = [
        Topic(name: "Strength", symbol: "dumbbell.fill", questions: [
            "optimal rep range for hypertrophy",
            "is it ok to lift weights every day",
            "does stretching prevent muscle soreness",
        ]),
        Topic(name: "Nutrition", symbol: "fork.knife", questions: [
            "how much protein is optimal for muscle growth",
            "does creatine affect kidney function",
            "does intermittent fasting help fat loss",
        ]),
        Topic(name: "Sleep", symbol: "moon.fill", questions: [
            "how does caffeine affect sleep quality",
            "does magnesium improve sleep",
            "does alcohol affect sleep",
        ]),
        Topic(name: "Heart", symbol: "heart.fill", questions: [
            "does running lower blood pressure",
            "does coffee raise blood pressure",
            "how much cardio for heart health",
        ]),
    ]
}

/// Search, resting on top of the keyboard: type, or tap a subject, a past
/// question, or a suggestion. Everything is within reach of one thumb.
struct SearchPanel: View {
    @Binding var query: String
    let onSearch: (String) -> Void

    @Query(sort: \SearchHistoryItem.lastRun, order: .reverse)
    private var history: [SearchHistoryItem]
    @FocusState private var isFocused: Bool
    @State private var topic: Topic?

    private static let shape = UnevenRoundedRectangle(
        topLeadingRadius: 30, topTrailingRadius: 30, style: .continuous)

    var body: some View {
        VStack(spacing: 14) {
            field
            topics
            suggestions
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .background {
            Self.shape
                .fill(.regularMaterial)
                .overlay(Self.shape.fill(Theme.panel))
                .shadow(color: .black.opacity(0.12), radius: 24, y: -4)
                .ignoresSafeArea(edges: .bottom)
                // Carries on under the keyboard, whose own corners are round.
                .ignoresSafeArea(.keyboard)
        }
        .onAppear { isFocused = true }
    }

    private var field: some View {
        HStack(spacing: 8) {
            TextField("Ask a health question", text: $query)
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
        .tint(.blue)
        .padding(.leading, 18)
        .padding(.trailing, 10)
        .frame(minHeight: 50)
        .background(Theme.field, in: Capsule())
        .overlay(Capsule().stroke(Theme.rule.opacity(0.5), lineWidth: Theme.hairline))
        .animation(Motion.release, value: query.isEmpty)
    }

    private var topics: some View {
        HStack(spacing: 8) {
            ForEach(Topic.all) { item in
                let isOn = topic == item && query.isEmpty
                Button {
                    withAnimation(Motion.release) { topic = isOn ? nil : item }
                } label: {
                    Image(systemName: item.symbol)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(isOn ? Theme.paper : Theme.ink.opacity(0.7))
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(isOn ? Theme.ink : Theme.tile,
                                    in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(ChromePressStyle())
                .accessibilityLabel(item.name)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }

    private var suggestions: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(rows) { row in
                    Button { onSearch(row.question) } label: {
                        HStack(spacing: 12) {
                            IconTile(symbol: row.symbol)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(row.question)
                                    .font(.system(size: 16))
                                    .foregroundStyle(Theme.ink)
                                    .lineLimit(1)
                                Text(row.detail)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.muted)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 4)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RowPressStyle())
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: 164)
    }

    private struct Row: Identifiable {
        let question: String
        let detail: String
        let symbol: String
        var id: String { question }
    }

    /// Typing searches everything; a chosen subject narrows; otherwise what you asked
    /// lately leads, with starting points after it.
    private var rows: [Row] {
        let typed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let chosen = typed.isEmpty ? topic : nil
        let subjects = chosen.map { [$0] } ?? Topic.all
        let asked = chosen == nil
            ? history.map { Row(question: $0.query, detail: "Asked before", symbol: "clock") } : []
        let starters = subjects.flatMap { subject in
            subject.questions.map { Row(question: $0, detail: subject.name, symbol: subject.symbol) }
        }

        var seen = Set<String>()
        var result: [Row] = []
        if typed.count >= 3 {
            seen.insert(typed)
            result.append(Row(question: query.trimmingCharacters(in: .whitespacesAndNewlines),
                              detail: "Search the research", symbol: "magnifyingglass"))
        }
        let lead = typed.isEmpty ? Array(asked.prefix(2)) : asked
        for row in lead + starters
        where typed.isEmpty || row.question.lowercased().contains(typed) {
            if seen.insert(row.question.lowercased()).inserted { result.append(row) }
        }
        return Array(result.prefix(12))
    }
}
