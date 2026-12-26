import AppKit
import UnderwayCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var board: Board?
    private var island: IslandController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let board = Board(store: Store(folder: Store.standardFolder()))
        self.board = board
        island = IslandController(board: board)
        board.watch()
    }

    /// Opening the app by hand has to show something, even with no work running.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if board?.work.isEmpty != false { About.show() }
        return false
    }
}
