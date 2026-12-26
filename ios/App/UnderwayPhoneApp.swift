import ActivityKit
import SwiftUI

@main struct UnderwayPhoneApp: App {
    @State private var desk = Desk()
    // Not tied to a window: a card arriving starts the app without one.
    init() { CardWatch.start() }

    var body: some Scene {
        WindowGroup {
            WorkList(desk: desk)
                .preferredColorScheme(.dark)
                .onOpenURL { desk.connect($0) }
        }
    }
}

/// Tells the Mac where to send the card, and when the person has swiped it away.
enum CardWatch {
    static func start() {
        Task {
            for await token in Activity<CardAttributes>.pushToStartTokenUpdates { await tell(start: token.hex) }
        }
        Task {
            for await card in Activity<CardAttributes>.activityUpdates {
                let id = card.id
                Task { await tokens(of: id) }
                Task { await end(of: id) }
            }
        }
    }

    /// Everything the Mac needs, as it stands. A phone out of reach catches up when the app is next open.
    static func tellAll() async {
        await tell(start: Activity<CardAttributes>.pushToStartToken?.hex,
                   card: Activity<CardAttributes>.activities.last { $0.activityState == .active || $0.activityState == .stale }?.pushToken?.hex)
    }

    #if DEBUG
    /// The simulator gets no pushes, so with -localCard the open app keeps the card up to date itself.
    static func draw(_ work: [Work]) async {
        guard ProcessInfo.processInfo.arguments.contains("-localCard"), let mac = Mac.paired else { return }
        let old = Activity<CardAttributes>.activities.first?.content.state.card
        guard let card = Card(work, now: Date()), card != old, let box = try? mac.seal.close(card, .card) else { return }
        if let activity = Activity<CardAttributes>.activities.first { await activity.update(.init(state: .init(box: box), staleDate: nil)) }
        else { _ = try? Activity.request(attributes: CardAttributes(), content: .init(state: .init(box: box), staleDate: nil)) }
    }
    #endif

    private static func tell(start: String? = nil, card: String? = nil) async {
        #if DEBUG
        let isTrial = true
        #else
        let isTrial = false
        #endif
        // The phone may only just be finding its network again.
        for wait in [0, 2, 6] {
            try? await Task.sleep(for: .seconds(wait))
            guard let mac = Mac.paired else { return }
            if (try? await mac.say(.register(start: start, card: card, isTrial: isTrial))) != nil { return }
        }
    }

    private static func tokens(of id: String) async {
        guard let card = Activity<CardAttributes>.activities.first(where: { $0.id == id }) else { return }
        for await token in card.pushTokenUpdates { await tell(card: token.hex) }
    }

    private static func end(of id: String) async {
        guard let card = Activity<CardAttributes>.activities.first(where: { $0.id == id }) else { return }
        for await state in card.activityStateUpdates where state == .dismissed {
            if let token = card.pushToken?.hex { _ = try? await Mac.paired?.say(.vanished(card: token)) }
            return
        }
    }
}

private extension Data { var hex: String { map { String(format: "%02x", $0) }.joined() } }
