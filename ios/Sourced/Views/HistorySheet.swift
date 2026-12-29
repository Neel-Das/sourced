import SwiftUI
import SwiftData

/// Everything asked so far. Tapping a question runs it again.
struct HistorySheet: View {
    let onSelect: (String) -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \SearchHistoryItem.lastRun, order: .reverse)
    private var history: [SearchHistoryItem]

    var body: some View {
        NavigationStack {
            Group {
                if history.isEmpty {
                    Headline(primary: "Nothing here yet.",
                             secondary: "Questions you ask are kept on this phone.")
                        .padding(.horizontal, Theme.margin)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .padding(.top, 12)
                } else {
                    list
                }
            }
            .navigationTitle("History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { CloseButton { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationCornerRadius(30)
    }

    private var list: some View {
        List {
            ForEach(history) { item in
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
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
            .onDelete(perform: delete)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private func detail(_ item: SearchHistoryItem) -> String {
        let day = item.lastRun.formatted(date: .abbreviated, time: .omitted)
        guard item.hadResults else { return "\(day) · No results" }
        return "\(day) · \(item.resultCount) result\(item.resultCount == 1 ? "" : "s")"
    }

    private func delete(_ offsets: IndexSet) {
        for index in offsets {
            Library.shared.remove(question: history[index].query)
            context.delete(history[index])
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
