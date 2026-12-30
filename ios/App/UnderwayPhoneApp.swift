import ActivityKit
import SwiftUI
import Synchronization

@main struct UnderwayPhoneApp: App {
    @State private var model = Model()
    // Not tied to a window: a card arriving starts the app without one.
    init() {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["UNDERWAY_PAUSE_PREVIEW"] == "1" { return }
        #endif
        CardWatch.start()
    }

    var body: some Scene {
        WindowGroup { WorkList(model: model).preferredColorScheme(.dark).onOpenURL { tap in Card.link(from: tap).map(model.open) } }
    }
}

/// What this phone has told the Mac. Kept, because each telling says all of it.
actor Told {
    static let shared = Told()
    private let outbox = Outbox(Cloud())
    private var handset = UserDefaults.standard.data(forKey: "handset").flatMap { try? JSONDecoder().decode(Handset.self, from: $0) } ?? Handset()

    /// For the status screen: whether the Mac has this phone's address, and what went wrong last.
    var report: (isTold: Bool, trouble: String?) { get async { (handset.startToken != nil && isTold, await outbox.trouble) } }
    private var isTold = false

    /// Leaves it in iCloud if it is news, or if the last try failed.
    @discardableResult
    func tell(_ change: @Sendable (inout Handset) -> Void = { _ in }) async -> Bool {
        #if DEBUG
        let isTrial = true
        #else
        let isTrial = false
        #endif
        // A TestFlight copy put over one from Xcode, or the other way round: Apple's addresses for one don't work for the other.
        if handset.isTrial != isTrial { (handset.startToken, handset.cardToken, handset.vanished, handset.isTrial) = (nil, nil, nil, isTrial) }
        change(&handset)
        if let body = try? JSONEncoder().encode(handset) { UserDefaults.standard.set(body, forKey: "handset") }
        // Never ask for a card this phone couldn't open.
        guard await hasKey() else { return false }
        isTold = await outbox.leave(handset)
        return isTold
    }

    /// iOS drops the card when the app is updated, and tells nobody. Said here, so the Mac starts a new one.
    func checkAfterUpdate() async {
        // Every install gets a folder of its own.
        let here = Bundle.main.bundleURL.path
        guard UserDefaults.standard.string(forKey: "installed") != here else { return await checkSwipedAway() }
        try? await Task.sleep(for: .seconds(2))
        let isGone = handset.cardToken.map { token in !Activity<CardAttributes>.activities.contains { $0.name == token } } ?? false
        if isGone { guard await tell({ $0.cardToken = nil }) else { return } }
        UserDefaults.standard.set(here, forKey: "installed")
    }

    /// Nobody tells the Mac when a card on a channel is swiped away while the app is asleep, so the app says it when it wakes.
    /// The Mac knows which cards it ended itself.
    private func checkSwipedAway() async {
        guard let name = handset.cardToken, name != handset.vanished else { return }
        try? await Task.sleep(for: .seconds(2))
        guard handset.cardToken == name, !Activity<CardAttributes>.activities.contains(where: { $0.attributes.channel == nil || $0.name == name }) else { return }
        await tell { $0.vanished = name }
    }

    /// The Mac leaves the card's key in iCloud. Fetched here too, since a card can start the app without its window.
    private func hasKey() async -> Bool {
        if CardKey.seal != nil { return true }
        for letter in (try? await Cloud().news()) ?? [] where letter.name == Letter.desk {
            if let desk = letter.read(Desk.self) { CardKey.keep(desk.key) }
        }
        return CardKey.seal != nil
    }
}

/// Tells the Mac where to send the card, and when the person has swiped it away.
enum CardWatch {
    static func start() {
        Task { await Told.shared.checkAfterUpdate() }
        Task {
            for await token in Activity<CardAttributes>.pushToStartTokenUpdates {
                let text = token.hex
                await Told.shared.tell { $0.startToken = text }
            }
        }
        Task {
            for await card in Activity<CardAttributes>.activityUpdates {
                let id = card.id
                if replaced.withLock({ $0.contains(id) }) { continue }
                await endOthers(than: id)
                Task { await tokens(of: id) }
                Task { await end(of: id) }
            }
        }
    }

    /// One card, always the newest. Marked first, so its leaving isn't taken for the person's wish.
    private static func endOthers(than id: String) async {
        let old = Activity<CardAttributes>.activities.filter { $0.id != id }.map(\.id)
        replaced.withLock { $0.formUnion(old) }
        for id in old { await Activity<CardAttributes>.activities.first { $0.id == id }?.end(nil, dismissalPolicy: .immediate) }
    }
    private static let replaced = Mutex<Set<String>>([])

    private static func tokens(of id: String) async {
        guard let card = Activity<CardAttributes>.activities.first(where: { $0.id == id }) else { return }
        if let channel = card.attributes.channel { return _ = await Told.shared.tell { $0.cardToken = channel } }
        for await token in card.pushTokenUpdates {
            let text = token.hex
            await Told.shared.tell { $0.cardToken = text }
        }
    }

    private static func end(of id: String) async {
        guard let card = Activity<CardAttributes>.activities.first(where: { $0.id == id }) else { return }
        for await state in card.activityStateUpdates where state == .dismissed {
            if !replaced.withLock({ $0.contains(id) }), let text = card.name { await Told.shared.tell { $0.vanished = text } }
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

private extension Activity<CardAttributes> {
    /// How the phone and the Mac both know it.
    var name: String? { attributes.channel ?? pushToken?.hex }
}
private extension Data { var hex: String { map { String(format: "%02x", $0) }.joined() } }
