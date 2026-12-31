import SwiftUI

/// AI-synthesized summary with tappable inline citations. Triggered only from
/// the "Synthesize the evidence" button — never generated automatically.
///
/// Each claim is a sentence with its sources directly beneath, as
/// tappable pills naming the study.
struct SummaryView: View {
    let query: String
    let papers: [Paper]
    @StateObject private var vm = SummaryViewModel()
    @ObservedObject private var account: AIAccount = .shared
    @Environment(\.dismiss) private var dismiss
    @State private var selectedPaper: Paper?
    /// Kept so closing the page stops it: it may be spending the reader's plan.
    @State private var retry: Task<Void, Never>?
    /// The AI picked for this page after a failure, if any.
    @State private var choice: AIProvider?

    private var response: SummaryResponse? {
        if case .summary(let response) = vm.state { return response }
        return nil
    }

    var body: some View {
        ZStack {
            switch vm.state {
            case .idle, .loading, .summary:
                page
            case .needsAI:
                connect
            case .needsPermission(let recipient):
                AIPermissionView(recipient: recipient, onAllow: {
                    account.allow(recipient)
                    summarize(with: choice)
                }, onDecline: { dismiss() })
            case .insufficient(let message):
                RetryStateView(message: message, retryable: false) {}
            case .failed(let message, let retryable):
                if let failure = vm.aiFailure {
                    AIFailureView(failure: failure, onRetry: { summarize() },
                                  onSwitch: { summarize(with: $0) })
                } else {
                    RetryStateView(message: message, retryable: retryable) { summarize(with: choice) }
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
            if let response {
                ToolbarItem(placement: .primaryAction) {
                    ShareResultsButton(page: SharedPage(question: query, papers: papers, summary: response)) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .tint(Theme.ink)
                    .accessibilityIdentifier("summary.share")
                }
            }
        }
        .task { await vm.summarize(query: query, papers: papers) }
        .onDisappear { retry?.cancel() }
        .navigationDestination(item: $selectedPaper) { paper in
            PaperDetailView(paper: paper)
                .modifier(ReadingBar(paper: paper))
        }
    }

    private func summarize(with provider: AIProvider? = nil) {
        // A second tap as the page fades must not ask, or charge, twice.
        guard retry == nil else { return }
        choice = provider
        retry = Task {
            defer { retry = nil }
            await vm.summarize(query: query, papers: papers, with: provider)
        }
    }

    /// Whether an AI is ready, and the note about whose usage it is was read.
    private var canStart: Bool { account.provider != nil && !account.showsPlanNotice }

    private var connect: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                Headline(primary: "Connect your AI.",
                         secondary: "It reads these papers and writes the synthesis.")
                AIConnectView()
            }
            .padding(.horizontal, Theme.margin)
            .padding(.vertical, 16)
        }
        .onChange(of: canStart) { _, new in if new { summarize() } }
        .accessibilityIdentifier("summary.connect")
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Headline(primary: query.sentenceCased, secondary: status,
                         isWorking: response == nil)

                ZStack(alignment: .topLeading) {
                    if let response {
                        findings(response).transition(.opacity)
                    } else {
                        writing.transition(.opacity)
                    }
                }
            }
            .padding(.horizontal, Theme.margin)
            .padding(.vertical, 16)
        }
        .scrollDisabled(response == nil)
    }

    private var status: String {
        guard let response else {
            return "Reading \(papers.count) paper\(papers.count == 1 ? "" : "s")"
        }
        // Papers a claim rests on, not every paper that was read.
        let count = Set(response.claims.flatMap(\.citationIndexes)).count
        return "What \(count) paper\(count == 1 ? " says" : "s say")"
    }

    private var writing: some View {
        CapsuleMark(mode: .working, size: 64)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 120)
            .modifier(DelayedAppear())
    }

    private func findings(_ response: SummaryResponse) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if response.conflictsNoted {
                Text("Findings conflict across these studies. Both sides are attributed below.")
                    .bodyText(15)
                    .foregroundStyle(Theme.muted)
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
                        Text(caveat)
                            .bodyText(15)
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
            if let credit = response.credit {
                Text(credit)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
                    .accessibilityIdentifier("summary.writer")
            }
        }
    }
}

struct ClaimRow: View {
    let claim: SummaryClaim
    let citedPapers: [Paper]
    let onTapCitation: (Paper) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SignificanceTag(significance: claim.significance)

            Text(claim.text)
                .bodyText()
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)

            // Reference marks, wrapping like a citation line.
            FlowRow(spacing: 6) {
                ForEach(claim.citationIndexes, id: \.self) { index in
                    if let paper = paper(for: index) {
                        Button {
                            onTapCitation(paper)
                        } label: {
                            Text(source(paper))
                                .metaText(12, weight: .medium)
                                .foregroundStyle(Theme.ink)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Theme.tile, in: Capsule())
                                // Small to look at, full size to touch.
                                .padding(.vertical, 9)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(ChromePressStyle())
                        .padding(.vertical, -9)
                        .accessibilityLabel("Source: \(source(paper))")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// "Smith et al. 2021": the year tells apart papers by the same author.
    private func source(_ paper: Paper) -> String {
        [paper.authorsShort, paper.year.map(String.init)].compactMap { $0 }.joined(separator: " ")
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
struct SignificanceTag: View {
    let significance: Significance

    private var isNull: Bool { significance == .notSignificant }
    private var tint: Color { Theme.significance(significance) }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: significance.symbolName)
                .font(.system(size: 10, weight: .semibold))
            Text(significance.label)
                .metaText(12, weight: .medium)
                // "Not statistically significant" is long, and at the largest
                // accessibility sizes it would otherwise truncate — losing the
                // "Not" and inverting the meaning. Shrink rather than clip.
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .foregroundStyle(isNull ? Theme.paper : tint)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background {
            Capsule()
                .fill(isNull ? tint : tint.opacity(0.12))
                // Unseen on a page; keeps the colour true over the sky.
                .background(Theme.paper, in: Capsule())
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
