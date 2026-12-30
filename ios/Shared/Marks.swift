import SwiftUI

/// The ring, or the badge that takes its place. Still on the phone: iOS doesn't let a card pulse.
struct Mark: View {
    let state: Work.State
    let steps: Int
    let step: Int
    let size: CGFloat
    var isYourTurn = false
    var isApproval = false
    var isPaused = false

    var body: some View {
        Group {
            switch state {
            case .needsYou where isApproval: badge("shield.fill", Tint.amber)
            case .needsYou: badge("questionmark", Tint.amber)
            case .stuck: badge("exclamationmark", Tint.amber)
            case .done: badge("checkmark", Tint.green)
            case .working where isPaused: badge("pause.fill", .white.opacity(0.24), .white.opacity(0.9))
            case .working where isYourTurn: badge("bubble.left.fill", .white.opacity(0.24), .white.opacity(0.9))
            case .working: ring
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func badge(_ symbol: String, _ color: Color, _ ink: Color = .black) -> some View {
        Circle().fill(color).overlay { Image(systemName: symbol).font(.system(size: size * (ink == .black ? 0.5 : 0.44), weight: .bold)).foregroundStyle(ink) }
    }

    private var ring: some View {
        let width = size * 0.13, count = max(1, steps), parts = min(count, 12)
        let position = steps == 0 ? 0 : count > 12 ? step * parts / count : step
        return ZStack {
            ForEach(0..<parts, id: \.self) { index in
                Arc(index: index, count: parts, isOpenEnded: steps == 0).stroke(style: .init(lineWidth: width, lineCap: .round))
                    .foregroundStyle(.white.opacity(index < position ? 1 : index == position ? 0.6 : 0.2))
            }
        }
        .padding(width / 2)
    }
}

struct StepBar: View {
    let steps: [String]
    let step: Int

    var body: some View {
        HStack(alignment: .top, spacing: 5) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, name in
                VStack(alignment: .leading, spacing: 5) {
                    Capsule().fill(.white.opacity(index < step ? 1 : index == step ? 0.6 : 0.2)).frame(height: 6)
                    // Past five there is no room for the names.
                    if steps.count <= 5 {
                        Text(name).font(.system(size: 13, weight: index == step ? .semibold : .regular))
                            .foregroundStyle(.white.opacity(index == step ? 1 : 0.6)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(min(step + 1, steps.count)) of \(steps.count)\(steps.indices.contains(step) ? ", \(steps[step])" : "")")
    }
}

extension Card {
    var hasClock: Bool {
        state == .working && request == nil && isPaused != true && isYourTurn != true &&
            isCompacting != true && (estimatedFinish != nil || estimating == true)
    }
}

/// The system drives this interval even while Underway is suspended. It stops at zero.
struct CardCountdown: View {
    enum Size { case full, compact, minimal }
    let card: Card
    let size: Size

    var body: some View {
        if let end = card.estimatedFinish, end > Date(), end > card.started {
            let hours = end.timeIntervalSinceNow >= 3600
            Group {
                if size == .minimal {
                    Text(timerInterval: card.started...end, countsDown: true, showsHours: hours)
                } else {
                    Text("~\(timerInterval: card.started...end, countsDown: true, showsHours: hours)")
                }
            }
            .multilineTextAlignment(size == .minimal ? .center : .trailing)
            .frame(width: size == .minimal ? 34 : hours ? 70 : 54)
            .accessibilityLabel("Estimated time remaining for \(card.title)")
            .accessibilityValue(Text(timerInterval: card.started...end, countsDown: true, showsHours: hours))
            .font(.system(size: size == .minimal ? 11 : size == .compact ? 13 : 15, weight: .medium))
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.62)
        } else {
            Text(size == .full ? "Estimating…" : "…").font(.caption).lineLimit(1)
                .accessibilityLabel("Estimating time remaining for \(card.title)")
        }
    }
}
