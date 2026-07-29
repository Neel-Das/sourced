import SwiftUI
import UIKit

/// The soft tick as each sheet turns past. Deliberately faint — this fires
/// several times a second for as long as the search runs, so anything with
/// real weight to it would become irritating fast.
private enum RiffleFeedback {
    private static let generator = UIImpactFeedbackGenerator(style: .soft)

    static func prepare() { generator.prepare() }

    static func tick() {
        generator.impactOccurred(intensity: 0.32)
        // Keeps the Taptic Engine warm so the next tick isn't late.
        generator.prepare()
    }
}

/// Loading state for a search: a riffle of paper sheets sweeping past, each
/// one surfacing the query's own keywords highlighted as it turns through
/// centre.
///
/// The sheets are deliberately abstract — ruled placeholder lines, never
/// invented titles, authors, or journals. In an app whose whole claim is that
/// nothing is fabricated, inventing plausible-looking citations would undercut
/// the product even as decoration. What *is* real is the highlighting: those
/// are the caller's own search terms.
struct SearchingView: View {
    let query: String
    var message: String = "Searching peer-reviewed research"

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// A full pass of the carousel — brisk, like thumbing a stack.
    private let cycle: Double = 3.2
    private let sheetCount = 5

    /// Seconds between one sheet reaching centre and the next. Drives haptics.
    private var beat: Double { cycle / Double(sheetCount) }

    private var keywords: [String] { SearchingView.keywords(from: query) }

