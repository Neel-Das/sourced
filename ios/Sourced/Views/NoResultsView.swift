import SwiftUI

/// The mandatory no-results state. Never silently falls back to lower-quality
/// sources — it explicitly labels the signposts as NOT peer-reviewed results.
struct NoResultsView: View {
    let response: SearchResponse
    let onBroaden: (String) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Label("No strong peer-reviewed research found",
                      systemImage: "text.magnifyingglass")
                    .font(.title3.weight(.semibold))

                Text(response.message ??
                     "We couldn't find peer-reviewed studies specific to this question.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                if let broadened = response.broadenedQuery, !broadened.isEmpty {
                    Button {
                        onBroaden(broadened)
                    } label: {
                        Label("Broaden search to “\(broadened)”", systemImage: "arrow.up.left.and.arrow.down.right")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }

                if !response.suggestions.isEmpty {
                    Text("Alternative sources")
                        .font(.headline)
                    Text("These are NOT peer-reviewed search results — they are reputable guideline and review starting points.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    ForEach(response.suggestions) { suggestion in
                        if let url = URL(string: suggestion.url) {
                            Link(destination: url) {
                                HStack {
                                    Image(systemName: "arrow.up.right.square")
                                    Text(suggestion.label)
                                    Spacer()
                                }
                                .padding()
                                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding()
        }
    }
}
