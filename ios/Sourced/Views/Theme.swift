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

    /// Research-quality colour, keyed to the evidence tier (the same tier the
    /// shape mark encodes, so colour is redundant not sole — colourblind-safe).
    /// Muted, not traffic-light: a calm green / ochre / slate that reads as a
    /// quality gradient without shouting. Distinct values per appearance so it
    /// holds contrast on both paper and dark.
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
            .font(Theme.label)
            .tracking(0.9)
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

/// Serif title with size-appropriate tracking baked in. Use for every display
/// heading so tracking is never a fixed value applied at the wrong size.
extension View {
    func displayTitle(_ size: CGFloat = 21, weight: Font.Weight = .semibold) -> some View {
        self.font(Theme.display(size, weight: weight))
            .tracking(Theme.displayTracking(size))
    }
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
            .animation(.easeOut(duration: 0.13), value: configuration.isPressed)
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
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Staggered entrance: each row fades and rises in, delayed by its index, so a
/// results list arrives as a cascade rather than a single pop. Decorative and
/// one-shot; disabled under Reduce Motion.
struct StaggeredAppear: ViewModifier {
    let index: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown || reduceMotion ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 6)
            .onAppear {
                guard !reduceMotion, !shown else { return }
                // Cap the delay so a long list doesn't crawl; 40ms between
                // rows is lively without feeling slow.
                let delay = Double(min(index, 8)) * 0.04
                withAnimation(.easeOut(duration: 0.3).delay(delay)) { shown = true }
            }
    }
}

extension View {
    func staggeredAppear(_ index: Int) -> some View {
        modifier(StaggeredAppear(index: index))
    }
}
