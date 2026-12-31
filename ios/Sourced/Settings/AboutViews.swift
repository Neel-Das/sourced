import SwiftUI

/// The pages that explain Sourced. Every sentence here is a claim about what
/// the code does, and has to stay true:
/// `docs/privacy.md` says the same things at more length.

/// Where answers come from and how far to trust them.
struct MethodView: View {
    var body: some View {
        SettingsPage(title: "How Sourced works") {
            AboutSection("Where papers come from", [
                "Your phone turns your question into search terms, with no AI. It asks PubMed what your words mean, then looks them up in PubMed and OpenAlex, and in Semantic Scholar when they find very little.",
                "Semantic Scholar and PubMed also fill in missing abstracts. Unpaywall and Europe PMC help find copies that are free to read.",
                "Papers marked as retracted in PubMed or OpenAlex are left out. Preprints, which haven't been peer reviewed, can appear. They are labeled and ranked lower.",
            ])
            AboutSection("How papers are ranked", [
                "How much a paper is about your question counts most, 55%. Being its main topic beats having a finding on it, and a passing mention isn't enough. Study design counts for 25%, and citations per year and how recent it is for 10% each.",
                "Reviews that pool many studies, and randomized trials, score highest for design. Animal and lab studies score lowest.",
                "You see eight papers at most. Weak matches are dropped, so there may be fewer.",
            ])
            VStack(alignment: .leading, spacing: 16) {
                AboutHeading("What the tags mean")
                ForEach([Significance.significant, .notSignificant, .mixed, .notReported], id: \.self) { tag in
                    VStack(alignment: .leading, spacing: 4) {
                        Label(tag.label, systemImage: tag.symbolName)
                            .metaText(15, weight: .medium)
                            .foregroundStyle(Theme.significance(tag))
                        Text(tag.meaning)
                            .bodyText()
                            .foregroundStyle(Theme.ink)
                    }
                    .accessibilityElement(children: .combine)
                }
                Text("Significant does not mean large, or that it applies to you.")
                    .bodyText()
                    .foregroundStyle(Theme.ink)
            }
            AboutSection("AI can be wrong", [
                "The AI built into this device sums up papers from their abstracts, on devices that have it. The AI you connect writes the syntheses from abstracts. It writes paper breakdowns from the abstract, or from parts of the full text when a free copy can be read.",
                "Your phone checks what it wrote. A claim that doesn't point to one of the listed papers is dropped. Even so, AI can misread a paper or get a tag wrong. Open the paper before relying on it.",
            ])
            AboutSection("Not medical advice", [
                "Sourced helps you find and read research. It doesn't know you or your health. Talk to a doctor before making medical decisions.",
            ])
        }
    }
}

private extension Significance {
    var meaning: String {
        switch self {
        case .significant: return "The result met the study's own threshold for being unlikely to be chance."
        case .notSignificant: return "The study tested for an effect and didn't find a reliable one."
        case .mixed: return "Significant for some outcomes and not for others."
        case .notReported: return "The text AI read gives no test result to judge by."
        }
    }
}

/// What leaves the phone, who sees it, and what is kept.
struct PrivacyView: View {
    var body: some View {
        SettingsPage(title: "Privacy") {
            AboutSection("On this phone", [
                "Your history, tabs and saved research are stored on this phone. There is no Sourced account or server, and no ads or tracking.",
                "Saved research is left out of device backups. Your history and tabs may be included in them.",
            ])
            AboutSection("What you ask", [
                "This phone asks PubMed, OpenAlex and sometimes Semantic Scholar for papers, and looks up what it finds there and in Unpaywall. They see your internet address. PubMed, OpenAlex and Semantic Scholar also see the search terms, which can include your question as you typed it.",
                "Avoid putting names or personal details in a question.",
            ])
            AboutSection("Latest papers", [
                "Opening this page asks PubMed for new papers directly from this phone. PubMed sees your internet address, the topic you pick and any words you type there.",
                "The last list loaded for each topic is kept on this phone, without what you typed. Clear saved research deletes it.",
            ])
            AboutSection("The AI in this device", [
                "On devices with Apple Intelligence, Apple's own AI sums up papers without sending anything. It reads the first few results before you open them. If you connect an AI, that one is used instead.",
            ])
            AboutSection("If you connect your AI", [
                "Nothing goes to an AI company unless you connect one and then agree to what it is sent. After that, when you ask for a synthesis, your question and the papers' text go from this phone to that company, under its terms.",
                "Some companies use what you send on a free plan to improve their products, and people there may read it. Google says it does this on Gemini's free plan.",
                "Disconnecting an AI takes your permission back.",
                "Opening a paper sends that paper's text to the same company, for its breakdown. To read its full text, this phone may contact Europe PMC, Unpaywall and the site that hosts a free copy.",
                "Your sign-in or key stays on this phone, in the Keychain, and goes only to that company.",
                "After you disconnect ChatGPT, your email address is remembered so you can sign in again. Continue with ChatGPT has a choice to forget it.",
            ])
            AboutSection("If you use a college library", [
                "Your choice of library stays on this phone. Reading a paper through it opens your library's own page, where you sign in. Sourced never sees your password.",
                "Your library, and the publisher, can see which papers you open that way.",
            ])
            AboutSection("Links", [
                "Opening a paper or a suggested site takes you to someone else's website, with its own privacy rules.",
            ])
        }
    }
}

