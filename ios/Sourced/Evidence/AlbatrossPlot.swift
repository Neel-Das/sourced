import EvidenceMap
import SwiftUI

/// Where each finding sits on the plot, worked out apart from the drawing.
///
/// Across is the strength of the evidence, as powers of ten of the p-value, on
/// the side of the result. Up is how many people took part, on a log scale.
struct AlbatrossLayout {
    struct Dot: Identifiable {
        let finding: TrialFinding
        let side: EvidenceSide
        /// False when there was no exact p-value to place it by.
        let isExact: Bool
        let center: CGPoint
        var id: String { finding.id }
    }

    /// p = 0.05, the usual line for a significant difference.
    static let line = -log10(0.05)
    /// The edge, p = 0.0001. Anything stronger sits on it.
    static let edge = 4.0
    static let dotSize: CGFloat = 10
    static let stripHeight: CGFloat = 36

    private(set) var dots: [Dot] = []
    /// Round numbers of people, with their heights.
    private(set) var rows: [(people: Int, y: CGFloat)] = []
    private let width: CGFloat
    private let height: CGFloat
    private let low: Double
    private let high: Double

    /// - Parameter sizes: of every trial found, so the scale is settled before
    ///   the first dot and nothing moves as more arrive.
    init(findings: [TrialFinding], topic: EvidenceTopic, sizes: [Int], width: CGFloat, height: CGFloat) {
        self.width = width
        self.height = height
        let sizes = sizes.filter { $0 > 0 }
        low = log10(Double(max(sizes.min() ?? 10, 1))) - 0.12
        high = max(log10(Double(max(sizes.max() ?? 1000, 1))) + 0.12, low + 0.6)

        let steps = [1, 3, 10, 30, 100, 300, 1000, 3000, 10_000, 30_000, 100_000, 1_000_000]
        for people in steps where (low...high).contains(log10(Double(people))) {
            rows.append((people, y(people)))
        }

        for finding in findings {
            let side = finding.side(topic)
            guard side != .unread else { continue }
            let people = finding.trial.participants.flatMap { $0 > 0 ? $0 : nil }
            let exact = finding.pValue.flatMap { $0.sign == .equal ? $0.value : nil }
            let baseY = people.map(y) ?? height + Self.stripHeight / 2
            let base: CGPoint
            switch side {
            case .middle:
                base = CGPoint(x: x(0), y: baseY)
            default:
                let strength = exact.map { min(max(-log10(max($0, 1e-12)), 0), Self.edge) } ?? Self.line
                base = CGPoint(x: x(side == .right ? strength : -strength), y: baseY)
            }
            // An exact place is never nudged. Without one, or in the middle
            // where no direction is known, dots make room for each other.
            let isPlaced = side != .middle && exact != nil
            let center = isPlaced ? base : free(near: base, side: side)
            dots.append(Dot(finding: finding, side: side, isExact: exact != nil, center: center))
        }
    }

    func x(_ strength: Double) -> CGFloat {
        let inset = Self.dotSize / 2 + 2
        return width / 2 + CGFloat(strength / Self.edge) * (width / 2 - inset)
    }

    func y(_ people: Int) -> CGFloat {
        height * CGFloat(1 - (log10(Double(people)) - low) / (high - low))
    }

    /// The closest clear spot sideways, within the room its result has.
    private func free(near base: CGPoint, side: EvidenceSide) -> CGPoint {
        let step = Self.dotSize + 1
        let room = side == .middle ? x(Self.line) - x(0) - step * 1.5 : step * 2
        // Only its own kind: an exact dot nearby mustn't push this one around.
        let taken = dots.filter { $0.side == side && (side == .middle || !$0.isExact) }.map(\.center)
        var offsets: [CGFloat] = [0]
        for n in stride(from: step / 2, through: max(room, 0), by: step / 2) {
            switch side {
            case .middle: offsets += [n, -n]
            // Towards the middle: further out would look like a stronger result.
            case .right: offsets.append(-n)
            default: offsets.append(n)
            }
        }
        for offset in offsets {
            let spot = CGPoint(x: base.x + offset, y: base.y)
            if taken.allSatisfy({ hypot($0.x - spot.x, $0.y - spot.y) >= step }) { return spot }
        }
        return base
    }

    func nearest(to point: CGPoint) -> Dot? {
        dots.map { ($0, hypot($0.center.x - point.x, $0.center.y - point.y)) }
            .filter { $0.1 <= 28 }
            .min { $0.1 < $1.1 }?.0
    }
}

/// One finding's mark. Shape says the side as well as colour does.
struct EvidenceDot: View {
    let side: EvidenceSide
    let tint: Color
    var isExact = true
    var size = AlbatrossLayout.dotSize

    private var shape: AnyShape {
        switch side {
        case .right: return AnyShape(Circle())
        case .left: return AnyShape(Rectangle().rotation(.degrees(45)).scale(0.8))
        case .middle, .unread: return AnyShape(RoundedRectangle(cornerRadius: 2).scale(0.85))
        }
    }

    var body: some View {
        ZStack {
            // A rim of page colour keeps touching dots apart.
            shape.stroke(Theme.paper, lineWidth: 3)
            shape.fill(isExact ? tint : Theme.paper)
            if !isExact { shape.stroke(tint, lineWidth: 1.6) }
        }
        .frame(width: size, height: size)
    }
}

