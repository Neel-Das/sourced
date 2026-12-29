import SwiftUI
import SwiftData

/// The whole app on one screen: pages fill it, one bar floats over them, and
/// search rises from the bottom when called.
struct BrowseScreen: View {
    @StateObject private var vm = SearchViewModel()
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion


    @State private var path: [Paper] = []
    @State private var draft = ""
    @State private var isSearching = true
    @State private var showHistory = false
    @State private var showSummary = false

    private var results: SearchResponse? {
        if case .results(let response) = vm.state { return response }
        return nil
    }

    /// The page backs away while search is up, showing it is still there.
    private var isSteppedBack: Bool { isSearching && !reduceMotion }

    var body: some View {
        ZStack(alignment: .bottom) {
            SkyBackdrop()

            // Always built, even while hidden: making it on the first search
            // would hold up the very animation that reveals it.
            pages
                .ignoresSafeArea(.keyboard)
                .mask {
                    RoundedRectangle(cornerRadius: isSteppedBack ? 44 : 0, style: .continuous)
                        .ignoresSafeArea()
                }
                .scaleEffect(isSteppedBack ? 0.92 : 1, anchor: .top)
                .opacity(vm.state == .idle ? 0 : 1)
                .allowsHitTesting(!isSearching)
                .accessibilityHidden(isSearching)

            if isSearching {
                if vm.state != .idle { scrim }
                SearchPanel(query: $draft) { search($0) }
                    .transition(reduceMotion ? .opacity
                                             : .move(edge: .bottom).combined(with: .opacity))
                    .zIndex(1)
            }
        }
        .animation(Motion.panel, value: vm.state == .idle)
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
            case .loading, .results:
                // One view for both, so results settle into the page that was
                // already there. A new question is a new page.
                ResultsList(query: vm.query, response: results) {
                    Task { await vm.retry(context: context) }
                }
                    .id(vm.query)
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
                if let url = paper.readingURL {
                    ReadPaperButton(url: url)
                        .transition(.opacity)
                }
            } else if let results, vm.canSynthesize(results) {
                SynthesizeButton { showSummary = true }
                    .transition(.opacity)
            }
        }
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
