import AppKit
import UnderwayCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var board: Board?
    private var island: IslandController?
    private var phone: PhoneLink?
    private var herd: HerdLink?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let store = Store(folder: Store.standardFolder())
        let ledger = URL.homeDirectory.appending(path: ".local/state/little-herd-sim/assignments.json")
        let board = Board(store: store, simulatorFile: ProcessInfo.processInfo.environment["UNDERWAY_HOME"] == nil
            ? ledger : store.folder.appending(path: ".assignments"))
        self.board = board
        island = IslandController(board: board)
        board.watch()
        #if DEBUG
        if ProcessInfo.processInfo.environment["UNDERWAY_PAUSE_PREVIEW"] == "1",
           ProcessInfo.processInfo.environment["UNDERWAY_HOME"] != nil {
            let stamp = (Date() - 240).ISO8601Format()
            let rows = ["Unit conversion", "Export layout"].enumerated().map { index, title in
                ["id": "claude:" + UUID().uuidString.lowercased(), "title": title, "provider": "claude",
                 "state": "waiting", "pauseReason": "usage", "updatedAt": stamp]
            }
            let machine: [String: Any] = ["isWatcher": true, "state": "live", "shortName": "Local", "sessions": rows]
            var watch = HerdWatch()
            if let data = try? JSONSerialization.data(withJSONObject: ["machines": [machine]]) {
                try? watch.hear(data, now: Date())
                board.see(watch)
                if ProcessInfo.processInfo.environment["CONTINUITY_PREVIEW"] == "1" { board.showSampleOffer() }
                board.openByHand()
            }
            return
        }
        #endif
        board.feedback.open(store.folder.appending(path: ".feedback"))
        board.feedback.deliver = { await FeedbackDelivery.send($0, store: store) }
        Task {
            while !Task.isCancelled {
                await board.feedback.flush()
                try? await Task.sleep(for: .seconds(30))
            }
        }
        herd = HerdLink(board: board)
        herd?.start()
        // The same as the menu's switch, for setting it from a script: open -a Underway --args --open-at-login
        if CommandLine.arguments.contains("--open-at-login") { Login.set(true) }
        if Cloud.isAvailable, let setup = PhoneLink.setup() {
            phone = PhoneLink(setup, board: board, store: store, mail: Cloud())
            phone?.start()
            // iCloud's quiet word that the phone left something.
            NSApp.registerForRemoteNotifications()
        }
    }

    func application(_ application: NSApplication, didReceiveRemoteNotification userInfo: [String: Any]) {
        phoneLog.notice("Nudged by iCloud")
        Task { await phone?.look() }
    }
    func application(_ application: NSApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) { phoneLog.notice("iCloud will say when the phone has news") }

    func application(_ application: NSApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        phoneLog.error("iCloud can't say when the phone has news, so it is asked now and then: \(error, privacy: .public)")
    }

    /// Opening the app by hand has to show something, even with no work running.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if board?.isEmpty != false { About.show() }
        return false
    }
}
