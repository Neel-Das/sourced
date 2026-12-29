import SwiftUI

/// AI-synthesized summary with tappable inline citations. Triggered only from
/// the "Synthesize the evidence" button — never generated automatically.
///
/// Each claim is running serif prose with its sources directly beneath, as
/// tappable pills numbered the way the results page numbers them.
struct SummaryView: View {
    let query: String
    let papers: [Paper]
    @StateObject private var vm = SummaryViewModel()
    @Environment(\.dismiss) private var dismiss
    @State private var selectedPaper: Paper?

    var body: some View {
        ZStack {
            switch vm.state {
            case .idle, .loading:
                VStack(spacing: 26) {
                    GooeyLoader()
                    Text("Reading \(papers.count) papers")
                        .metaText(15)
                        .foregroundStyle(Theme.muted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .summary(let response):
                summaryContent(response)
            case .insufficient(let message):
                RetryStateView(message: message, retryable: false) {}
            case .failed(let message, let retryable):
                RetryStateView(message: message, retryable: retryable) {
                    Task { await vm.summarize(query: query, papers: papers) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(Motion.state, value: vm.state)
        .background(Theme.paper)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                CloseButton { dismiss() }
            }
        }
        .task { await vm.summarize(query: query, papers: papers) }
        .navigationDestination(item: $selectedPaper) { paper in
            PaperDetailView(paper: paper)
        }
    }

    private func summaryContent(_ response: SummaryResponse) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Headline(primary: query.sentenceCased,
                         secondary: "What \(response.citedPapers.count) papers say.", breaks: true)
                    .padding(.bottom, 20)

                if response.conflictsNoted {
                    Text("Findings conflict across these studies. Both sides are attributed below.")
                        .serifText(14)
                        .foregroundStyle(Theme.muted)
                        .italic()
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 12)
                        .overlay(alignment: .leading) {
                            Rectangle()
                                .fill(Theme.rule)
                                .frame(width: 2)
                        }
                        .padding(.bottom, 18)
                }

                VStack(alignment: .leading, spacing: 22) {
                    ForEach(response.claims) { claim in
                        ClaimRow(claim: claim, citedPapers: response.citedPapers) { paper in
                            selectedPaper = paper
                        }
                    }
                }

                if !response.caveats.isEmpty {
                    Rule().padding(.vertical, 22)
                    Text("Caveats")
                        .metaText(17, weight: .semibold)
                        .foregroundStyle(Theme.ink)
                        .padding(.bottom, 10)
                    VStack(alignment: .leading, spacing: 9) {
                        ForEach(response.caveats, id: \.self) { caveat in
                            Text("— " + caveat)
                                .serifText(14)
                                .foregroundStyle(Theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                Rule().padding(.vertical, 22)
                Text("Every claim above is attributed to specific studies. Sourced never reports a consensus the papers don't support.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, Theme.margin)
            .padding(.vertical, 16)
        }
    }
}

private struct ClaimRow: View {
    let claim: SummaryClaim
    let citedPapers: [Paper]
    let onTapCitation: (Paper) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SignificanceTag(significance: claim.significance)

            Text(claim.text)
                .serifText(16)
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)

            // Reference marks, wrapping like a citation line.
            FlowRow(spacing: 6) {
                ForEach(claim.citationIndexes, id: \.self) { index in
                    if let paper = paper(for: index) {
                        Button {
                            onTapCitation(paper)
                        } label: {
                            Text("\(index)  \(paper.authorsShort)")
                                .metaText(12, weight: .medium)
                                .foregroundStyle(Theme.ink)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Theme.tile, in: Capsule())
                        }
                        .buttonStyle(ChromePressStyle())
                        .accessibilityLabel("Source \(index), \(paper.authorsShort)")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Citation indexes are 1-based into the cited-papers list.
    private func paper(for index: Int) -> Paper? {
        let i = index - 1
        return citedPapers.indices.contains(i) ? citedPapers[i] : nil
    }
}

/// Says, on every claim, whether the underlying result actually reached
/// statistical significance.
///
/// Three signals carry the same distinction, deliberately: the word, the
/// colour (the app's green / amber / red reading), and the symbol's shape.
/// A reader skimming, a reader who can't separate red from green, and a
/// reader on a grayscale display all get it.
///
/// A non-significant result keeps the loudest treatment — a solid fill rather
/// than a tint — because it is the one a hurried reader is most likely to
/// misread as an effect.
private struct SignificanceTag: View {
    let significance: Significance

    private var isNull: Bool { significance == .notSignificant }
    private var tint: Color { Theme.significance(significance) }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: significance.symbolName)
                .font(.system(size: 10, weight: .semibold))
            Text(significance.label)
                .labelText()
                // "NOT STATISTICALLY SIGNIFICANT" is long, and at the largest
                // accessibility sizes it would otherwise truncate — losing the
                // "NOT" and inverting the meaning. Shrink rather than clip.
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .foregroundStyle(isNull ? Theme.paper : tint)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background {
            Capsule()
                .fill(isNull ? tint : tint.opacity(0.12))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(significance.accessibilityDescription)
    }
}

/// Minimal wrapping layout so citation marks flow onto multiple lines instead
/// of being clipped when a claim cites several papers.
struct FlowRow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += lineHeight + spacing
                lineHeight = 0
            }
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: maxWidth == .infinity ? x : maxWidth, height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize,
                       subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, lineHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += lineHeight + spacing
                lineHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}
