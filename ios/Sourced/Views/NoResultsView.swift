import SwiftUI

/// The mandatory no-results state. Never silently falls back to lower-quality
/// sources — it explicitly labels the signposts as NOT peer-reviewed results.
struct NoResultsView: View {
    let response: SearchResponse
    let onBroaden: (String) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Headline(primary: "No strong research found.",
                         secondary: "Nothing peer-reviewed answers this one directly.")
                    .padding(.top, 20)
                    .padding(.bottom, 22)

                if let broadened = response.broadenedQuery, !broadened.isEmpty {
                    Button { onBroaden(broadened) } label: {
                        Label("Try “\(broadened)”", systemImage: "arrow.up.left.and.arrow.down.right")
                            .multilineTextAlignment(.leading)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(PillButtonStyle())
                    .accessibilityLabel("Broaden to \(broadened)")
                    .accessibilityIdentifier("broaden")
                    .padding(.bottom, 34)
                }

                if !response.suggestions.isEmpty {
                    Text("Not peer-reviewed")
                        .metaText(15, weight: .semibold)
                        .foregroundStyle(Theme.ink)
                    Text("Trusted places to look instead. These are not research results.")
                        .metaText()
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                        .padding(.bottom, 10)

                    ForEach(response.suggestions) { suggestion in
                        if let url = URL(string: suggestion.url) {
                            Link(destination: url) {
                                HStack(spacing: 12) {
                                    IconTile(symbol: "globe")
                                    Text(suggestion.label)
                                        .metaText(16)
                                        .foregroundStyle(Theme.ink)
                                    Spacer(minLength: 0)
                                    Image(systemName: "arrow.up.right")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(Theme.faint)
                                }
                                .padding(.vertical, 9)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(RowPressStyle())
                        }
                    }
                }
            }
            .padding(.horizontal, Theme.margin)
            .padding(.bottom, 16)
        }
    }
}
