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

    private var tier: StudyType.Tier {
        isPreprint ? .weak : studyType.tier
    }

    var body: some View {
        HStack(spacing: 5) {
            EvidenceMark(tier: tier)
            Text((isPreprint ? "Preprint" : studyType.label).uppercased())
                .font(Theme.label)
                .tracking(0.8)
        }
        .foregroundStyle(Theme.muted)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(isPreprint ? "Preprint" : studyType.label), \(tier.accessibilityDescription)"
        )
    }
}

/// Small circular tier mark: filled, half-filled, or hollow.
struct EvidenceMark: View {
    let tier: StudyType.Tier
    var size: CGFloat = 7

    var body: some View {
        ZStack {
            Circle()
                .stroke(Theme.muted, lineWidth: Theme.hairline)
            switch tier {
            case .strong:
                Circle().fill(Theme.muted)
            case .moderate:
                // Half-filled: the dot masked to its leading half.
                Circle()
                    .fill(Theme.muted)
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
