import SwiftUI

/// Visual language for Sourced: a reading surface, not a dashboard.
///
/// Works like a browser: pages fill the screen and a few glass controls float
/// over them. One typeface throughout, the system sans in black and gray, with
/// size and weight doing the work. Colour is reserved for evidence quality, which is also
/// encoded as a filled/half/hollow mark so it survives grayscale.
enum Theme {

    // MARK: Palette
    // All semantic system colors, so light and dark mode both work for free.

    /// Body and heading text.
    static let ink = Color.primary
    /// Supporting metadata — journal, year, author lines.
    static let muted = Color.secondary
    /// Legal-line text: disclaimers, footnotes.
    static let faint = Color(uiColor: .tertiaryLabel)
    /// Hairline rules. Replaces card fills and material backgrounds.
    static let rule = Color(uiColor: .separator)
    /// Page background.
    static let paper = Color(uiColor: .systemBackground)

    /// Tint over the search panel's blur.
    static let panel = adaptive(light: UIColor(white: 0.96, alpha: 0.72),
                                dark: UIColor(white: 0.11, alpha: 0.72))
    /// The search field, the brightest thing on the panel.
    static let field = adaptive(light: .white, dark: UIColor(white: 0.20, alpha: 1))
    /// Unselected subject tiles.
    static let tile = adaptive(light: UIColor(white: 0, alpha: 0.07),
                               dark: UIColor(white: 1, alpha: 0.09))

    private static func adaptive(light: UIColor, dark: UIColor) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }

    /// The single accent, used only for tappable links. A desaturated slate
    /// rather than system blue — it reads as "link" without competing with
    /// the text it sits beside.
    static let link = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.58, green: 0.65, blue: 0.76, alpha: 1)
            : UIColor(red: 0.24, green: 0.31, blue: 0.44, alpha: 1)
    })

    /// Per-criterion score colour for the ranking breakdown: green strong,
    /// amber middling, red weak.
    ///
    /// Deliberately a different ramp from `quality(_:)`. That one rates a
    /// whole paper, where red would say "bad research" — wrong, since a
    /// narrative review is lower in the evidence hierarchy but not bad. These
    /// bars rate one criterion at a time, where red genuinely means "scores
    /// poorly on this axis", which is the useful thing to show.
    static func score(_ value: Double) -> Color {
        Color(uiColor: UIColor { t in
            let dark = t.userInterfaceStyle == .dark
            switch value {
            case 0.67...:
                return dark ? UIColor(red: 0.40, green: 0.78, blue: 0.55, alpha: 1)
                            : UIColor(red: 0.13, green: 0.55, blue: 0.35, alpha: 1)
            case 0.40..<0.67:
                return dark ? UIColor(red: 0.90, green: 0.72, blue: 0.34, alpha: 1)
                            : UIColor(red: 0.72, green: 0.52, blue: 0.10, alpha: 1)
            default:
                return dark ? UIColor(red: 0.95, green: 0.50, blue: 0.47, alpha: 1)
                            : UIColor(red: 0.74, green: 0.23, blue: 0.20, alpha: 1)
            }
        })
    }

    /// Research-quality colour, keyed to the evidence tier (the same tier the
    /// shape mark encodes, so colour is redundant not sole — colourblind-safe).
    /// Muted, not traffic-light: a calm green / ochre / slate that reads as a
    /// quality gradient without shouting. Distinct values per appearance so it
    /// holds contrast on both paper and dark.
    /// Statistical standing of a synthesized claim. Reuses the same green /
    /// amber / red reading as the ranking bars so one colour language runs
    /// through the app; "not reported" is slate because it is an absence of
    /// evidence, not a weak result.
    static func significance(_ s: Significance) -> Color {
        switch s {
        case .significant: return score(1.0)
        case .mixed: return score(0.5)
        case .notSignificant: return score(0.0)
        case .notReported: return quality(.weak)
        }
    }

    static func quality(_ tier: StudyType.Tier) -> Color {
        Color(uiColor: UIColor { t in
            let dark = t.userInterfaceStyle == .dark
            switch tier {
            case .strong:
                return dark ? UIColor(red: 0.40, green: 0.75, blue: 0.56, alpha: 1)
                            : UIColor(red: 0.15, green: 0.50, blue: 0.35, alpha: 1)
            case .moderate:
                return dark ? UIColor(red: 0.86, green: 0.69, blue: 0.36, alpha: 1)
                            : UIColor(red: 0.68, green: 0.50, blue: 0.13, alpha: 1)
            case .weak:
                return dark ? UIColor(red: 0.56, green: 0.58, blue: 0.62, alpha: 1)
                            : UIColor(red: 0.53, green: 0.55, blue: 0.58, alpha: 1)
            }
        })
    }

    // MARK: Type scale

    /// Letter-spacing by size. Large text reads loose at its default spacing,
    /// so it tightens; small text is left alone.
    static func tracking(_ size: CGFloat) -> CGFloat {
        switch size {
        case ..<16: return 0
        case ..<22: return size * -0.012
        default:    return size * -0.025
        }
    }

    /// Extra line spacing, which tracks size *inversely*: large headings want
    /// tight leading (the eye already has a big shape to follow), body copy
    /// wants it looser to stay readable across a full measure. Returned as
    /// SwiftUI `lineSpacing` (extra points between lines, not total height).
    static func leading(_ size: CGFloat) -> CGFloat {
        switch size {
        case ..<15: return size * 0.22   // small text: most air, proportionally
        case ..<20: return size * 0.18   // body / running text
        default:    return size * 0.04   // display: tight
        }
    }

    // MARK: Metrics

    static let margin: CGFloat = 20
    /// Height of the floating controls.
    static let barHeight: CGFloat = 48
    static let rowSpacing: CGFloat = 7
    static let hairline: CGFloat = 0.5
}

