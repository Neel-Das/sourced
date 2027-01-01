import EvidenceMap
import SwiftUI

/// Every trial on a topic: plotted, then listed, whatever it found.
struct EvidenceMapView: View {
    @ObservedObject var model: EvidenceMapModel
    let headline: String
    let detail: String

    /// Nil shows all.
    @State private var filter: EvidenceSide?
    @State private var selection: TrialFinding.ID?
    @State private var showsGuide = true
    @State private var retrying: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    private var topic: EvidenceTopic { model.topic }

    var body: some View {
        ZStack {
            if case .failed(let message) = model.state {
                RetryStateView(message: message, retryable: true) { retry() }
            } else {
                page
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .statusBarBacking(Theme.paper)
        .background(Theme.paper.ignoresSafeArea())
        .task { await model.start() }
        .onDisappear { retrying?.cancel() }
    }

    private func retry() {
        guard retrying == nil else { return }
        retrying = Task {
            defer { retrying = nil }
            await model.start()
        }
    }

    private var page: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Headline(primary: headline, secondary: detail)
                    // Any larger and a word like "magnesium" breaks in two.
                    .dynamicTypeSize(...DynamicTypeSize.accessibility3)
                progress.padding(.top, 14)
                if model.state == .done, model.trials.isEmpty {
                    note("No trials on \(topic.treatment) and \(topic.outcome) were found.", size: 15)
                        .padding(.top, 20)
                } else if model.state != .finding {
                    plot.padding(.top, 24)
                    Rule().padding(.vertical, 20)
                    guide
                    Rule().padding(.vertical, 20)
                    filters.padding(.bottom, 8)
                    list
                }
            }
            .padding(.horizontal, Theme.margin)
            .padding(.vertical, 16)
        }
    }

    // MARK: Progress

    private var progress: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(progressText)
                .metaText(15)
                .monospacedDigit()
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("evidence.progress")
            if case .reading(let done, let total) = model.state {
                GeometryReader { geo in
                    Capsule().fill(Theme.tile)
                        .overlay(alignment: .leading) {
                            Capsule().fill(Theme.muted)
                                .frame(width: geo.size.width * CGFloat(done) / CGFloat(max(total, 1)))
                        }
                }
                .frame(height: 3)
                .animation(reduceMotion ? nil : Motion.entrance, value: done)
                .accessibilityHidden(true)
            }
        }
    }

    private var progressText: String {
        switch model.state {
        case .finding: return "Finding trials"
        case .reading(let done, let total): return "Read \(done) of \(total) trials"
        case .done:
            let count = model.findings.count
            return (count == 1 ? "Read 1 trial" : "Read all \(count) trials")
                + (model.isPartial ? ". PubMed has more that aren't here." : "")
        case .failed: return ""
        }
    }

    // MARK: Plot

    private var plot: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Higher up: more people. Further from the middle: stronger evidence, not a bigger effect.")
                .metaText(13)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            AlbatrossPlot(findings: model.findings, topic: topic,
                          sizes: model.trials.map(\.participants), selection: $selection)
            if let selected = model.findings.first(where: { $0.id == selection }) {
                TrialRow(finding: selected, topic: topic)
                    .padding(.horizontal, 14)
                    .background(Theme.tile, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .transition(.opacity)
                    .accessibilityIdentifier("evidence.selected")
            }
            key
        }
    }

    private var key: some View {
        VStack(alignment: .leading, spacing: 8) {
            FlowRow(spacing: 14) {
                ForEach([EvidenceSide.left, .middle, .right], id: \.self) { side in
                    HStack(spacing: 7) {
                        EvidenceKeyMark(side: side, tint: side.tint(topic))
                        Text(side.name(topic)).metaText(13).foregroundStyle(Theme.muted)
                    }
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                EvidenceKeyMark(side: .right, tint: EvidenceSide.right.tint(topic), isExact: false)
                note("Hollow: the abstract gives no exact p-value, so the place shows only which way the result went.")
            }
            note("No clear difference is always in the middle. How far across it sits means nothing.")
            let missing = model.findings.filter { $0.side(topic) == .unread }.count
            if missing > 0 {
                note("\(missing) trial\(missing == 1 ? "" : "s") couldn't be read, so \(missing == 1 ? "it is" : "they are") in the list but not the plot.")
            }
        }
    }

    private func note(_ text: String, size: CGFloat = 13) -> some View {
        Text(text)
            .metaText(size)
            .foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Guide

    private var guide: some View {
        CollapsibleSection(title: "How to read this", isExpanded: $showsGuide) {
            VStack(alignment: .leading, spacing: 9) {
                ForEach([
                    "No clear difference doesn't prove there is no effect.",
                    "Small trials often miss effects that are real.",
                    "Results come from abstracts, which favour good news.",
                    "A small AI on your phone labels each trial, and it can be wrong. Open the trial to check.",
                ], id: \.self) { line in
                    Text(line)
                        .bodyText(15)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: List

    @ViewBuilder
    private var filters: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) { filterPills }
        } else {
            FlowRow(spacing: 8) { filterPills }
        }
    }

    @ViewBuilder
    private var filterPills: some View {
        pill(nil, "All", id: "all")
        pill(.right, EvidenceSide.right.name(topic), id: "right")
        pill(.left, EvidenceSide.left.name(topic), id: "left")
        pill(.middle, EvidenceSide.middle.name(topic), id: "middle")
        pill(.unread, EvidenceSide.unread.name(topic), id: "unread")
    }

    private func pill(_ side: EvidenceSide?, _ name: String, id: String) -> some View {
        let isOn = filter == side
        return Button { filter = side } label: {
            Text("\(name) \(shown(side).count)")
                .metaText(14, weight: .medium)
                .monospacedDigit()
                .foregroundStyle(isOn ? Theme.paper : Theme.ink)
                .padding(.horizontal, 13)
                .padding(.vertical, 8)
                .frame(minHeight: 44)
                .background {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(isOn ? Theme.ink : Theme.tile)
                        .padding(.vertical, 4)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(ChromePressStyle())
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("evidence.filter.\(id)")
    }

    private func shown(_ side: EvidenceSide?) -> [TrialFinding] {
        guard let side else { return model.findings }
        return model.findings.filter { $0.side(topic) == side }
    }

    @ViewBuilder
    private var list: some View {
        let rows = shown(filter)
        if rows.isEmpty {
            note(model.state == .done ? "No trials here." : "None yet.", size: 15)
                .padding(.vertical, 18)
        }
        ForEach(rows) { finding in
            VStack(spacing: 0) {
                TrialRow(finding: finding, topic: topic)
                Rule()
            }
        }
    }
}

/// One trial: what it is, what it found, and the words that say so.
struct TrialRow: View {
    let finding: TrialFinding
    let topic: EvidenceTopic
    @Environment(\.openURL) private var openURL

    var body: some View {
        let side = finding.side(topic)
        Button {
            if let page = finding.trial.page { openURL(page) }
        } label: {
            VStack(alignment: .leading, spacing: Theme.rowSpacing) {
                Text(finding.trial.title)
                    .metaText(17, weight: .medium)
                    .foregroundStyle(Theme.link)
                Text(finding.trial.details)
                    .metaText(13)
                    .foregroundStyle(Theme.muted)
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    EvidenceKeyMark(side: side, tint: side.tint(topic), isExact: side != .unread)
                    Text(finding.resultWords(topic))
                        .metaText(15, weight: .medium)
                        .foregroundStyle(Theme.ink)
                }
                if let pValue = finding.pValue {
                    Text(pValue.words)
                        .metaText(13)
                        .monospacedDigit()
                        .foregroundStyle(Theme.muted)
                }
                if let quote = finding.quote, !quote.isBlank {
                    Text("“\(quote)”")
                        .bodyText(15)
                        .foregroundStyle(Theme.ink.opacity(0.82))
                }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(finding.trial.page == nil ? "" : "Opens the trial on PubMed")
        .accessibilityIdentifier("evidence.trial")
    }
}
