import ActivityKit
import SwiftUI

@main struct UnderwayPhoneApp: App {
    @State private var model = Model()
    // Not tied to a window: a card arriving starts the app without one.
    init() { CardWatch.start() }

    var body: some Scene {
        WindowGroup { WorkList(model: model).preferredColorScheme(.dark) }
    }
}

/// What this phone has told the Mac. Kept, because each telling says all of it.
actor Told {
    static let shared = Told()
    private let cloud = Cloud()
    private var handset = UserDefaults.standard.data(forKey: "handset").flatMap { try? JSONDecoder().decode(Handset.self, from: $0) } ?? Handset()
    private var isLate = true

    /// Leaves it in iCloud if it is news, or if the last try failed.
    @discardableResult
    func tell(_ change: @Sendable (inout Handset) -> Void = { _ in }) async -> Bool {
        let old = handset
        change(&handset)
        #if DEBUG
        handset.isTrial = true
        #else
        handset.isTrial = false
        #endif
        guard handset != old || isLate, let body = try? JSONEncoder().encode(handset) else { return true }
        UserDefaults.standard.set(body, forKey: "handset")
        isLate = true
        // The phone may only just be finding its network again.
        for wait in [0, 2, 6] {
            try? await Task.sleep(for: .seconds(wait))
            if (try? await cloud.leave(Letter(Letter.handset, body))) != nil { isLate = false; return true }
        }
        return false
    }
}

/// Tells the Mac where to send the card, and when the person has swiped it away.
enum CardWatch {
    static func start() {
        Task {
            for await token in Activity<CardAttributes>.pushToStartTokenUpdates {
                let text = token.hex
                await Told.shared.tell { $0.startToken = text }
            }
        }
        Task {
            for await card in Activity<CardAttributes>.activityUpdates {
                let id = card.id
                Task { await tokens(of: id) }
                Task { await end(of: id) }
            }
        }
    }

    private static func tokens(of id: String) async {
        guard let card = Activity<CardAttributes>.activities.first(where: { $0.id == id }) else { return }
        for await token in card.pushTokenUpdates {
            let text = token.hex
            await Told.shared.tell { $0.cardToken = text }
        }
    }

    private static func end(of id: String) async {
        guard let card = Activity<CardAttributes>.activities.first(where: { $0.id == id }) else { return }
        for await state in card.activityStateUpdates where state == .dismissed {
            if let text = card.pushToken?.hex { await Told.shared.tell { $0.vanished = text } }
            return
        }
    }

    #if DEBUG
    /// The simulator gets no pushes, so with -localCard the open app keeps the card up to date itself.
    static func draw(_ work: [Work]) async {
        guard ProcessInfo.processInfo.arguments.contains("-localCard"), let seal = CardKey.seal else { return }
        let old = Activity<CardAttributes>.activities.first?.content.state.card
        guard let card = Card(work, now: Date()), card != old, let box = try? seal.close(card) else { return }
        if let activity = Activity<CardAttributes>.activities.first { await activity.update(.init(state: .init(box: box), staleDate: nil)) }
        else { _ = try? Activity.request(attributes: CardAttributes(), content: .init(state: .init(box: box), staleDate: nil)) }
    }
    #endif
}

private extension Data { var hex: String { map { String(format: "%02x", $0) }.joined() } }
