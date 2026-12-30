import AppKit
import os
import UnderwayCore

let herdLog = Logger(subsystem: "com.malpern.Underway", category: "herd")

/// Asks Little Herd on this Mac what every agent on every machine is doing. It answers from memory, so asking is cheap.
@MainActor
final class HerdLink {
    private static let app = "com.malpern.LittleHerd"
    private let board: Board
    private var watch = HerdWatch()
    private let conversations = Conversations()
    /// The last thing logged, so a day of the same is one line.
    private var said = ""

    init(board: Board) { self.board = board }

    func start() {
        Task { [weak self] in
            while let self {
                await self.look()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func look() async {
        if let request = Self.request() {
            do {
                let (data, reply) = try await URLSession.shared.data(for: request)
                let status = (reply as? HTTPURLResponse)?.statusCode ?? 0
                guard status == 200 else { throw URLError(.badServerResponse, userInfo: [NSLocalizedDescriptionKey: "It said \(status)"]) }
                try watch.hear(data, now: Date())
                say("Little Herd answers")
            } catch {
                watch.miss(now: Date())
                say("Little Herd doesn't answer: \(error.localizedDescription)")
            }
        } else {
            watch.forget()
            say("Little Herd isn't watching from this Mac")
        }
        board.see(watch, await conversations.all(), rehearsals: HandoffRehearsal.local())
        board.monitorCapacity(watcherUpdated: watch.watcherUpdated)
    }

    private func say(_ news: String) {
        guard news != said else { return }
        said = news
        herdLog.notice("\(news, privacy: .public)")
    }

    /// Nil when Little Herd isn't the one watching from this Mac. Its code is read each time, because it can be changed there.
    /// It takes the code only from this Mac or over Tailscale, so it is never sent anywhere else.
    private static func request() -> URLRequest? {
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) != nil, let settings = UserDefaults(suiteName: app), settings.bool(forKey: "watchesHerd"),
              let code = settings.string(forKey: "herdPairingCode"), !code.isEmpty else { return nil }
        let port = settings.integer(forKey: "herdServerPort")
        guard let url = URL(string: "http://127.0.0.1:\(1...65535 ~= port ? port : 7841)/herd") else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
        request.setValue("Bearer \(code)", forHTTPHeaderField: "Authorization")
        return request
    }
}
