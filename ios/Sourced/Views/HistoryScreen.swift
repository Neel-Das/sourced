import SwiftUI
import SwiftData

struct HistoryScreen: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \SearchHistoryItem.lastRun, order: .reverse)
    private var history: [SearchHistoryItem]

    var body: some View {
        NavigationStack {
            Group {
                if history.isEmpty {
                    ContentUnavailableView("No searches yet", systemImage: "clock",
                                           description: Text("Your past queries appear here. Tap one to re-run it."))
                } else {
                    List {
                        ForEach(history) { item in
                            NavigationLink {
                                RerunContainer(query: item.query)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.query)
                                        .font(.subheadline)
                                    HStack {
                                        Text(item.lastRun, style: .date)
                                        Text("·")
                                        Text(item.hadResults ? "\(item.resultCount) results" : "no results")
                                    }
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .onDelete(perform: delete)
                    }
                }
            }
            .navigationTitle("History")
        }
    }

    private func delete(_ offsets: IndexSet) {
        for index in offsets { context.delete(history[index]) }
        try? context.save()
    }
}

/// Re-runs a stored query and shows its results (or no-results state).
private struct RerunContainer: View {
    let query: String
    @StateObject private var vm = SearchViewModel()
    @Environment(\.modelContext) private var context

    var body: some View {
        Group {
            switch vm.state {
            case .idle, .loading:
                ProgressView("Re-running…")
            case .results(let response):
                ResultsList(response: response)
            case .noResults(let response):
                NoResultsView(response: response) { _ in }
            case .failed(let message, let retryable):
                RetryStateView(message: message, retryable: retryable) {
                    Task { await vm.rerun(query, context: context) }
                }
            }
        }
        .navigationTitle(query)
        .navigationBarTitleDisplayMode(.inline)
        .task { await vm.rerun(query, context: context) }
    }
}