/// The same mark beside words, growing with them.
struct EvidenceKeyMark: View {
    let side: EvidenceSide
    let tint: Color
    var isExact = true
    @ScaledMetric(relativeTo: .body) private var size = AlbatrossLayout.dotSize

    var body: some View {
        EvidenceDot(side: side, tint: tint, isExact: isExact, size: size)
            .accessibilityHidden(true)
    }
}

/// Every trial that could be read, by the strength of its result and its size.
struct AlbatrossPlot: View {
    let findings: [TrialFinding]
    let topic: EvidenceTopic
    /// Sizes of every trial found, read or not.
    let sizes: [Int?]
    @Binding var selection: TrialFinding.ID?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    private let height: CGFloat = 270
    /// Labels inside the plot grow only until they would meet.
    private var label: CGFloat { 11 * min(scale, 1.35) }
    private var gutter: CGFloat { label * 3.9 }
    private var hasStrip: Bool { sizes.contains { ($0 ?? 0) <= 0 } }
    private var fullHeight: CGFloat { height + (hasStrip ? AlbatrossLayout.stripHeight : 0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("← \(EvidenceSide.left.name(topic))")
                Spacer()
                Text("\(EvidenceSide.right.name(topic)) →")
            }
            .metaText(15, weight: .semibold)
            .foregroundStyle(Theme.ink)
            // Side by side they'd meet at larger sizes. The key has them in full.
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .padding(.leading, gutter)

            GeometryReader { geo in
                let layout = AlbatrossLayout(findings: findings, topic: topic, sizes: sizes.compactMap { $0 },
                                             width: max(geo.size.width - gutter, 1), height: height)
                ZStack(alignment: .topLeading) {
                    grid(layout, width: geo.size.width)
                    ZStack(alignment: .topLeading) {
                        ForEach(layout.dots) { dot in
                            EvidenceDot(side: dot.side, tint: dot.side.tint(topic), isExact: dot.isExact)
                                .overlay {
                                    if dot.id == selection {
                                        Circle().stroke(Theme.ink, lineWidth: 2).padding(-5)
                                    }
                                }
                                .transition(.opacity)
                                .position(dot.center)
                                .zIndex(dot.id == selection ? 1 : 0)
                        }
                    }
                    .offset(x: gutter)
                }
                .contentShape(Rectangle())
                .onTapGesture { point in
                    let hit = layout.nearest(to: CGPoint(x: point.x - gutter, y: point.y))
                    withAnimation(reduceMotion ? nil : Motion.release) {
                        selection = hit?.id == selection ? nil : hit?.id
                    }
                }
            }
            .frame(height: fullHeight + label * 1.8)
            .animation(reduceMotion ? nil : Motion.entrance, value: findings.count)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary)
        .accessibilityAddTraits(.isImage)
        .accessibilityIdentifier("evidence.plot")
    }

    private func grid(_ layout: AlbatrossLayout, width: CGFloat) -> some View {
        let left = gutter + layout.x(-AlbatrossLayout.line)
        let right = gutter + layout.x(AlbatrossLayout.line)
        return ZStack(alignment: .topLeading) {
            // Inside it, p is over 0.05.
            Rectangle()
                .fill(Theme.tile.opacity(0.5))
                .frame(width: right - left, height: fullHeight)
                .offset(x: left)
            ForEach(layout.rows, id: \.people) { row in
                Theme.rule.frame(width: width - gutter, height: Theme.hairline)
                    .offset(x: gutter, y: row.y)
                tick(row.people.formatted(.number.notation(.compactName)))
                    .position(x: gutter / 2 - 2, y: row.y)
            }
            if hasStrip {
                Theme.muted.opacity(0.5).frame(width: width, height: Theme.hairline)
                    .offset(y: height)
                tick("Size\nnot given")
                    .position(x: gutter / 2 - 2, y: height + AlbatrossLayout.stripHeight / 2)
            }
            ForEach([-3, -AlbatrossLayout.line, AlbatrossLayout.line, 3], id: \.self) { strength in
                let isLine = abs(strength) < 2
                Theme.rule.frame(width: Theme.hairline, height: fullHeight)
                    .offset(x: gutter + layout.x(strength))
                tick(isLine ? "p 0.05" : "0.001")
                    .position(x: gutter + layout.x(strength), y: fullHeight + label)
            }
        }
    }

    private func tick(_ text: String) -> some View {
        Text(text)
            .font(.system(size: text.contains("\n") ? label * 0.82 : label))
            .monospacedDigit()
            .multilineTextAlignment(.center)
            .foregroundStyle(Theme.muted)
            .fixedSize()
    }

    private var summary: String {
        let sides = findings.map { $0.side(topic) }
        func count(_ side: EvidenceSide) -> Int { sides.filter { $0 == side }.count }
        let sized = findings.compactMap(\.trial.participants).filter { $0 > 0 }
        var text = "Plot of \(topic.treatment) and \(topic.outcome), \(findings.count) trials read. "
            + EvidenceSide.allCases.map { "\($0.name(topic)): \(count($0))" }.joined(separator: ". ") + "."
        if let least = sized.min(), let most = sized.max() {
            text += " Trials had from \(least) to \(Trial.people(most))."
        }
        return text + " Each trial is in the list below."
    }
}