/// Full-width hairline. Used instead of card edges to separate content.
struct Rule: View {
    var body: some View {
        Rectangle()
            .fill(Theme.rule)
            .frame(height: Theme.hairline)
    }
}

/// Text at a designed size that still follows the reader's text-size setting.
///
/// A plain `Font.system(size:)` opts out of Dynamic Type. `@ScaledMetric`
/// restores it: a multiplier for the current setting, applied to the designed
/// size. Tracking and leading derive from the scaled size, so proportions hold.
private struct ScaledText: ViewModifier {
    let size: CGFloat
    let weight: Font.Weight
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    func body(content: Content) -> some View {
        let s = size * scale
        content
            .font(.system(size: s, weight: weight))
            .tracking(Theme.tracking(s))
            .lineSpacing(Theme.leading(s))
    }
}

extension View {
    /// The one large title on a page.
    func titleText() -> some View {
        modifier(ScaledText(size: 28, weight: .semibold))
    }

    /// Running text: verdicts, abstracts, claims.
    func bodyText(_ size: CGFloat = 17) -> some View {
        modifier(ScaledText(size: size, weight: .regular))
    }

    /// Everything smaller: rows, authors, labels.
    func metaText(_ size: CGFloat = 13, weight: Font.Weight = .regular) -> some View {
        modifier(ScaledText(size: size, weight: weight))
    }
}

/// The app's motion vocabulary. Every animation draws from these, so the whole
/// interface moves at one pace. Nothing here overshoots: this is a reading
/// surface, and bounce belongs to things the reader has physically thrown.
enum Motion {
    /// Press-down: near-instant, so the control answers the finger.
    static let press = Animation.easeOut(duration: 0.08)
    /// Release: a slightly longer settle back to rest.
    static let release = Animation.smooth(duration: 0.25)
    /// One screen state dissolving into the next.
    static let state = Animation.smooth(duration: 0.35)
    /// Search rising from the bottom, timed to travel with the keyboard.
    static let panel = Animation.smooth(duration: 0.35)
    /// Sections opening and closing.
    static let disclosure = Animation.smooth(duration: 0.3)
    /// Content arriving for the first time.
    static let entrance = Animation.smooth(duration: 0.4)

    static func press(_ isPressed: Bool) -> Animation { isPressed ? press : release }
}

/// Press feedback for full-width tappable rows (results, prompts, history).
/// Rows were dead taps before — a slight scale + dim confirms the press. Kept
/// small (0.985) because a large scale on a wide row looks like it detaches.
struct RowPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(Motion.press(configuration.isPressed), value: configuration.isPressed)
    }
}

/// Staggered entrance: each row fades and rises in, delayed by its index, so a
/// results list arrives as a cascade rather than a single pop. Decorative and
/// one-shot; disabled under Reduce Motion.
///
/// Only the opening screenful cascades. The list is lazy, so later rows appear
/// as they are scrolled to, and delaying those would show the reader blanks.
struct StaggeredAppear: ViewModifier {
    let index: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    private static let cascadeCount = 6
    private var animates: Bool { !reduceMotion && index < Self.cascadeCount }

    func body(content: Content) -> some View {
        content
            .opacity(shown || !animates ? 1 : 0)
            .offset(y: shown || !animates ? 0 : 8)
            .onAppear {
                guard animates, !shown else { return }
                withAnimation(Motion.entrance.delay(Double(index) * 0.04)) { shown = true }
            }
    }
}

extension View {
    func staggeredAppear(_ index: Int) -> some View {
        modifier(StaggeredAppear(index: index))
    }
}
