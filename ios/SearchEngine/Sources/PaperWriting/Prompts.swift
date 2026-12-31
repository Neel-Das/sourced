import Foundation
import SearchModels

/// A question for a model, with the exact shape its answer must take.
public struct WritingPrompt: Equatable, Sendable {
    public let system: String
    public let user: String
    /// The answer's JSON schema. Text, because models fill fields in schema
    /// order and Swift's JSON types would shuffle it.
    public let schema: String
    public let maxTokens: Int
}

/// The most papers a synthesis is written from. The last ones rarely change
/// a five-claim answer, and each costs the reader's plan or key.
public let mostPapersRead = 8

/// Asks for a synthesis. Citations in the answer count from 1 in this order,
/// and only the first `mostPapersRead` papers are in it.
public func synthesisPrompt(question: String, papers: [PaperRecord]) -> WritingPrompt {
    let listed = papers.prefix(mostPapersRead).enumerated().map { index, paper in
        let authors = paper.authors.first.map { "\($0) et al." } ?? "Unknown authors"
        let year = paper.year.flatMap { $0 == 0 ? nil : String($0) } ?? "n.d."
        return "[\(index + 1)] \(paper.title)\n"
            + "    \(authors) (\(year)), \(paper.journal.filled ?? "unknown venue"). Design: \(paper.studyType.rawValue)."
            + (paper.isPreprint ? " PREPRINT — not peer-reviewed." : "")
            + "\n    Abstract: \(trimmedAbstract(paper.abstract))"
            + (paper.tldr.filled.map { "\n    TLDR: \($0)" } ?? "")
    }
    return WritingPrompt(system: synthesisRules, user: "Question: \(question)\n\nPapers:\n\n" + listed.joined(separator: "\n\n"),
                         schema: synthesisSchema, maxTokens: 1536)
}

/// Asks for one paper in plain words, from its full text when there is one.
/// Nil when there is nothing to read: a made-up method section for a paper
/// nobody could read is the very thing this app exists to avoid.
public func breakdownPrompt(for paper: PaperRecord, fullText: String?) -> WritingPrompt? {
    let hasAbstract = paper.abstract.filled != nil
    let source: String
    if let fullText = fullText.filled {
        // The abstract goes along: it often has the cleanest sentence on the result.
        source = (hasAbstract ? "Abstract:\n\(trimmedAbstract(paper.abstract))\n\n" : "")
            + "Full text (selected sections):\n\(fullText)"
    } else {
        guard hasAbstract, paper.abstract?.contains(where: { !$0.isWhitespace }) == true else { return nil }
        source = "Abstract:\n\(trimmedAbstract(paper.abstract))"
    }
    return WritingPrompt(system: breakdownRules, user: "Title: \(paper.title)\n"
        + "Design (classifier's guess, may be wrong): \(paper.studyType.rawValue)\n\n\(source)",
                         schema: breakdownSchema, maxTokens: 1100)
}

/// Bounds an abstract's length, cutting from the background.
///
/// The limit has to clear an ordinary structured abstract. Cut one short and
/// the figures go missing, and a model writes around the hole: with a limit of
/// 1,000 it made up effect sizes. In a longer one the opening says what was
/// studied and the back half has the results, so the cut falls between.
func trimmedAbstract(_ text: String?, limit: Int = 2600) -> String {
    guard let text = text.filled else { return "(no abstract available)" }
    let letters = Array(text.unicodeScalars)
    guard letters.count > limit else { return text }
    let head = limit / 4
    func string(_ part: ArraySlice<Unicode.Scalar>) -> String { String(String.UnicodeScalarView(part)) }
    var start = letters[..<head], end = letters[(letters.count - (limit - head))...]
    while start.last?.properties.isWhitespace == true { start.removeLast() }
    while end.first?.properties.isWhitespace == true { end.removeFirst() }
    return "\(string(start)) […] \(string(end))"
}

extension String? {
    /// Nil when there is nothing in it, since databases send both.
    var filled: String? { self?.isEmpty == false ? self : nil }
}

/// What a synthesis may and may not say.
private let synthesisRules = """
    You synthesize peer-reviewed research abstracts into an evidence summary for a health/fitness \
    question. Hard rules:
    1. EVERY claim must cite at least one of the provided papers by its 1-based index. Never state a\
     finding without a citation.
    2. Attribute findings to specific studies — never claim 'consensus'.
    3. If findings conflict across papers, state the conflict explicitly as its own claim citing \
    both sides; never average into false agreement.
    4. Only use what is in the provided abstracts. No outside knowledge, no extrapolation beyond \
    what the studies measured.
    5. Set each claim's `significance` from what the abstract actually reports. This is the most \
    important field, and all four values are in active use — pick the one that is true, not the \
    cautious one:
       - 'significant': the abstract reports a result that met its own threshold — a p-value below \
    it, a confidence interval excluding the null, or wording like 'significantly greater'. Mark \
    these. A verified effect is a finding, and leaving it unmarked hides it.
       - 'not_significant': the abstract reports a test that did NOT meet the threshold. This holds \
    EVEN IF the wording is hopeful — 'may', 'could', 'suggests', 'trend toward', 'potential' over a \
    null result is 'not_significant', never 'significant'.
       - 'mixed': significant on some outcomes but not others.
       - 'not_reported': the abstract gives no test result to judge by. This is also the right \
    answer when you are unsure. Do NOT fall back to 'not_significant', which asserts the study \
    looked and found nothing — a claim the abstract did not make, and as much a misreading as \
    calling a null result an effect.
    6. State the statistical result inside the claim text when the abstract gives one — e.g. 'no \
    significant difference (p=0.34)' or 'significant reduction (p<0.01)'. Do not describe a \
    non-significant result as if it were an effect.
    7. Note limitations (small samples, animal models, short duration) in caveats.
    8. Always produce at least one claim if any paper is relevant to the question. Only set \
    sufficient_evidence false when NO provided paper addresses the question at all.
    9. The reader never sees paper numbers. In claim and caveat text, name a study by its design or \
    population, never as "(1)" or "study 2".
    10. Be brief. At most 5 claims, one sentence each, and at most 3 caveats. Do not restate the \
    question or pad with background.
    """

