import SwiftUI
import SwiftData

/// Everything asked so far. Tapping a question opens it in a tab.
struct HistorySheet: View {
    let onSelect: (String) -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \SearchHistoryItem.lastRun, order: .reverse)
    private var history: [SearchHistoryItem]
    @State private var sought = ""
    @State private var asksToClear = false

    /// Below this, looking is quicker than typing.
    private static let worthSearching = 10

    private var shown: [SearchHistoryItem] {
        let wanted = sought.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty else { return history }
        return history.filter { $0.query.localizedStandardContains(wanted) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if history.isEmpty {
                    Headline(primary: "Nothing here yet.",
                             secondary: "Questions you ask are kept on this phone.")
                        .padding(.horizontal, Theme.margin)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .padding(.top, 12)
                } else if history.count >= Self.worthSearching || !sought.isEmpty {
                    list.searchable(text: $sought,
                                    placement: .navigationBarDrawer(displayMode: .always),
                                    prompt: "Search history")
                } else {
                    list
                }
            }
            .navigationTitle("History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { CloseButton { dismiss() } }
                if !history.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Clear all") { asksToClear = true }
                            .tint(Theme.ink)
                            .accessibilityIdentifier("history.clear")
                            .confirmationDialog("Clear all history?", isPresented: $asksToClear,
                                                titleVisibility: .visible) {
                                Button("Clear all", role: .destructive) { delete(history) }
                                Button("Cancel", role: .cancel) {}
                            } message: {
                                Text("This also removes the copies saved on this phone. Open tabs stay, but may need a connection to load again.")
                            }
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationCornerRadius(30)
    }

    private var list: some View {
        List {
            ForEach(shown) { item in
                Button { onSelect(item.query) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.query.sentenceCased)
                            .metaText(17)
                            .foregroundStyle(Theme.ink)
                            .lineLimit(2)
                        Text(detail(item))
                            .metaText()
                            .foregroundStyle(Theme.muted)
                    }
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowPressStyle())
                .accessibilityIdentifier("history.item")
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
            .onDelete { offsets in delete(offsets.map { shown[$0] }) }
        }
        .overlay {
            if shown.isEmpty {
                Text("No questions match.")
                    .metaText(15)
                    .foregroundStyle(Theme.muted)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private func detail(_ item: SearchHistoryItem) -> String {
        let day = item.lastRun.formatted(date: .abbreviated, time: .omitted)
        guard item.hadResults else { return "\(day) · No results" }
        // Left before the answer came.
        guard item.resultCount > 0 else { return day }
        return "\(day) · \(item.resultCount) result\(item.resultCount == 1 ? "" : "s")"
    }

    private func delete(_ items: [SearchHistoryItem]) {
        // The system may hold its own copy of an answer.
        URLCache.shared.removeAllCachedResponses()
        for item in items {
            Library.shared.remove(question: item.query)
            context.delete(item)
        }
        try? context.save()
    }
}

/// Closes a sheet.
struct CloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: "xmark") }
            .tint(Theme.ink)
            .accessibilityLabel("Close")
    }
}
