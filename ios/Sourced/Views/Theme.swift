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

    // MARK: Type scale

    /// Journal-style headline for paper and screen titles.
    static func display(_ size: CGFloat = 21, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .serif)
    }

    /// Serif body, for abstracts and synthesized claims — long-form reading.
    static func serifBody(_ size: CGFloat = 16) -> Font {
        .system(size: size, weight: .regular, design: .serif)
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
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}
