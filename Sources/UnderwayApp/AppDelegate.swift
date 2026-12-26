import AppKit
import UnderwayCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var board: Board?
    private var island: IslandController?
    private var phone: PhoneLink?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let store = Store(folder: Store.standardFolder())
        let board = Board(store: store)
        self.board = board
        island = IslandController(board: board)
        board.watch()
        if Cloud.isAvailable, let setup = PhoneLink.setup() {
            phone = PhoneLink(setup, board: board, store: store, mail: Cloud())
            phone?.start()
            // iCloud's quiet word that the phone left something.
            NSApp.registerForRemoteNotifications()
        }
    }

    func application(_ application: NSApplication, didReceiveRemoteNotification userInfo: [String: Any]) { Task { await phone?.look() } }

    /// Opening the app by hand has to show something, even with no work running.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if board?.work.isEmpty != false { About.show() }
        return false
    }
}
