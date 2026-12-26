import AppKit
import UnderwayCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var board: Board?
    private var island: IslandController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let store = Store(folder: Store.standardFolder())
        let board = Board(store: store)
        self.board = board
        island = IslandController(board: board)
        board.watch()
        Pairing.link = PhoneLink(board: board, store: store)
    }

    /// Opening the app by hand has to show something, even with no work running.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if board?.work.isEmpty != false { About.show() }
        return false
    }
}