/// What a breakdown may and may not say.
private let breakdownRules = """
    You restate one research paper for a curious non-specialist. You are given its full text when an\
     open-access copy exists, and its abstract otherwise. Rules:
    1. Use ONLY what the provided text says. No outside knowledge, no inference about methods that \
    aren't described, no filling gaps with what such a study usually does.
    2. Read for the finding before concluding there isn't one. Papers state results in many places —\
     a conclusion, a results passage, a single sentence late in a discussion. An abstract that opens\
     with background often still states its outcome in the last sentence. Look through the whole \
    text you were given.
    3. verdict: what was found, 1-2 sentences. Carry the statistical result with it — if the effect \
    was not significant, say so plainly rather than repeating hedged phrasing like 'may improve'.
    4. Leave verdict empty ONLY if the paper genuinely reports no result of its own — a narrative \
    review, an editorial, a protocol, a commentary, or a record whose text was never supplied. Do \
    not leave it empty because the finding was hard to locate or is hedged. A null result IS a \
    finding: report it.
    5. purpose: always fill this in, whether or not there is a verdict — the question the paper \
    asked or the ground it covers, in one plain sentence. For a paper with no finding this is what \
    the reader gets instead, so it has to say what the paper is actually for, not that it lacks \
    results.
    6. design: concrete and specific — group sizes, doses, duration, the comparison (placebo / \
    control / crossover), and the outcome measured, whenever the text gives them. Say 'N \
    participants' style numbers if present. Plain words, no jargon: 'randomly split into two groups'\
     beats 'parallel-arm randomised allocation'. For a review, say what it reviewed and how it \
    selected the studies. Empty only if the text never says.
    7. No preamble. Do not start with 'This study' every time; vary and be direct.
    """

private let synthesisSchema = #"""
    {
      "type": "object",
      "properties": {
        "sufficient_evidence": {
          "type": "boolean",
          "description": "False if the provided papers cannot support a meaningful evidence summary for the question"
        },
        "claims": {
          "type": "array",
          "items": {
            "type": "object",
            "properties": {
              "text": {
                "type": "string"
              },
              "citation_indexes": {
                "type": "array",
                "items": {
                  "type": "integer"
                },
                "description": "1-based indexes of the papers supporting this claim"
              },
              "significance": {
                "type": "string",
                "enum": [
                  "significant",
                  "not_significant",
                  "mixed",
                  "not_reported"
                ],
                "description": "Statistical standing of THIS finding in the cited study. 'significant' = reached the study's own threshold (e.g. p<0.05, CI excludes null). 'not_significant' = explicitly did not (n.s., p>0.05, CI crosses null, 'no significant difference', 'may' with a null result). 'mixed' = significant for some outcomes only. 'not_reported' = the abstract gives no test result to judge by."
              }
            },
            "required": [
              "text",
              "citation_indexes",
              "significance"
            ],
            "additionalProperties": false
          }
        },
        "conflicts_noted": {
          "type": "boolean",
          "description": "True if findings conflict across the papers"
        },
        "caveats": {
          "type": "array",
          "items": {
            "type": "string"
          }
        }
      },
      "required": [
        "sufficient_evidence",
        "claims",
        "conflicts_noted",
        "caveats"
      ],
      "additionalProperties": false
    }
    """#

private let breakdownSchema = #"""
    {
      "type": "object",
      "properties": {
        "verdict": {
          "type": "string",
          "description": "What this study actually found, in 1-2 plain sentences a non-researcher understands. Empty string if the abstract does not state a finding."
        },
        "design": {
          "type": "string",
          "description": "How the study was run, in plain language: who or what was studied, how many, what was given, for how long, what was compared against, what was measured. Empty string if the source does not describe the method."
        },
        "purpose": {
          "type": "string",
          "description": "What this paper set out to do — the question it asked or the ground it covers. Always fill this in. It is what the reader sees when the paper reports no finding of its own."
        }
      },
      "required": [
        "verdict",
        "design",
        "purpose"
      ],
      "additionalProperties": false
    }
    """#
