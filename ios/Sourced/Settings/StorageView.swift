import SwiftUI
import SwiftData

/// What the phone keeps, and the two ways to be rid of it.
struct StorageView: View {
    @Environment(\.modelContext) private var context
    @Query private var history: [SearchHistoryItem]

    @State private var usage: Library.Usage?
    @State private var hasLatest = false
    @State private var confirmingSaved = false
    @State private var confirmingHistory = false
    @State private var isClearing = false
    @State private var failed = false
    @State private var clearings = 0

    var body: some View {
        SettingsPage(title: "Saved on this phone") {
            Text("What you've opened is kept here, so you can read it again with no connection.")
                .bodyText()
                .foregroundStyle(Theme.muted)

            VStack(spacing: 0) {
                amount("Searches", usage?.searches.formatted())
                Rule()
                amount("Syntheses", usage?.syntheses.formatted())
                Rule()
                amount("Paper breakdowns", usage?.breakdowns.formatted())
                Rule()
                amount("Size", usage?.sizeLabel)
                Rule()
                amount("Questions in history", history.count.formatted())
            }

            VStack(alignment: .leading, spacing: 0) {
                clearButton("Clear saved research", id: "clearSaved",
                            enabled: usage?.isEmpty == false || hasLatest) { confirmingSaved = true }
                    .alert("Clear saved research?", isPresented: $confirmingSaved) {
                        Button("Clear", role: .destructive, action: clearSaved)
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("This deletes every search, synthesis, paper breakdown and list of latest papers saved on this phone. Your history and the examples that come with the app stay. Open tabs stay too, but may need a connection to load again.")
                    }
                Rule()
                clearButton("Clear history", id: "clearHistory",
                            enabled: !history.isEmpty) { confirmingHistory = true }
                    .alert("Clear history?", isPresented: $confirmingHistory) {
                        Button("Clear", role: .destructive, action: clearHistory)
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("This deletes every question in your history, with the results and syntheses saved for it. Paper breakdowns and the examples that come with the app stay. Open tabs stay too, but may need a connection to load again.")
                    }
            }

            if failed {
                Text("Some of it couldn't be deleted. Please try again.")
                    .metaText(15)
                    .foregroundStyle(Theme.muted)
                    .accessibilityIdentifier("storage.failed")
            }
        }
        .task { await measure() }
        .sensoryFeedback(.success, trigger: clearings)
    }

    private func amount(_ title: String, _ value: String?) -> some View {
        SettingsRow(title: title, value: value ?? " ", opens: false)
            .accessibilityIdentifier("storage.\(title)")
    }

    private func clearButton(_ title: String, id: String, enabled: Bool,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .metaText(17)
                .foregroundStyle(enabled ? Theme.score(0) : Theme.faint)
                .multilineTextAlignment(.leading)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .disabled(!enabled || isClearing)
        .accessibilityIdentifier("storage.\(id)")
    }

    // MARK: Clearing

    private func measure() async {
        usage = await Task.detached { Library.shared.usage() }.value
        hasLatest = LatestCache.hasSaved
    }

    private func clearSaved() {
        clear {
            try Library.shared.removeAll()
            try await LatestCache.shared.clear()
        }
    }

    private func clearHistory() {
        let questions = history.map(\.query)
        history.forEach(context.delete)
        do {
            try context.save()
        } catch {
            context.rollback()
            failed = true
            return
        }
        clear { Library.shared.remove(questions: questions) }
    }

    private func clear(_ work: @escaping @Sendable () async throws -> Void) {
        isClearing = true
        Task {
            failed = await Task.detached {
                // The system may hold its own copy of an answer, and the
                // question is in its address.
                URLCache.shared.removeAllCachedResponses()
                do { try await work(); return false } catch { return true }
            }.value
            await measure()
            isClearing = false
            if !failed { clearings += 1 }
            NotificationCenter.default.post(name: .savedResearchCleared, object: nil)
        }
    }
}
