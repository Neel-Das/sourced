import SwiftUI
import SwiftData

/// The whole app on one screen: pages fill it, one bar floats over them, and
/// search rises from the bottom when called.
struct BrowseScreen: View {
    @StateObject private var vm = SearchViewModel()
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Environment(\.colorScheme) private var scheme
    @AppStorage("readerTheme") private var readerTheme: ReaderTheme = .automatic

    @State private var path: [Paper] = []
    @State private var draft = ""
    @State private var isSearching = true
    @State private var showHistory = false
    @State private var showSummary = false

    private var results: SearchResponse? {
        if case .results(let response) = vm.state { return response }
        return nil
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            SkyBackdrop()

            if vm.state != .idle {
                pages
                    .ignoresSafeArea(.keyboard)
                    .accessibilityHidden(isSearching)
                    .transition(.opacity)
            }

            if isSearching {
                if vm.state != .idle { scrim }
                SearchPanel(query: $draft) { search($0) }
                    .transition(reduceMotion ? .opacity
                                             : .move(edge: .bottom).combined(with: .opacity))
                    .zIndex(1)
            }
        }
        .sheet(isPresented: $showHistory) {
            HistorySheet { search($0) }
        }
        .sheet(isPresented: $showSummary) {
            if let results {
                NavigationStack {
                    SummaryView(query: results.query, papers: results.papers)
                }
                .presentationCornerRadius(30)
            }
        }
        #if DEBUG
        // Lets a debug build open straight into a given search, so the
        // results/detail screens can be exercised without hand-driving the
        // UI:  simctl launch <udid> com.sourced.app -SOURCED_LAUNCH_QUERY "…"
        // Adding -SOURCED_LAUNCH_SUMMARY 1 opens the synthesis as well.
        .task {
            guard vm.state == .idle,
                  let seeded = UserDefaults.standard.string(forKey: "SOURCED_LAUNCH_QUERY"),
                  !seeded.isEmpty else { return }
            isSearching = false
            await vm.rerun(seeded, context: context)
            if results != nil, UserDefaults.standard.bool(forKey: "SOURCED_LAUNCH_SUMMARY") {
                showSummary = true
            }
        }
        #endif
    }

    // MARK: Pages

    private var pages: some View {
        NavigationStack(path: $path) {
            page
                .background(SwipeBackEnabler())
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: Paper.self) { paper in
                    PaperDetailView(paper: paper)
                        .toolbar(.hidden, for: .navigationBar)
                }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { bar }
        .background(Theme.paper.ignoresSafeArea())
    }

    private var page: some View {
        // A ZStack, not a Group, so outgoing and incoming states overlap and
        // dissolve instead of cutting.
        ZStack {
            switch vm.state {
            case .idle:
                Color.clear
            case .loading:
                SearchingView(query: vm.query)
            case .results(let response):
                ResultsList(response: response)
            case .noResults(let response):
                NoResultsView(response: response) { search($0) }
            case .failed(let message, let retryable):
                RetryStateView(message: message, retryable: retryable) {
                    Task { await vm.retry(context: context) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(Motion.state, value: vm.state)
        .statusBarBacking(Theme.paper)
        .background(Theme.paper.ignoresSafeArea())
    }

    private var bar: some View {
        BottomBar(isReading: !path.isEmpty,
                  onLeading: {
                      if path.isEmpty { showHistory = true } else { path.removeLast() }
                  },
                  onSearch: {
                      draft = ""
                      withAnimation(Motion.panel) { isSearching = true }
                  }) {
            if let paper = path.last {
                ReaderMenu(paper: paper)
                    .transition(.opacity)
            } else if results != nil {
                SynthesizeButton { showSummary = true }
                    .transition(.opacity)
            }
        }
        // Over a coloured page the glass follows the page, not the phone.
        .environment(\.colorScheme, path.isEmpty ? scheme : readerTheme.scheme ?? scheme)
        .animation(Motion.release, value: path.isEmpty)
        .animation(Motion.release, value: results != nil)
    }

    // MARK: Search

    private var scrim: some View {
        Color.black.opacity(0.28)
            .ignoresSafeArea()
            .onTapGesture { withAnimation(Motion.panel) { isSearching = false } }
            .transition(.opacity)
            .accessibilityLabel("Close search")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("search.dismiss")
    }

    private func search(_ question: String) {
        guard question.trimmingCharacters(in: .whitespacesAndNewlines).count >= 3 else { return }
        showHistory = false
        path = []
        withAnimation(Motion.panel) { isSearching = false }
        Task { await vm.rerun(question, context: context) }
    }
}
