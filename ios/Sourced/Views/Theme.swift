import SwiftUI

/// Visual language for Sourced: a reading surface, not a dashboard.
///
/// The app shows peer-reviewed research, so it borrows from print journals —
/// serif headings, hairline rules instead of cards, generous margins, and
/// letterspaced small-caps labels. Deliberately monochrome: color is reserved
/// for the one thing that is genuinely a signal (a link you can tap). Evidence
/// strength is encoded as a filled/half/hollow mark rather than a red-amber-
/// green pill, so it survives grayscale and doesn't shout.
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

    /// A sheet lying *on* the page. Identical to `paper` in light mode; in dark
    /// mode it lifts slightly, because a black sheet on a black background has
    /// nothing but its hairline to distinguish it (and drop shadows don't read
    /// against black either).
    static let sheet = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(white: 0.13, alpha: 1)
            : .systemBackground
    })
    /// The single accent, used only for tappable links. A desaturated slate
    /// rather than system blue — it reads as "link" without competing with
    /// the text it sits beside.
    static let link = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.58, green: 0.65, blue: 0.76, alpha: 1)
            : UIColor(red: 0.24, green: 0.31, blue: 0.44, alpha: 1)
    })

    /// Action accent — the colour of things you can *do*, as opposed to the
    /// quality scale (green/ochre/slate) which describes what you're reading.
    ///
    /// Cyan through deep blue: chosen to suit the liquid metaball loader the
    /// action leads into, so the button and the thing it summons read as the
    /// same substance. Sits well clear of the quality ramp — the evidence
    /// green is dark and desaturated, this is bright and blue — so an action
    /// can never be mistaken for an evidence rating.
    static let action = Color(uiColor: UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(red: 0.24, green: 0.78, blue: 0.95, alpha: 1)
            : UIColor(red: 0.06, green: 0.60, blue: 0.84, alpha: 1)
    })

    static let actionDeep = Color(uiColor: UIColor { t in
        t.userInterfaceStyle == .dark
            ? UIColor(red: 0.16, green: 0.48, blue: 0.90, alpha: 1)
            : UIColor(red: 0.08, green: 0.33, blue: 0.72, alpha: 1)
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

    /// Journal-style headline for paper and screen titles.
    static func display(_ size: CGFloat = 21, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .serif)
    }

    /// Serif body, for abstracts and synthesized claims — long-form reading.
    static func serifBody(_ size: CGFloat = 16) -> Font {
        .system(size: size, weight: .regular, design: .serif)
    }

    /// Size-specific tracking. Large serif display text reads too loose at its
    /// default spacing, so it tightens (~-0.02em); small text is left alone.
    /// One fixed letter-spacing value is wrong at some size — this scales it.
    static func displayTracking(_ size: CGFloat) -> CGFloat {
        size >= 15 ? size * -0.022 : 0
    }

    /// Extra line spacing, which tracks size *inversely*: large headings want
    /// tight leading (the eye already has a big shape to follow), body copy
    /// wants it looser to stay readable across a full measure. Returned as
    /// SwiftUI `lineSpacing` (extra points between lines, not total height).
    static func leading(_ size: CGFloat) -> CGFloat {
        switch size {
        case ..<15: return size * 0.22   // small text: most air, proportionally
        case ..<20: return size * 0.18   // body / running text
        default:    return size * 0.10   // display: tight
        }
    }

    /// Small letterspaced label for section headers and tags.
    static let label = Font.system(size: 11, weight: .semibold).width(.expanded)

    /// Metadata line: authors, journal, year.
    static let meta = Font.system(size: 13, weight: .regular)

    // MARK: Metrics

    static let margin: CGFloat = 20
    static let rowSpacing: CGFloat = 7
    static let hairline: CGFloat = 0.5
}

/// A letterspaced small-caps section header sitting above a hairline rule.
struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .labelText()
            .foregroundStyle(Theme.muted)
    }
}

/// Full-width hairline. Used instead of card edges to separate content.
struct Rule: View {
    var body: some View {
        Rectangle()
            .fill(Theme.rule)
            .frame(height: Theme.hairline)
    }
}

/// Serif title that scales with Dynamic Type and carries size-appropriate
/// tracking and leading.
///
/// A hand-tuned `Font.system(size:)` opts out of every system typography
/// feature — most importantly Dynamic Type, so the app ignored the reader's
/// text-size setting entirely. `@ScaledMetric` restores that: it yields a
/// multiplier for the current content-size category, which is applied to the
/// designed size. The tuned proportions survive; the text now grows.
private struct ScaledSerif: ViewModifier {
    let size: CGFloat
    let weight: Font.Weight
    /// Multiplier for the current Dynamic Type setting (1.0 at Large).
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    func body(content: Content) -> some View {
        let s = size * scale
        return content
            .font(.system(size: s, weight: weight, design: .serif))
            // Tracking and leading are both size-derived, so they must be
            // computed from the *scaled* size, not the designed one.
            .tracking(Theme.displayTracking(s))
            .lineSpacing(Theme.leading(s))
    }
}

/// Sans-serif UI text (metadata, labels) that scales with Dynamic Type.
private struct ScaledSans: ViewModifier {
    let size: CGFloat
    let weight: Font.Weight
    let expanded: Bool
    @ScaledMetric(relativeTo: .body) private var scale: CGFloat = 1

    func body(content: Content) -> some View {
        let base = Font.system(size: size * scale, weight: weight)
        return content.font(expanded ? base.width(.expanded) : base)
    }
}

extension View {
    /// Serif display heading — paper titles, screen headers, prompts.
    func displayTitle(_ size: CGFloat = 21, weight: Font.Weight = .semibold) -> some View {
        modifier(ScaledSerif(size: size, weight: weight))
    }

    /// Serif running text — abstracts, synthesized claims.
    func serifText(_ size: CGFloat = 16) -> some View {
        modifier(ScaledSerif(size: size, weight: .regular))
    }

    /// Letterspaced small-caps label. Scales, unlike the old fixed 11pt.
    func labelText() -> some View {
        modifier(ScaledSans(size: 11, weight: .semibold, expanded: true))
            .tracking(0.8)
    }

    /// Metadata line — authors, journal, year.
    func metaText(_ size: CGFloat = 13, weight: Font.Weight = .regular) -> some View {
        modifier(ScaledSans(size: size, weight: weight, expanded: false))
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
    static let state = Animation.easeInOut(duration: 0.25)
    /// Sections opening and closing.
    static let disclosure = Animation.smooth(duration: 0.3)
    /// Content arriving for the first time.
    static let entrance = Animation.smooth(duration: 0.4)

    static func press(_ isPressed: Bool) -> Animation { isPressed ? press : release }
}

/// A quiet, bordered action. Replaces `.borderedProminent` — no fill, no tint.
struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(Theme.ink)
            .padding(.vertical, 11)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .overlay(
                RoundedRectangle(cornerRadius: 3)
                    .stroke(Theme.ink.opacity(configuration.isPressed ? 0.55 : 0.28),
                            lineWidth: Theme.hairline)
            )
            .contentShape(Rectangle())
            // Scale + opacity on press: instant, physical feedback that the
            // control heard the tap. Subtle (0.97) per the design skills.
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(Motion.press(configuration.isPressed), value: configuration.isPressed)
    }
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
