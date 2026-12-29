import SwiftUI

/// A single paper, set as a title page: serif title, metadata block, then the
/// paper itself in layers the reader opens as needed.
///
/// The layers run from most digested to most raw — what it found, how it was
/// run, the abstract verbatim, then why it ranked where it did. Verdict opens
/// by default because it is the thing the reader came for; the rest stay
/// collapsed so the page reads as a title page rather than a wall of prose.
struct PaperDetailView: View {
    let paper: Paper

    @StateObject private var explainer = ExplanationViewModel()
    @State private var showVerdict = true
    @State private var showDesign = false
    @State private var showAbstract = false
    @State private var showScoring = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let journal = paper.journal {
                    SectionLabel(journal)
                        .padding(.bottom, 10)
                }
                Text(paper.title)
                    .displayTitle(27, weight: .bold)
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 12)

                Text([paper.authorsShort, paper.year.map(String.init)]
                    .compactMap { $0 }.joined(separator: " · "))
                    .metaText(14)
                    .foregroundStyle(Theme.muted)
                    .padding(.bottom, 14)

                HStack(spacing: 14) {
                    StudyTypeBadge(studyType: paper.studyType, isPreprint: paper.isPreprint, colorTier: paper.qualityTier)
                    if let count = paper.citationCount {
                        Text("\(count) citation\(count == 1 ? "" : "s")")
                            .metaText(12)
                            .foregroundStyle(Theme.muted)
                    }
                }
                .padding(.bottom, 18)

                links

                Rule().padding(.vertical, 20)

                CollapsibleSection(title: "Verdict",
                                   trailingNote: explainerNote,
                                   isExpanded: $showVerdict) {
                    explanationBody(\.verdict, kind: .verdict)
                }

                Rule().padding(.vertical, 20)

                CollapsibleSection(title: "Experimental design",
                                   trailingNote: explainerNote,
                                   isExpanded: $showDesign) {
                    explanationBody(\.design, kind: .design)
                }

                if let abstract = paper.abstract {
                    Rule().padding(.vertical, 20)
                    CollapsibleSection(title: "Abstract", isExpanded: $showAbstract) {
                        Text(abstract)
                            .serifText(16)
                            .foregroundStyle(Theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Rule().padding(.vertical, 20)

                scoringSection
            }
            .padding(.horizontal, Theme.margin)
            .padding(.top, 24)
            .padding(.bottom, 20)
            // The prose is taller than its placeholder; ease the sections
            // below it down rather than letting them jump.
            .animation(reduceMotion ? nil : Motion.disclosure,
                       value: explainer.state.isSettled)
        }
        .modifier(ReaderPage())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .task { await explainer.load(paper: paper) }
    }

    /// Short status beside the chevron on both model-written sections, so a
    /// collapsed section says whether opening it will show anything yet.
    private var explainerNote: String? {
        switch explainer.state {
        case .idle, .loading: return "reading…"
        case .unavailable: return "no abstract"
        case .failed: return "unavailable"
        case .loaded: return nil
        }
    }

    private enum ExplanationKind { case verdict, design }

    /// Renders one field of the explanation, or the matching placeholder.
    ///
    /// The verdict has a second string to fall back on. A review, editorial or
    /// protocol reports no result of its own, and saying only "no clear
    /// finding" tells the reader nothing about a paper that may still be worth
    /// opening — so that case shows what the paper is actually for.
    @ViewBuilder
    private func explanationBody(_ field: KeyPath<PaperExplanation, String>,
                                 kind: ExplanationKind) -> some View {
        switch explainer.state {
        case .idle, .loading:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Reading the paper")
                    .serifText(14)
                    .foregroundStyle(Theme.faint)
            }
        case .unavailable:
            SectionProse(text: "", fallback:
                "This record arrived without an abstract and has no open-access "
                + "full text, so there is nothing to restate. Open the publisher "
                + "link above to read the study itself.")
        case .failed(let message):
            SectionProse(text: "", fallback: message)
        case .loaded(let explanation):
            let body = explanation[keyPath: field]
            VStack(alignment: .leading, spacing: 8) {
                if !body.isBlank {
                    SectionProse(text: body, fallback: "")
                    // Short enough to read as a provenance label rather than a
                    // sentence, since it sits under both model-written
                    // sections and a full line would repeat as noise.
                    Text(explanation.sourceNote)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.faint)
                } else if kind == .verdict, explanation.hasPurpose {
                    Text("This paper reports no finding of its own. What it covers:")
                        .serifText(14)
                        .foregroundStyle(Theme.faint)
                        .fixedSize(horizontal: false, vertical: true)
                    SectionProse(text: explanation.purpose, fallback: "")
                    Text(explanation.sourceNote)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.faint)
                } else {
                    SectionProse(text: "", fallback: emptyMessage(for: kind,
                                                                  explanation: explanation))
                }
            }
        }
    }

    private func emptyMessage(for kind: ExplanationKind,
                              explanation: PaperExplanation) -> String {
        let source = explanation.readFullText ? "full text" : "abstract"
        switch kind {
        case .verdict:
            return "This paper's \(source) doesn't state a finding."
        case .design:
            return "This paper's \(source) doesn't describe how the study was run."
        }
    }

    @ViewBuilder private var links: some View {
        VStack(alignment: .leading, spacing: 10) {
            if paper.openAccess, let oa = paper.openAccessURL, let url = URL(string: oa) {
                Link("Read full text — open access", destination: url)
                    .font(.system(size: 15, weight: .medium))
            } else if paper.openAccess {
                Text("Open access available")
                    .metaText()
                    .foregroundStyle(Theme.muted)
            }
            if let urlString = paper.url, let url = URL(string: urlString) {
                Link("View on publisher site", destination: url)
                    .font(.system(size: 15, weight: .medium))
            }
        }
    }

    private var scoringSection: some View {
        CollapsibleSection(title: "Why this ranks here", isExpanded: $showScoring) {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(paper.rankingExplanations, id: \.self) { line in
                    Text("— " + line)
                        .serifText(14)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(spacing: 8) {
                    ForEach(scoreRows, id: \.0) { name, value in
                        ScoreBar(label: name, value: value)
                    }
                }
                .padding(.top, 4)

                HStack {
                    Text("Overall")
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Text(String(format: "%.3f", paper.score))
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                }
                .foregroundStyle(Theme.ink)
            }
        }
    }

    private var scoreRows: [(String, Double)] {
        let order = ["study_type": "Study design", "citation_impact": "Citation impact",
                     "recency": "Recency", "retrieval_match": "Relevance match"]
        return order.compactMap { key, label in
            paper.scoreComponents[key].map { (label, $0) }
        }
        .sorted { $0.0 < $1.0 }
    }
}

/// A hairline meter — a ruled bar rather than a tinted progress view.
private struct ScoreBar: View {
    let label: String
    let value: Double

    var body: some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(Theme.muted)
            Spacer(minLength: 8)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(Theme.rule)
                        .frame(height: 3)
                    Rectangle()
                        .fill(Theme.score(value))
                        .frame(width: geo.size.width * min(max(value, 0), 1), height: 3)
                }
                .frame(height: geo.size.height, alignment: .center)
            }
            .frame(width: 88, height: 12)
            Text(String(format: "%.2f", value))
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(Theme.score(value))
        }
    }
}
