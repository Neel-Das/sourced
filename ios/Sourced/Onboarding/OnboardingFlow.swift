import SwiftUI

/// Where the introduction is, and how it moves.
///
/// Position is one continuous number: a step, plus however far a finger has
/// pulled towards the next. Everything on screen is placed from it, so a tap,
/// a swipe and a change of mind half way through are all the same motion.
@MainActor
final class OnboardingFlow: ObservableObject {
    enum Step: String, CaseIterable {
        case welcome, ask, papers, synthesis, interests, ai, ready

        /// Where to pick up if the app was closed here. The search is one
        /// thing done in three steps, so it starts again from the question.
        var resumePoint: Step {
            switch self {
            case .papers, .synthesis: return .ask
            default: return self
            }
        }
    }

    /// What is moving things right now, which decides how they move.
    enum Pace { case tap, finger, thrown }

    @Published private(set) var step: Step
    /// How far a finger has pulled: 1 is a full step forward, -1 a step back.
    @Published private(set) var pull: CGFloat = 0
    @Published private(set) var pace: Pace = .tap
    /// The steps in play. Skipping drops the ones passed over, so going back
    /// from the end returns to where the reader skipped from.
    private var steps = Step.allCases

    private let defaults: UserDefaults?
    private var unlocksAt = ContinuousClock.now
    private var isLocked = false

    private static let key = "onboardingStep"

    /// `resuming` is off when replayed from Settings: that always starts at
    /// the beginning and remembers nothing.
    init(resuming: Bool, defaults: UserDefaults = .standard) {
        self.defaults = resuming ? defaults : nil
        let saved = resuming ? defaults.string(forKey: Self.key).flatMap(Step.init) : nil
        step = saved?.resumePoint ?? .welcome
    }

    // MARK: Position

    private var index: Int { steps.firstIndex(of: step) ?? 0 }
    private var next: Step? { steps.indices.contains(index + 1) ? steps[index + 1] : nil }
    private var previous: Step? { index > 0 ? steps[index - 1] : nil }

    /// How far the reader is from a stretch of steps: 0 there, 1 when it is
    /// still to come, -1 when it has passed.
    func distance(to span: ClosedRange<Step>) -> CGFloat {
        let places = steps.indices.filter { span.contains(steps[$0]) }
        guard let first = places.first, let last = places.last else { return 1 }
        let position = CGFloat(index) + pull
        if position < CGFloat(first) { return min(CGFloat(first) - position, 1) }
        if position > CGFloat(last) { return max(CGFloat(last) - position, -1) }
        return 0
    }

    /// 0 at the start, 1 at the end.
    var progress: CGFloat {
        let neighbour = (pull > 0 ? next : previous) ?? step
        let here = CGFloat(step.order)
        let there = CGFloat(neighbour.order)
        return (here + abs(pull) * (there - here)) / CGFloat(Step.allCases.count - 1)
    }

    /// False for a moment after each move. A double tap would otherwise land
    /// its second half on the step that has only just arrived.
    var acceptsTaps: Bool { pace != .finger && !isLocked }

    // MARK: Moves

    func advance() {
        guard acceptsTaps, let next else { return }
        move(to: next, pace: .tap)
    }

    func back() {
        // Not held back by the lock: changing your mind is never a mistake.
        guard pace != .finger, let previous else { return }
        move(to: previous, pace: .tap)
    }

    func skip() {
        guard acceptsTaps, step != .ready else { return }
        steps = Step.allCases.filter { $0 <= step || $0 == .ready }
        move(to: .ready, pace: .tap)
    }

    /// Follows the finger, giving way less and less past either end.
    func follow(_ amount: CGFloat) {
        pace = .finger
        let hasRoom = amount > 0 ? next != nil : previous != nil
        pull = hasRoom ? max(-1, min(1, amount)) : amount * 0.18
    }

    /// Lets go, landing where the throw was heading.
    func release(heading: CGFloat) {
        guard pace == .finger else { return }
        let target = heading > 0.4 ? next : heading < -0.4 ? previous : nil
        move(to: target ?? step, pace: .thrown)
    }

    func finish() {
        defaults?.removeObject(forKey: Self.key)
    }

    private func move(to target: Step, pace: Pace) {
        self.pace = pace
        step = target
        pull = 0
        if target != .ready { steps = Step.allCases }
        defaults?.set(target.rawValue, forKey: Self.key)
        lock()
    }

