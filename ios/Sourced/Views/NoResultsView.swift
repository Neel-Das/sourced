import SwiftUI

/// The mandatory no-results state. Never silently falls back to lower-quality
/// sources — it explicitly labels the signposts as NOT peer-reviewed results.
struct NoResultsView: View {
    let response: SearchResponse
    let onBroaden: (String) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("No strong peer-reviewed research found")
                    .font(Theme.display(21))
                    .foregroundStyle(Theme.ink)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 10)

                Text(response.message ??
                     "We couldn't find peer-reviewed studies specific to this question.")
                    .font(Theme.serifBody(15))
                    .foregroundStyle(Theme.muted)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 20)

                if let broadened = response.broadenedQuery, !broadened.isEmpty {
                    Button {
                        onBroaden(broadened)
                    } label: {
                        Text("Broaden to “\(broadened)”")
                    }
                    .buttonStyle(QuietButtonStyle())
                    .padding(.bottom, 26)
                }

                if !response.suggestions.isEmpty {
                    SectionLabel("Not peer-reviewed")
                        .padding(.bottom, 6)
                    Text("Reputable guideline and review starting points — shown because there were no research results, not as results.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.faint)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 12)
                    Rule()

                    ForEach(response.suggestions) { suggestion in
                        if let url = URL(string: suggestion.url) {
                            Link(destination: url) {
                                HStack {
                                    Text(suggestion.label)
                                        .font(.system(size: 15))
                                        .foregroundStyle(Theme.link)
                                    Spacer()
                                    Image(systemName: "arrow.up.right")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Theme.faint)
                                }
                                .padding(.vertical, 14)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Rule()
                        }
                    }
                }
            }
            .padding(.horizontal, Theme.margin)
            .padding(.vertical, 16)
        }
        .background(Theme.paper)
    }
}
