import SwiftUI

/// Color-coded study-type badge: green = RCT/meta-analysis/systematic review,
/// yellow = observational, gray = weak evidence / preprint.
struct StudyTypeBadge: View {
    let studyType: StudyType
    var isPreprint: Bool = false

    private var tier: StudyType.Tier {
        isPreprint ? .weak : studyType.tier
    }

    private var color: Color {
        switch tier {
        case .strong: return .green
        case .moderate: return .yellow
        case .weak: return .gray
        }
    }

    var body: some View {
        Text(isPreprint ? "Preprint" : studyType.label)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color.opacity(0.95))
            .overlay(Capsule().stroke(color.opacity(0.35), lineWidth: 0.5))
    }
}
