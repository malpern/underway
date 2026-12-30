import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main struct UnderwayCards: WidgetBundle { var body: some Widget { UnderwayCard() } }

struct UnderwayCard: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CardAttributes.self) { context in
            let card = context.state.card
            let _ = CardKey.say(opened: card != nil)
            Face(card: card, isStale: context.isStale)
                .padding(.horizontal, 16).padding(.vertical, 14)
                .activityBackgroundTint(.black).activitySystemActionForegroundColor(.white)
                .widgetURL(card?.tap)
        } dynamicIsland: { context in
            let card = context.state.card
            return DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) { Face(card: card, isStale: context.isStale).padding(.horizontal, 6).padding(.bottom, 4) }
            } compactLeading: {
                if let card { Mark(state: card.state, steps: card.steps.count, step: card.step, size: 22, isYourTurn: card.isYourTurn == true, isApproval: card.approvalDetail != nil, isPaused: card.isPaused == true).padding(.leading, 1) }
            } compactTrailing: {
                if let card, card.hasClock && !context.isStale {
                    CardCountdown(card: card, size: .compact)
                } else if let card {
                    Text(card.short).font(.system(size: 14, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(card.state == .needsYou || card.state == .stuck ? Tint.amber : .white)
                        .accessibilityLabel("\(card.title), \(card.request?.rawValue ?? card.short)")
                }
            } minimal: {
                if let card, card.hasClock && !context.isStale {
                    CardCountdown(card: card, size: .minimal)
                } else if let card { Mark(state: card.state, steps: card.steps.count, step: card.step, size: 22, isYourTurn: card.isYourTurn == true, isApproval: card.approvalDetail != nil, isPaused: card.isPaused == true).accessibilityHidden(false).accessibilityLabel("\(card.title), \(card.request?.rawValue ?? card.short)") }
            }
            .widgetURL(card?.tap)
            .keylineTint(card?.state == .needsYou ? Tint.amber : nil)
        }
    }
}

extension Card {
    var short: String {
        switch state {
        case .needsYou where request == .answer: "Answer"
        case .needsYou: request == .approval ? "Review" : "Asks"
        case .stuck: "Stuck"
        case .done: "Done"
        case .working where isCompacting == true: "Compacting"
        case .working where isPaused == true: "Paused"
        case .working where isYourTurn == true: "Yours"
        case .working where others > 0: "\(others + 1)"
        case .working where !steps.isEmpty: "\(min(step + 1, steps.count)) of \(steps.count)"
        case .working: "On"
        }
    }
    var isWaiting: Bool { state == .needsYou && !options.isEmpty }
}

/// The card itself, the same on the Lock Screen and in the open island.
private struct Face: View {
    let card: Card?
    let isStale: Bool

    var body: some View {
        if let card {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: card.state == .needsYou ? .top : .center, spacing: 12) {
                    if card.request == nil {
                        Mark(state: card.state, steps: card.steps.count, step: card.step, size: 36, isYourTurn: card.isYourTurn == true, isPaused: card.isPaused == true)
                    }
                    if let detail = card.approvalDetail {
                        VStack(alignment: .leading, spacing: 4) {
                            RequestBadge(request: .approval)
                            Text(card.title).font(.headline).lineLimit(1)
                            Text(detail).font(.subheadline).lineLimit(2).foregroundStyle(.secondary)
                        }
                    } else if card.state == .needsYou {
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 6) {
                                Text(card.title).font(.system(size: 14, weight: .medium)).foregroundStyle(.white.opacity(0.72)).lineLimit(1)
                                Spacer(minLength: 0)
                                if card.request == .answer {
                                    RequestBadge(request: .answer).dynamicTypeSize(...DynamicTypeSize.large).fixedSize()
                                }
                            }
                            Text(card.line).font(.system(size: 17, weight: .semibold)).lineLimit(card.isWaiting ? 2 : 4).minimumScaleFactor(0.85)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(card.title).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                            Text(isStale && card.state == .working ? "No news from your Mac" : card.line).font(.system(size: 15))
                                .foregroundStyle(.white.opacity(card.state == .working ? 0.65 : 0.92)).lineLimit(card.state != .working ? 3 : card.steps.isEmpty ? 2 : 1)
                        }
                    }
                    Spacer(minLength: 0)
                    if card.state != .needsYou { time(card).font(.system(size: 15, weight: .medium)).monospacedDigit().foregroundStyle(.white.opacity(0.65)) }
                }
                .accessibilityElement(children: .combine)
                if card.isWaiting, let question = card.question { choices(card, question).padding(.top, 12) }
                if card.state == .working {
                    if !card.steps.isEmpty, card.isYourTurn != true { StepBar(steps: card.steps, step: card.step).padding(.top, 13) }
                    if card.others > 0 { others(card).padding(.top, 8) }
                }
            }
            .foregroundStyle(.white)
        } else {
            Text("Open Underway to see this").font(.system(size: 15)).foregroundStyle(.white.opacity(0.8)).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private func time(_ card: Card) -> some View {
        if let took = card.took { Text(took) } else if !isStale && card.hasClock {
            CardCountdown(card: card, size: .full)
        }
    }

    private func others(_ card: Card) -> some View {
        Text("\(card.others) more running").font(.system(size: 13)).foregroundStyle(.white.opacity(0.65))
    }

    private func choices(_ card: Card, _ question: String) -> some View {
        HStack(spacing: 9) {
            ForEach(card.options, id: \.self) { option in
                let isPick = option == card.recommended
                Button(intent: AnswerIntent(work: card.id, question: question, option: option)) {
                    Text(option).font(.system(size: 16, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.7).multilineTextAlignment(.center)
                        .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(isPick ? .black : .white)
                        .background(isPick ? AnyShapeStyle(Tint.amber) : AnyShapeStyle(.white.opacity(0.17)), in: .capsule)
                }
                .buttonStyle(.plain)
                .accessibilityHint(isPick ? "Recommended" : "")
            }
        }
    }
}
