import SwiftUI

/// A single paper, set as a title page: title, metadata block, then the
/// paper itself in layers the reader opens as needed.
///
/// The layers run from most digested to most raw — what it found, how it was
/// run, the abstract verbatim, then why it ranked where it did. Verdict opens
/// by default because it is the thing the reader came for; the rest stay
/// collapsed so the page reads as a title page rather than a wall of prose.
struct PaperDetailView: View {
    let paper: Paper

    @StateObject private var explainer = ExplanationViewModel()
    /// Kept so leaving the page stops it: it may be spending the reader's plan.
    @State private var retrying: Task<Void, Never>?
    /// The AI picked for this page after a failure, if any.
    @State private var choice: AIProvider?
    @State private var showVerdict = true
    @State private var showDesign = false
    @State private var showAbstract = false
    @State private var showScoring = false
    @State private var connects = false
    /// The company whose permission page is open.
    @State private var asking: AIRecipient?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(paper.title)
                    .titleText()
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 12)

                Text(paper.authorsShort + " · " + paper.journalYear)
                    .metaText(15)
                    .fixedSize(horizontal: false, vertical: true)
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
                LibraryButton(paper: paper)
                    .padding(.top, 8)
                    .padding(.bottom, -10)
                Rule().padding(.vertical, 20)

                CollapsibleSection(title: "Verdict",
                                   trailingNote: explainerNote,
                                   isExpanded: $showVerdict) {
                    explanationBody(\.verdict, kind: .verdict)
                }

                if !needsAI {
                    Rule().padding(.vertical, 20)

                    CollapsibleSection(title: "Experimental design",
                                       trailingNote: explainerNote,
                                       isExpanded: $showDesign) {
                        explanationBody(\.design, kind: .design)
                    }
                }

                if let abstract = paper.abstract {
                    Rule().padding(.vertical, 20)
                    CollapsibleSection(title: "Abstract", isExpanded: $showAbstract) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(abstract)
                                .bodyText()
                                .foregroundStyle(Theme.ink)
                                .fixedSize(horizontal: false, vertical: true)
                            if let license = paper.license {
                                Text("© \(paper.authorsShort) Shared under \(license).")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.faint)
                            }
                        }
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
        .statusBarBacking(Theme.paper)
        .background(Theme.paper.ignoresSafeArea())
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await explainer.load(paper: paper)
            // Nothing digested to read, so open the next best thing.
            switch explainer.state {
            case .failed, .needsAI, .needsPermission: withAnimation(reduceMotion ? nil : Motion.disclosure) { showAbstract = true }
            default: break
            }
        }
        .sheet(isPresented: $connects) { AIConnectSheet { retry() } }
        .sheet(item: $asking) { recipient in
            AIPermissionView(recipient: recipient, onAllow: {
                AIAccount.shared.allow(recipient)
                asking = nil
                retry(with: choice)
            }, onDecline: { asking = nil })
            .padding(.top, 16)
            .background(Theme.paper)
            .presentationCornerRadius(30)
        }
        .onDisappear { retrying?.cancel() }
    }

    private var needsAIText: String {
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        let rest = "onnect your ChatGPT plan or your own API key to have this paper's finding and method put in plain words."
        switch OnDeviceReader.shared.status {
        case .turnedOff:
            return "Turn on Apple Intelligence in the Settings app and this \(device) can put papers in plain words, free and in private. Or c" + rest
        case .preparing:
            return "This \(device) is still getting its own AI ready. It will put papers in plain words once it has. Until then, you can c" + rest
        case .ready, .unsupported: return "C" + rest
        }
    }

    private var needsAI: Bool {
        switch explainer.state {
        case .needsAI, .needsPermission: return true
        default: return false
        }
    }

    private func retry(with provider: AIProvider? = nil) {
        guard retrying == nil else { return }
        choice = provider
        retrying = Task {
            defer { retrying = nil }
            await explainer.retry(paper: paper, with: provider)
        }
    }

    /// Short status beside the chevron on both model-written sections, so a
    /// collapsed section says whether opening it will show anything yet.
    private var explainerNote: String? {
        switch explainer.state {
        case .idle, .loading, .needsAI, .needsPermission: return nil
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
            PlaceholderLines(widths: [1, 0.94, 0.6])
                .padding(.vertical, 4)
                .shimmering()
                .accessibilityElement()
                .accessibilityLabel("Reading the paper")
        case .needsAI:
            VStack(alignment: .leading, spacing: 14) {
                SectionProse(text: "", fallback: needsAIText)
                Button("Connect an AI") { connects = true }
                    .buttonStyle(GlassPillStyle())
                    .accessibilityIdentifier("explain.connect")
            }
        case .needsPermission(let recipient):
            VStack(alignment: .leading, spacing: 14) {
                SectionProse(text: "", fallback: "\(recipient.name) can put this paper's finding and method in plain words. "
                             + "First, see what that sends to \(recipient.owner).")
                Button("See what's sent") { asking = recipient }
                    .buttonStyle(GlassPillStyle())
                    .accessibilityIdentifier("explain.permission")
            }
        case .unavailable:
            SectionProse(text: "", fallback:
                "This record arrived without an abstract and has no open-access "
                + "full text, so there is nothing to restate. Open the "
                + "paper below to read the study itself.")
        case .failed(let message):
            VStack(alignment: .leading, spacing: 14) {
                SectionProse(text: "", fallback: message)
                // Once is enough: both sections come from the same request.
                if kind == .verdict {
                    if let failure = explainer.aiFailure {
                        AIFailureActions(failure: failure, onRetry: { retry() },
                                         onSwitch: { retry(with: $0) })
                    } else if explainer.deviceFailed {
                        // Asking the same AI again gives the same answer.
                        Button("Connect an AI") { connects = true }
                            .buttonStyle(GlassPillStyle())
                            .accessibilityIdentifier("explain.connect")
                    } else {
                        Button("Try again") { retry(with: choice) }
                            .buttonStyle(GlassPillStyle())
                            .accessibilityIdentifier("explain.retry")
                    }
                }
            }
        case .loaded(let explanation):
            let body = explanation[keyPath: field]
            if kind == .design, explainer.isWritingDesign {
                PlaceholderLines(widths: [1, 0.7])
                    .padding(.vertical, 4)
                    .shimmering()
                    .accessibilityElement()
                    .accessibilityLabel("Reading how it was done")
            } else {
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
                        .bodyText(15)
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

    private var scoringSection: some View {
        CollapsibleSection(title: "Why this ranks here", isExpanded: $showScoring) {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(paper.rankingExplanations, id: \.self) { line in
                    Text(line.sentenceCased)
                        .bodyText(15)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(spacing: 8) {
                    ForEach(scoreRows, id: \.0) { name, value in
                        ScoreBar(label: name, value: value)
                    }
                }
                .padding(.top, 4)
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

/// How the paper did on one criterion, as a length and a colour.
private struct ScoreBar: View {
    let label: String
    let value: Double

    var body: some View {
        HStack(spacing: 10) {
            Text(label)
                .metaText(15)
                .foregroundStyle(Theme.muted)
            Spacer(minLength: 8)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Theme.tile)
                        .frame(height: 5)
                    Capsule()
                        .fill(Theme.score(value))
                        .frame(width: geo.size.width * min(max(value, 0), 1), height: 5)
                }
                .frame(height: geo.size.height, alignment: .center)
            }
            .frame(width: 110, height: 12)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value.formatted(.percent.precision(.fractionLength(0))))
    }
}
