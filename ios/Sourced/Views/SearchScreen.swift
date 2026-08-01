import SwiftUI
import SwiftData

struct SearchScreen: View {
    @StateObject private var vm = SearchViewModel()
    @Environment(\.modelContext) private var context

    var body: some View {
        NavigationStack {
            Group {
                switch vm.state {
                case .idle:
                    idleView
                case .loading:
                    SearchingView(query: vm.query)
                case .results(let response):
                    ResultsList(response: response)
                case .noResults(let response):
                    NoResultsView(response: response) { broadened in
                        vm.query = broadened
                        Task { await vm.runSearch(context: context) }
                    }
                case .failed(let message, let retryable):
                    RetryStateView(message: message, retryable: retryable) {
                        Task { await vm.retry(context: context) }
                    }
                }
            }
            .background(Theme.paper)
            // No app-name chrome — the search field is the whole interface.
            // Empty inline title keeps the bar compact and reclaims the space
            // the large "Sourced" title used to take.
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            // Pinned rather than the default collapsing placement: typing your
            // own question is the whole app, so the field must never be a
            // scroll-to-reveal affordance.
            .searchable(text: $vm.query,
                        placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Ask a health, exercise, or nutrition question")
            .onSubmit(of: .search) {
                Task { await vm.runSearch(context: context) }
            }
            #if DEBUG
            // Lets a debug build open straight into a given search, so the
            // results/detail screens can be exercised without hand-driving the
            // UI:  simctl launch <udid> com.sourced.app -SOURCED_LAUNCH_QUERY "…"
            .task {
                guard vm.state == .idle,
                      let seeded = UserDefaults.standard.string(forKey: "SOURCED_LAUNCH_QUERY"),
                      !seeded.isEmpty else { return }
                vm.query = seeded
                await vm.runSearch(context: context)
            }
            #endif
        }
    }

    private var idleView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Answers assembled only from peer-reviewed research — never blogs, forums, or unattributed AI claims.")
                    .font(Theme.serifBody(16))
                    .foregroundStyle(Theme.muted)
                    .lineSpacing(4)
                    .padding(.horizontal, Theme.margin)
                    .padding(.top, 4)
                    .padding(.bottom, 28)

                SectionLabel("Start with")
                    .padding(.horizontal, Theme.margin)
                    .padding(.bottom, 10)
                Rule()

                ForEach(vm.examplePrompts, id: \.self) { prompt in
                    Button {
                        vm.query = prompt
                        Task { await vm.runSearch(context: context) }
                    } label: {
                        Text(prompt)
                            .displayTitle(16, weight: .regular)
                            .foregroundStyle(Theme.ink)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, Theme.margin)
                            .padding(.vertical, 15)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(RowPressStyle())
                    Rule()
                }
            }
            .padding(.top, 8)
        }
    }
}

/// Quiet, centered progress state — no spinner chrome competing with the text.
struct LoadingView: View {
    let message: String

    var body: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.small)
            Text(message)
                .font(Theme.serifBody(15))
                .foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct RetryStateView: View {
    let message: String
    let retryable: Bool
    let onRetry: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            SectionLabel("Unavailable")
            Text(message)
                .font(Theme.serifBody(16))
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
            if retryable {
                Button("Try again", action: onRetry)
                    .buttonStyle(QuietButtonStyle())
                    .frame(maxWidth: 200)
                    .padding(.top, 4)
            }
        }
        .padding(.horizontal, 36)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
