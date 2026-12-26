import AppKit
import Observation
import SwiftUI

/// Sizes shared by the window and the drawing.
@MainActor @Observable
final class IslandLayout {
    var notch: CGSize?
    var bar: CGFloat = 30
    var openHeight: CGFloat = 120
    /// How far from the middle it was dragged.
    var offset = CGFloat(UserDefaults.standard.double(forKey: "offset")) { didSet { UserDefaults.standard.set(Double(offset), forKey: "offset") } }
    /// How far it can go and still open fully on screen.
    var reach: CGFloat = 0
    static let openWidth: CGFloat = 372
    static let shadow: CGFloat = 36

    /// The black shape at rest: beside the notch where there is one, otherwise a small tab.
    var rest: CGSize { CGSize(width: (notch?.width ?? 0) + (notch == nil ? 118 : 176), height: notch?.height ?? bar) }
    var topInset: CGFloat { notch?.height ?? 6 }
}

@MainActor
final class IslandController {
    private final class Panel: NSPanel {
        /// Takes the keyboard only when it was opened from the keyboard, and never takes the app's place.
        var wantsKeys = false
        var onKey: ((NSEvent) -> Bool)?
        override var canBecomeKey: Bool { wantsKeys }
        override var canBecomeMain: Bool { false }
        override func keyDown(with event: NSEvent) { if onKey?(event) != true { super.keyDown(with: event) } }
    }

    private final class Host: NSHostingView<IslandView> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    /// Holds the drawing at one size, by the middle of its top edge, while the window
    /// changes around it. So a resize never moves what is drawn. Also follows the
    /// pointer without being the active app.
    private final class Stage: NSView {
        let host: Host
        var onPointer: ((CGPoint?) -> Void)?

        init(_ host: Host) {
            self.host = host
            super.init(frame: .zero)
            addSubview(host)
        }
        required init?(coder: NSCoder) { fatalError("not used") }

        override func setFrameSize(_ size: NSSize) {
            super.setFrameSize(size)
            let fixed = CGSize(width: IslandLayout.openWidth + 2 * IslandLayout.shadow, height: 1200)
            host.frame = CGRect(x: (size.width - fixed.width) / 2, y: size.height - fixed.height, width: fixed.width, height: fixed.height)
        }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .mouseMoved, .inVisibleRect], owner: self))
        }
        override func mouseEntered(with event: NSEvent) { onPointer?(event.locationInWindow) }
        override func mouseMoved(with event: NSEvent) { onPointer?(event.locationInWindow) }
        override func mouseExited(with event: NSEvent) { onPointer?(nil) }
    }

    private let board: Board
    private let layout = IslandLayout()
    private let panel: Panel
    private var shrink: Task<Void, Never>?
    private var following: Task<Void, Never>?
    private var shortcut: Shortcut?

    init(board: Board) {
        self.board = board
        panel = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .init(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.setAccessibilityLabel("Underway")
        let host = Host(rootView: IslandView(board: board, layout: layout))
        host.sizingOptions = []
        let stage = Stage(host)
        stage.onPointer = { [weak self] point in self?.pointer(at: point) }
        panel.contentView = stage
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.place() }
        }
        panel.onKey = { [board] event in
            if event.keyCode == 53 { board.closeByKey(); return true }
            return event.charactersIgnoringModifiers.flatMap(Int.init).map(board.press) ?? false
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main) { [board] _ in
            MainActor.assumeIsolated { board.closeByKey() }
        }
        shortcut = Shortcut { [board] in board.toggleByKey() }
        follow()
    }

    /// The window is resized in the same moment as the change, before the drawing moves.
    private func follow() {
        following = Task { [weak self, board, layout] in
            for await _ in Observations({ (board.isOpen, board.work.isEmpty, layout.openHeight, layout.offset, board.keyed != nil) }) {
                guard let self else { return }
                self.place()
            }
        }
    }

    private func pointer(at point: CGPoint?) {
        guard let point else { return board.pointer(inside: false) }
        let size = board.isOpen ? CGSize(width: IslandLayout.openWidth, height: layout.openHeight) : layout.rest
        let frame = panel.frame
        let shape = CGRect(x: (frame.width - size.width) / 2, y: frame.height - size.height, width: size.width, height: size.height)
        board.pointer(inside: shape.insetBy(dx: -2, dy: -2).contains(point))
    }

    /// Lays it out as if there were a notch, for trying that on a screen without one: UNDERWAY_NOTCH=185x32
    private static let trialNotch: CGSize? = {
        let sides = (ProcessInfo.processInfo.environment["UNDERWAY_NOTCH"] ?? "").split(separator: "x").compactMap { Double($0) }
        return sides.count == 2 ? CGSize(width: sides[0], height: sides[1]) : nil
    }()

    private func place() {
        // The screen with a notch if there is one, else the one with the menu bar.
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.screens.first else { return }
        if screen.safeAreaInsets.top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            layout.notch = CGSize(width: right.minX - left.maxX, height: screen.safeAreaInsets.top)
        } else if let trial = Self.trialNotch {
            layout.notch = trial
        } else {
            layout.notch = nil
            layout.bar = max(24, min(40, screen.frame.maxY - screen.visibleFrame.maxY))
        }
        layout.reach = max(0, screen.frame.width / 2 - IslandLayout.openWidth / 2 - 8)
        shrink?.cancel()
        guard !board.work.isEmpty else {
            shrink = Task { [panel] in
                try? await Task.sleep(for: .milliseconds(400))
                if !Task.isCancelled { panel.orderOut(nil) }
            }
            return
        }
        if board.isOpen {
            let size = CGSize(width: IslandLayout.openWidth + 2 * IslandLayout.shadow, height: layout.openHeight + IslandLayout.shadow)
            // Grow at once, shrink only after the drawing has.
            setFrame(CGSize(width: size.width, height: max(size.height, panel.isVisible ? panel.frame.height : 0)), on: screen)
            shrink = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(480))
                guard !Task.isCancelled, let self, self.board.isOpen else { return }
                self.setFrame(size, on: screen)
            }
        } else if panel.isVisible, panel.frame.height > layout.rest.height + 1 {
            // At rest the window is only as big as the island, so it never takes a click meant for something else.
            shrink = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(480))
                guard !Task.isCancelled, let self, !self.board.isOpen else { return }
                self.setFrame(self.layout.rest, on: screen)
            }
        } else {
            setFrame(layout.rest, on: screen)
        }
        if !panel.isVisible { panel.orderFrontRegardless() }
        let wantsKeys = board.keyed != nil
        if wantsKeys != panel.wantsKeys {
            panel.wantsKeys = wantsKeys
            if wantsKeys { panel.makeKey() } else if panel.isKeyWindow {
                // Ordering out and back is what hands the keyboard to the app in front.
                panel.orderOut(nil)
                panel.orderFrontRegardless()
            }
        }
    }

    private func setFrame(_ size: CGSize, on screen: NSScreen) {
        // Beside a notch there is one right place. Elsewhere it stays where it was dragged.
        let middle = screen.frame.midX + (layout.notch != nil ? 0 : min(max(layout.offset, -layout.reach), layout.reach))
        let frame = CGRect(x: (middle - size.width / 2).rounded(), y: screen.frame.maxY - size.height, width: size.width, height: size.height)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }
}
