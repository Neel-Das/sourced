import SwiftUI

/// The results page, from the moment a question is asked. The question is its
/// headline throughout; papers arrive into the places held for them.
struct ResultsList: View {
    let query: String
    /// Nil while the search is running.
    let response: SearchResponse?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Headline(primary: query.sentenceCased, secondary: status,
                         isWorking: response == nil)
                    .padding(.horizontal, Theme.margin)
                    .padding(.top, 20)
                    .padding(.bottom, 14)

                ZStack(alignment: .top) {
                    if let response {
                        papers(response).transition(.opacity)
                    } else {
                        placeholders.transition(.opacity)
                    }
                }
            }
            .padding(.bottom, 16)
        }
        .scrollDisabled(response == nil)
    }

    private var status: String {
        guard let count = response?.papers.count else { return "Searching the research" }
        return "\(count) peer-reviewed paper\(count == 1 ? "" : "s")"
    }

    private func papers(_ response: SearchResponse) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(response.papers.enumerated()), id: \.element.id) { index, paper in
                NavigationLink(value: paper) {
                    PaperRow(paper: paper, index: index + 1)
                }
                .buttonStyle(RowPressStyle())
                .accessibilityIdentifier("paper.\(index + 1)")
                .staggeredAppear(index)
            }
            if response.excludedRetractedCount > 0 {
                let count = response.excludedRetractedCount
                Text("\(count) retracted paper\(count == 1 ? "" : "s") left out")
                    .metaText()
                    .foregroundStyle(Theme.muted)
                    .padding(.horizontal, Theme.margin)
                    .padding(.top, 12)
            }
        }
    }

    /// Laid out like `PaperRow`, so the real rows land where these were.
    private var placeholders: some View {
        VStack(spacing: 0) {
            ForEach(0..<5, id: \.self) { index in
                HStack(alignment: .top, spacing: 14) {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Theme.tile)
                        .frame(width: 32, height: 32)
                    PlaceholderLines(widths: index.isMultiple(of: 2) ? [0.95, 0.7, 0.45]
                                                                     : [0.88, 0.8, 0.5])
                        .padding(.top, 4)
                }
                .padding(.horizontal, Theme.margin)
                .padding(.vertical, 13)
                .opacity(1 - Double(index) * 0.18)
            }
        }
        .shimmering()
        .modifier(DelayedAppear())
        .accessibilityHidden(true)
    }
}

/// One paper: a numbered tile tinted by research quality, the title, where it
/// was published, and what kind of study it is.
struct PaperRow: View {
    let paper: Paper
    let index: Int

    private var quality: Color { Theme.quality(paper.qualityTier) }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Text("\(index)")
                .font(.system(size: 14, weight: .semibold).monospacedDigit())
                .foregroundStyle(quality)
                .frame(width: 32, height: 32)
                .background(quality.opacity(0.14),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 5) {
                Text(paper.title)
                    .metaText(17, weight: .medium)
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                Text(paper.authorsShort + " · " + paper.journalYear)
                    .metaText()
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)

                HStack(spacing: 10) {
                    StudyTypeBadge(studyType: paper.studyType, isPreprint: paper.isPreprint,
                                   colorTier: paper.qualityTier)
                    if paper.openAccess {
                        Label("Free to read", systemImage: "lock.open")
                            .metaText(12)
                            .foregroundStyle(Theme.muted)
                    }
                }
                .padding(.top, 1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.margin)
        .padding(.vertical, 13)
        .contentShape(Rectangle())
    }
}

extension String {
    /// First letter raised, the rest left alone ("DHT" stays "DHT").
    var sentenceCased: String { prefix(1).uppercased() + dropFirst() }
}