    private func lock() {
        isLocked = true
        let until = ContinuousClock.now + .milliseconds(400)
        unlocksAt = until
        Task {
            try? await Task.sleep(until: until, clock: .continuous)
            if unlocksAt == until { isLocked = false }
        }
    }
}

extension OnboardingFlow.Step: Comparable {
    var order: Int { Self.allCases.firstIndex(of: self) ?? 0 }
    static func < (a: Self, b: Self) -> Bool { a.order < b.order }
}

// MARK: Staging

/// Places a piece of the scene by how far away its step is. Pieces further
/// back travel a little further and arrive a little later, which is what makes
/// a step assemble rather than slide in as a slab.
private struct Staged: ViewModifier {
    let span: ClosedRange<OnboardingFlow.Step>
    let depth: Int
    let isDecorative: Bool
    @EnvironmentObject private var flow: OnboardingFlow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.stageWidth) private var width

    func body(content: Content) -> some View {
        let distance = flow.distance(to: span)
        content
            .animation(animation(arriving: distance == 0)) {
                $0
                    .opacity(1 - min(1, abs(distance) * 1.6))
                    .offset(x: reduceMotion ? 0 : distance * travel)
            }
            .allowsHitTesting(distance == 0)
            .accessibilityHidden(distance != 0 || isDecorative)
    }

    /// Under a finger things move with it exactly; after a tap they only
    /// need to say which way they went.
    private var travel: CGFloat {
        flow.pace == .tap ? 36 + CGFloat(depth) * 24 : width
    }

    private func animation(arriving: Bool) -> Animation? {
        switch flow.pace {
        case .finger: return nil
        case .thrown: return Motion.panel
        case .tap:
            // The old clears first: two titles crossing in one place is a smudge.
            return arriving ? Motion.entrance.delay(0.16 + Double(depth) * 0.06) : .smooth(duration: 0.18)
        }
    }
}

/// A control that is only there while its steps are, or are being pulled into
/// view. Hiding one isn't enough: it stays within reach of assistive tech.
private struct Present: ViewModifier {
    let span: ClosedRange<OnboardingFlow.Step>
    let transition: AnyTransition
    let animation: Animation
    @EnvironmentObject private var flow: OnboardingFlow

    func body(content: Content) -> some View {
        let isPresent = abs(flow.distance(to: span)) < 1
        ZStack {
            if isPresent { content.transition(transition) }
        }
        .animation(animation, value: isPresent)
    }
}

private struct StageWidthKey: EnvironmentKey {
    static let defaultValue: CGFloat = 390
}

extension EnvironmentValues {
    var stageWidth: CGFloat {
        get { self[StageWidthKey.self] }
        set { self[StageWidthKey.self] = newValue }
    }
}

/// A step's title, which is where VoiceOver goes when the step arrives.
private struct StepTitle: ViewModifier {
    let step: OnboardingFlow.Step
    @Environment(\.stepFocus) private var focus

    func body(content: Content) -> some View {
        // Already display size. Any larger and single words break in two.
        let title = content.dynamicTypeSize(...DynamicTypeSize.accessibility2)
        if let focus {
            title.accessibilityFocused(focus, equals: step)
        } else {
            title
        }
    }
}

private struct StepFocusKey: EnvironmentKey {
    static let defaultValue: AccessibilityFocusState<OnboardingFlow.Step?>.Binding? = nil
}

extension EnvironmentValues {
    var stepFocus: AccessibilityFocusState<OnboardingFlow.Step?>.Binding? {
        get { self[StepFocusKey.self] }
        set { self[StepFocusKey.self] = newValue }
    }
}

extension View {
    func stepTitle(_ step: OnboardingFlow.Step) -> some View {
        modifier(StepTitle(step: step))
    }

    /// Shows this during one step, or a stretch of them. Say here if it is only
    /// decoration: staging decides what VoiceOver sees, over anything inside.
    func staged(_ span: ClosedRange<OnboardingFlow.Step>, depth: Int = 0,
                isDecorative: Bool = false) -> some View {
        modifier(Staged(span: span, depth: depth, isDecorative: isDecorative))
    }

    /// For the controls around the pages, which come and go as steps need them.
    func present(_ span: ClosedRange<OnboardingFlow.Step>, transition: AnyTransition = .opacity,
                 animation: Animation = Motion.release) -> some View {
        modifier(Present(span: span, transition: transition, animation: animation))
    }

    func staged(_ step: OnboardingFlow.Step, depth: Int = 0, isDecorative: Bool = false) -> some View {
        staged(step...step, depth: depth, isDecorative: isDecorative)
    }
}