/// The papers shipped with the app, whose licences ask for credit, and the
/// databases everything else comes from.
struct CreditsView: View {
    private static let papers: [Paper] = {
        var seen: Set<String> = []
        return (Library.shared.starter?.searches ?? []).flatMap(\.papers)
            .filter { seen.insert($0.id).inserted }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }()

    private static let databases = [
        ("PubMed", "https://pubmed.ncbi.nlm.nih.gov"),
        ("OpenAlex", "https://openalex.org"),
        ("Semantic Scholar", "https://www.semanticscholar.org"),
        ("Europe PMC", "https://europepmc.org"),
        ("Unpaywall", "https://unpaywall.org"),
    ]

    var body: some View {
        SettingsPage(title: "Credits") {
            VStack(alignment: .leading, spacing: 4) {
                AboutHeading("Research databases")
                ForEach(Self.databases, id: \.0) { name, address in
                    if let url = URL(string: address) {
                        Link(destination: url) {
                            Text(name)
                                .metaText(17)
                                .foregroundStyle(Theme.link)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(RowPressStyle())
                        .accessibilityIdentifier("credits.\(name)")
                    }
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                AboutHeading("College libraries")
                Text("From the Library Proxy URL Database by Tom Wambold and contributors, shared under CC BY-SA 4.0. Shortened to the libraries that answered in December 2026, with some links changed to https.")
                    .bodyText()
                    .foregroundStyle(Theme.muted)
                if let url = URL(string: "https://libproxy-db.org") {
                    Link(destination: url) {
                        Text("Library Proxy URL Database")
                            .metaText(17)
                            .foregroundStyle(Theme.link)
                            .frame(minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(RowPressStyle())
                    .accessibilityIdentifier("credits.libraries")
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                AboutHeading("Papers that come with the app")
                Text("Their authors share these under Creative Commons licenses. Abstracts are as published. The syntheses and breakdowns were written by AI from these papers and are not the authors' words.")
                    .bodyText()
                    .foregroundStyle(Theme.muted)
                if let licences = URL(string: "https://creativecommons.org/share-your-work/cclicenses/") {
                    Link(destination: licences) {
                        Text("About the licenses")
                            .metaText(17)
                            .foregroundStyle(Theme.link)
                            .frame(minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(RowPressStyle())
                    .accessibilityIdentifier("credits.licenses")
                }
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Self.papers) { paper in
                        Rule()
                        credit(paper)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func credit(_ paper: Paper) -> some View {
        // By PubMed id, which is what each licence was checked against.
        if let url = paper.pmid.flatMap({ URL(string: "https://pubmed.ncbi.nlm.nih.gov/\($0)/") }) {
            Link(destination: url) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(paper.title)
                        .metaText(16)
                        .foregroundStyle(Theme.link)
                    Text([paper.authorsShort, paper.journalYear, paper.license ?? ""]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                        .metaText()
                        .foregroundStyle(Theme.muted)
                }
                .multilineTextAlignment(.leading)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            .accessibilityIdentifier("credits.\(paper.id)")
        }
    }
}

// MARK: Shared pieces

private struct AboutHeading: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .metaText(20, weight: .semibold)
            .foregroundStyle(Theme.ink)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct AboutSection: View {
    let title: String
    let paragraphs: [String]

    init(_ title: String, _ paragraphs: [String]) {
        self.title = title
        self.paragraphs = paragraphs
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            AboutHeading(title)
            ForEach(paragraphs, id: \.self) { Text($0).bodyText().foregroundStyle(Theme.ink) }
        }
    }
}
