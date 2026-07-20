import SwiftUI

/// AI-synthesized summary with tappable inline citations. Triggered only from
/// the "Summarize findings" button — never generated automatically.
struct SummaryView: View {
    let query: String
    let papers: [Paper]
    @StateObject private var vm = SummaryViewModel()
    @Environment(\.dismiss) private var dismiss
    @State private var selectedPaper: Paper?

    var body: some View {
        Group {
            switch vm.state {
            case .idle, .loading:
                ProgressView("Synthesizing peer-reviewed evidence…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .summary(let response):
                summaryContent(response)
            case .insufficient(let message):
                ContentUnavailableView("Not enough evidence", systemImage: "questionmark.circle",
                                       description: Text(message))
            case .failed(let message, let retryable):
                RetryStateView(message: message, retryable: retryable) {
                    Task { await vm.summarize(query: query, papers: papers) }
                }
            }
        }
        .navigationTitle("Summary")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Done") { dismiss() }
            }
        }
        .task { await vm.summarize(query: query, papers: papers) }
        .navigationDestination(item: $selectedPaper) { paper in
            PaperDetailView(paper: paper)
        }
    }

    private func summaryContent(_ response: SummaryResponse) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(query)
                    .font(.headline)

                if response.conflictsNoted {
                    Label("Findings conflict across studies — see the attributed claims below.",
                          systemImage: "arrow.triangle.branch")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .padding(10)
                        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                }

                ForEach(response.claims) { claim in
                    ClaimRow(claim: claim, citedPapers: response.citedPapers) { paper in
                        selectedPaper = paper
                    }
                }

                if !response.caveats.isEmpty {
                    Divider()
                    Text("Caveats").font(.headline)
                    ForEach(response.caveats, id: \.self) { caveat in
                        Label(caveat, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Text("Every claim above is attributed to specific studies. Sourced never reports a consensus that the papers don't support.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .padding(.top, 8)
            }
            .padding()
        }
    }
}

private struct ClaimRow: View {
    let claim: SummaryClaim
    let citedPapers: [Paper]
    let onTapCitation: (Paper) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(claim.text)
                .font(.callout)
            HStack(spacing: 6) {
                ForEach(claim.citationIndexes, id: \.self) { index in
                    if let paper = paper(for: index) {
                        Button {
                            onTapCitation(paper)
                        } label: {
                            Text("[\(index)] \(paper.authorsShort)")
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.blue.opacity(0.14), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 10))
    }

    /// Citation indexes are 1-based into the cited-papers list.
    private func paper(for index: Int) -> Paper? {
        let i = index - 1
        return citedPapers.indices.contains(i) ? citedPapers[i] : nil
    }
}
