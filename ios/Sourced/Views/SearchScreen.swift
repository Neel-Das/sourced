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
                    ProgressView("Searching peer-reviewed research…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
            .navigationTitle("Sourced")
            .searchable(text: $vm.query, prompt: "optimal protein intake for muscle growth")
            .onSubmit(of: .search) {
                Task { await vm.runSearch(context: context) }
            }
        }
    }

    private var idleView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Ask a health, exercise, or nutrition question. Sourced returns only peer-reviewed research — never blogs, forums, or AI guesses.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                Text("Try one of these")
                    .font(.headline)
                ForEach(vm.examplePrompts, id: \.self) { prompt in
                    Button {
                        vm.query = prompt
                        Task { await vm.runSearch(context: context) }
                    } label: {
                        HStack {
                            Image(systemName: "magnifyingglass")
                            Text(prompt)
                            Spacer()
                        }
                        .padding()
                        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding()
        }
    }
}

struct RetryStateView: View {
    let message: String
    let retryable: Bool
    let onRetry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Something went wrong", systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
        } actions: {
            if retryable {
                Button("Retry", action: onRetry).buttonStyle(.borderedProminent)
            }
        }
    }
}
