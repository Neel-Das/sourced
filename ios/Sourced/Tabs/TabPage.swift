import SwiftUI
import SwiftData

/// One tab's page: its results, and the paper opened from them.
struct TabPage: View {
    @Bindable var tab: BrowserTab
    /// Whether this is the page being read, with nothing over it.
    let isLive: Bool
    let onAsk: (String) -> Void
    let onPathChange: () -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack(path: $tab.path) {
            page
                .modifier(BarRoom())
                // On what the stack holds: hiding the stack itself doesn't reach inside.
                .accessibilityHidden(!isLive)
                .background(SwipeBackEnabler { [weak tab] in tab?.pageView = $0 })
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: Paper.self) { paper in
                    PaperDetailView(paper: paper)
                        .modifier(BarRoom())
                        // Here too: a tab brought back with a paper open starts
                        // on it, and the results beneath have yet to appear.
                        .background(SwipeBackEnabler { [weak tab] in tab?.pageView = $0 })
                        .accessibilityHidden(!isLive)
                        .toolbar(.hidden, for: .navigationBar)
                }
        }
        .background(Theme.paper.ignoresSafeArea())
        .onChange(of: tab.path) { onPathChange() }
        // The likeliest papers are read while the results are, so opening one
        // needn't wait.
        .task(id: toReadAhead.map(\.id)) { await OnDeviceReader.shared.readAhead(toReadAhead) }
    }

    private var toReadAhead: [Paper] {
        guard isLive, phase == .active, AIAccount.shared.provider == nil else { return [] }
        return Array(tab.model?.results?.papers.prefix(OnDeviceReader.headStart) ?? [])
    }

    private var page: some View {
        // A ZStack, not a Group, so outgoing and incoming states overlap and
        // dissolve instead of cutting.
        ZStack {
            if let model = tab.model, !tab.question.isEmpty {
                switch model.state {
                case .idle, .loading, .results:
                    // One view for all, so results settle into the page that was
                    // already there. A new question is a new page.
                    ResultsList(query: tab.question, response: model.results,
                                trouble: model.trouble, isRefreshing: model.isRefreshing,
                                topPaper: tab.topPaper,
                                onScroll: { tab.topPaper = $0 },
                                onOpen: { if tab.path.isEmpty { tab.path = [$0] } },
                                onRefresh: { await model.refresh(context: context) })
                        .id(tab.question)
                case .noResults(let response):
                    NoResultsView(response: response, onBroaden: onAsk)
                case .failed(let message, let retryable):
                    RetryStateView(message: message, retryable: retryable) {
                        Task { await model.retry(context: context) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(Motion.state, value: tab.model?.state)
        .statusBarBacking(Theme.paper)
        .background(Theme.paper.ignoresSafeArea())
    }
}

/// Room for the bar, which floats above every page. On each page in the stack:
/// put on the stack itself, it doesn't reach them.
private struct BarRoom: ViewModifier {
    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: Theme.barHeight + Theme.barMargin)
        }
    }
}
