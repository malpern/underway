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
        let board = Board(store: store)
        self.board = board
        island = IslandController(board: board)
        board.watch()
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
