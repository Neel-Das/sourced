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
                    VStack(spacing: 10) {
                        SectionLabel("No searches yet")
                        Text("Questions you ask appear here. Tap one to run it again.")
                            .serifText(15)
                            .foregroundStyle(Theme.muted)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, 40)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(history) { item in
                            ZStack(alignment: .leading) {
                                // Hides the system disclosure chevron so rows
                                // stay as quiet as the rest of the app.
                                NavigationLink {
                                    RerunContainer(query: item.query)
                                } label: { EmptyView() }
                                .opacity(0)

                                VStack(alignment: .leading, spacing: 5) {
                                    Text(item.query)
                                        .displayTitle(16, weight: .regular)
                                        .foregroundStyle(Theme.ink)
                                        .fixedSize(horizontal: false, vertical: true)
                                    HStack(spacing: 5) {
                                        Text(item.lastRun, style: .date)
                                        Text("·")
                                        Text(item.hadResults
                                             ? "\(item.resultCount) result\(item.resultCount == 1 ? "" : "s")"
                                             : "no results")
                                    }
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.faint)
                                }
                                .padding(.vertical, 8)
                            }
                            .listRowInsets(EdgeInsets(top: 0, leading: Theme.margin,
                                                      bottom: 0, trailing: Theme.margin))
                            .listRowSeparatorTint(Theme.rule)
                        }
                        .onDelete(perform: delete)
                    }
                    .listStyle(.plain)
                }
            }
            .background(Theme.paper)
            .navigationTitle("history")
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
        ZStack {
            switch vm.state {
            case .idle, .loading:
                SearchingView(query: vm.query,
                              message: vm.query == query ? "Running this search again"
                                                         : "Searching peer-reviewed research")
            case .results(let response):
                ResultsList(response: response)
            case .noResults(let response):
                NoResultsView(response: response) { broadened in
                    Task { await vm.rerun(broadened, context: context) }
                }
            case .failed(let message, let retryable):
                RetryStateView(message: message, retryable: retryable) {
                    Task { await vm.rerun(query, context: context) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(Motion.state, value: vm.state)
        .background(Theme.paper)
        .navigationTitle(vm.query.isEmpty ? query : vm.query)
        .navigationBarTitleDisplayMode(.inline)
        .task { await vm.rerun(query, context: context) }
    }
}
