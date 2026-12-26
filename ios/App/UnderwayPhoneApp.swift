import ActivityKit
import SwiftUI

@main struct UnderwayPhoneApp: App {
    var body: some Scene {
        WindowGroup {
            Text("Underway").task { await Tokens.watch() }
        }
    }
}

enum Tokens {
    /// Trial only: leaves what the tests need in Documents.
    static func note(_ name: String, _ text: String) {
        try? Data(text.utf8).write(to: URL.documentsDirectory.appending(path: name))
    }
    static func watch() async {
        note("enabled", "\(ActivityAuthorizationInfo().areActivitiesEnabled)")
        async let starts: Void = {
            for await token in Activity<CardAttributes>.pushToStartTokenUpdates { note("start-token", token.map { String(format: "%02x", $0) }.joined()) }
        }()
        async let cards: Void = {
            for await card in Activity<CardAttributes>.activityUpdates {
                let id = card.id
                Task { await tokens(of: id) }
                Task { await states(of: id) }
            }
        }()
        _ = await (starts, cards)
    }
    private static func tokens(of id: String) async {
        guard let card = Activity<CardAttributes>.activities.first(where: { $0.id == id }) else { return }
        for await token in card.pushTokenUpdates { note("update-token", token.map { String(format: "%02x", $0) }.joined()) }
    }
    private static func states(of id: String) async {
        guard let card = Activity<CardAttributes>.activities.first(where: { $0.id == id }) else { return }
        for await state in card.activityStateUpdates { note("state", "\(state) \(Date())") }
    }
}