    var body: some View {
        VStack(spacing: 30) {
            carousel
            caption
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(message)
    }

    // MARK: Carousel

    private var carousel: some View {
        GeometryReader { geo in
            // Kept well inside the bounds so outgoing sheets dissolve in open
            // space rather than being sliced by the screen edge. Tight, so the
            // stack reads as held close rather than spread across the screen.
            let travel = min(geo.size.width * 0.34, 132)

            ZStack {
                if reduceMotion {
                    // Same composition, held still: a small fanned stack.
                    ForEach(0..<3, id: \.self) { i in
                        PaperSheet(index: i, keywords: keywords, focus: i == 1 ? 1 : 0.25)
                            .rotationEffect(.degrees(Double(i - 1) * 4))
                            .offset(x: CGFloat(i - 1) * 26)
                            .opacity(i == 1 ? 1 : 0.5)
                            .zIndex(i == 1 ? 1 : 0)
                    }
                } else {
                    TimelineView(.animation) { context in
                        let t = context.date.timeIntervalSinceReferenceDate
                        ZStack {
                            ForEach(0..<sheetCount, id: \.self) { i in
                                let phase = wrap(t / cycle + Double(i) / Double(sheetCount))
                                PaperSheet(index: i,
                                           keywords: keywords,
                                           focus: focus(at: phase))
                                    .modifier(CarouselSlot(phase: phase, travel: travel))
                            }
                        }
                        // A sheet is dead centre whenever (t - cycle/2) lands on
                        // a multiple of `beat`, so flooring that quotient ticks
                        // over exactly on each crossing. onChange fires outside
                        // the view update, which mutating state here would not.
                        .onChange(of: Int(floor((t - cycle / 2) / beat))) { _, _ in
                            RiffleFeedback.tick()
                        }
                    }
                    .onAppear { RiffleFeedback.prepare() }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .frame(height: 330)
    }

    /// 0 at the edges, 1 dead centre — drives the highlight sweep.
    private func focus(at phase: Double) -> Double {
        let d = abs(phase - 0.5) * 2          // 0 centre → 1 edge
        return max(0, 1 - pow(d / 0.5, 2))    // only the middle half lights up
    }

    private func wrap(_ v: Double) -> Double {
        let r = v.truncatingRemainder(dividingBy: 1)
        return r < 0 ? r + 1 : r
    }

    // MARK: Caption

    private var caption: some View {
        VStack(spacing: 12) {
            Text(message)
                .font(Theme.serifBody(15))
                .foregroundStyle(Theme.muted)

            if !keywords.isEmpty {
                Text(keywords.prefix(4).joined(separator: " · ").uppercased())
                    .font(Theme.label)
                    .tracking(0.9)
                    .foregroundStyle(Theme.faint)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
        }
    }

    // MARK: Keywords

    /// Terms with no topical signal, mirroring the backend's own stop list so
    /// the pages highlight the same words the search actually ranks on.
    private static let stopwords: Set<String> = [
        "what", "the", "does", "for", "how", "much", "many", "best", "should",
        "are", "can", "will", "affect", "effect", "effects", "good", "bad",
        "any", "and", "with", "have", "has", "its", "there", "when", "why",
        "which", "from", "you", "your", "about", "into", "than", "that", "this",
    ]

    static func keywords(from query: String) -> [String] {
        query.lowercased()
            .split { !$0.isLetter && $0 != "-" }
            .map(String.init)
            .filter { $0.count > 2 && !stopwords.contains($0) }
    }
}

// MARK: - Carousel geometry

/// Places one sheet on the arc: sweeping right-to-left, turning as it goes,
/// largest and most opaque as it crosses centre.
private struct CarouselSlot: ViewModifier {
    /// 0 = entering from the right, 0.5 = centre, 1 = exiting left.
    let phase: Double
    let travel: CGFloat

    func body(content: Content) -> some View {
        let signed = 0.5 - phase                  // +0.5 right … −0.5 left
        let d = abs(signed) * 2                   // 0 centre → 1 edge

        content
            .scaleEffect(1 - 0.30 * d)
            // Deeper perspective reads as a closer camera — the sheets turn
            // away from you rather than sliding flat past.
            .rotation3DEffect(.degrees(signed * 64),
                              axis: (x: 0, y: 1, z: 0),
                              perspective: 0.78)
            // A shallow arc, so the stack reads as riffled rather than sliding.
            .offset(x: signed * 2 * travel, y: d * 12)
            // Falls away steeply: a sheet is essentially gone well before it
            // reaches the edge, which is what makes the loop seamless.
            .opacity(pow(max(0, 1 - d), 1.9))
            .zIndex(1 - d)
    }
}

// MARK: - A single sheet

private struct PaperSheet: View {
    let index: Int
    let keywords: [String]
    /// 0…1 — how close this sheet is to centre; sweeps the highlight in.
    let focus: Double

    private var rows: [SheetRow] { SheetRow.layout(page: index, keywords: keywords) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Title block: two heavier rules standing in for a paper title.
            RuleBar(widthFraction: 0.88, height: 7, tone: 0.45)
            RuleBar(widthFraction: 0.62, height: 7, tone: 0.45)
                .padding(.top, 7)

            Rectangle()
                .fill(Theme.rule)
                .frame(height: 0.5)
                .padding(.top, 15)
                .padding(.bottom, 15)

            VStack(alignment: .leading, spacing: 13) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    switch row {
                    case .rule(let w):
                        RuleBar(widthFraction: w, height: 5, tone: 0.22)
                    case .keyword(let word, let trailing):
                        HStack(spacing: 7) {
                            KeywordMark(word: word, focus: focus)
                            RuleBar(widthFraction: trailing, height: 5, tone: 0.22)
                        }
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(19)
        .frame(width: 234, height: 312, alignment: .topLeading)
        .background(Theme.sheet)
        .overlay(Rectangle().stroke(Theme.rule, lineWidth: Theme.hairline))
        // Just enough lift to separate overlapping sheets; no gradient.
        .shadow(color: .black.opacity(0.07), radius: 7, x: 0, y: 3)
    }
}

/// One line of placeholder body text.
private struct RuleBar: View {
    let widthFraction: CGFloat
    let height: CGFloat
    /// Opacity of the ink — title rules sit darker than body rules.
    let tone: Double

    var body: some View {
        GeometryReader { geo in
            RoundedRectangle(cornerRadius: height / 2)
                .fill(Theme.muted.opacity(tone))
                .frame(width: geo.size.width * widthFraction, height: height)
                .frame(maxHeight: .infinity, alignment: .center)
        }
        .frame(height: height)
    }
}

/// A real search term, highlighted by a wash that sweeps in from the left as
/// the sheet reaches centre — a marker pass over the page.
private struct KeywordMark: View {
    let word: String
    let focus: Double

    var body: some View {
        Text(word)
            .font(.system(size: 12, weight: .medium, design: .serif))
            .foregroundStyle(Theme.ink.opacity(0.35 + 0.65 * focus))
            .lineLimit(1)
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .background(alignment: .leading) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Theme.link.opacity(0.20))
                    .scaleEffect(x: focus, anchor: .leading)
            }
            .fixedSize()
    }
}

// MARK: - Deterministic page layout

private enum SheetRow {
    case rule(CGFloat)
    /// A highlighted term plus the width of the rule that follows it.
    case keyword(String, CGFloat)

    /// Layout is a pure function of the page index, so the 60 fps redraw never
    /// reshuffles a sheet mid-flight.
    static func layout(page: Int, keywords: [String]) -> [SheetRow] {
        var rng = SplitMix64(seed: UInt64(bitPattern: Int64(page &+ 1)) &* 0x9E37_79B9_7F4A_7C15)
        let rowCount = 10

        // Two highlighted rows per sheet, spaced apart down the page.
        var marked: Set<Int> = []
        if !keywords.isEmpty {
            marked.insert(1 + Int(rng.next() % 3))          // rows 1–3
            marked.insert(6 + Int(rng.next() % 3))          // rows 6–8
        }

        var wordCursor = page * 2
        return (0..<rowCount).map { i in
            if marked.contains(i), !keywords.isEmpty {
                let word = keywords[wordCursor % keywords.count]
                wordCursor += 1
                return .keyword(word, 0.18 + CGFloat(rng.unit()) * 0.28)
            }
            return .rule(0.48 + CGFloat(rng.unit()) * 0.47)
        }
    }
}

/// Tiny deterministic PRNG — reproducible sheet layouts without pulling in a
/// dependency or touching global random state.
private struct SplitMix64 {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func unit() -> Double {
        Double(next() >> 11) / Double(1 << 53)
    }
}
