import SwiftUI

/// Study design, shown as a letterspaced label preceded by an evidence mark.
///
/// The mark encodes the same tier the old red/amber/green pill did — filled =
/// meta-analysis/systematic review/RCT, half = observational, hollow = weak
/// design or preprint — but as a shape rather than a hue, so it reads in
/// grayscale and doesn't turn a results list into a traffic light.
struct StudyTypeBadge: View {
    let studyType: StudyType
    var isPreprint: Bool = false
    /// Colour tier — the paper's overall ranking quality. Kept separate from
    /// design so there is ONE colour meaning across the row (quality); the
    /// mark's *shape* carries study design.
    var colorTier: StudyType.Tier

    /// Study-design tier drives the mark's shape (filled/half/hollow).
    private var designTier: StudyType.Tier {
        isPreprint ? .weak : studyType.tier
    }

    var body: some View {
        HStack(spacing: 5) {
            EvidenceMark(shape: designTier, color: colorTier)
            Text((isPreprint ? "Preprint" : studyType.label).uppercased())
                .font(Theme.label)
                .tracking(0.8)
                .foregroundStyle(Theme.quality(colorTier))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(isPreprint ? "Preprint" : studyType.label), \(designTier.accessibilityDescription)"
        )
    }
}

/// Circular mark: *shape* is the study-design tier (filled = meta-analysis /
/// systematic review / RCT, half = observational, hollow = weak design), and
/// *colour* is the paper's overall ranking quality. Shape survives if colour
/// is lost, so the design signal is never colour-only.
struct EvidenceMark: View {
    let shape: StudyType.Tier
    let color: StudyType.Tier
    var size: CGFloat = 7

    private var tint: Color { Theme.quality(color) }

    var body: some View {
        ZStack {
            Circle()
                .stroke(tint, lineWidth: 1)
            switch shape {
            case .strong:
                Circle().fill(tint)
            case .moderate:
                Circle()
                    .fill(tint)
                    .mask(alignment: .leading) {
                        Rectangle().frame(width: size / 2)
                    }
            case .weak:
                EmptyView()
            }
        }
        .frame(width: size, height: size)
    }
}

extension StudyType.Tier {
    var accessibilityDescription: String {
        switch self {
        case .strong: return "strong evidence"
        case .moderate: return "moderate evidence"
        case .weak: return "limited evidence"
        }
    }
}
