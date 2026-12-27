import Foundation

/// Whether work can reach this phone's Lock Screen, and the first thing in the way.
public struct Health: Equatable, Sendable {
    public enum Cloud: Sendable { case looking, fine, noAccount, offline }
    public enum Showing: Sendable { case none, hidden, card }

    public var cloud = Cloud.looking
    public var hasMac = false
    public var isAllowed = true
    /// The Mac has been told where to send the card.
    public var isTold = false
    public var showing = Showing.none
    /// What the card itself said the last time it was drawn. Nil before the first.
    public var opened: Bool?
    public var isBusy = false
    public init() {}

    public var isFine: Bool { fault == nil && cloud == .fine }

    public var advice: String {
        if let fault { return fault }
        if cloud == .looking { return "Checking…" }
        return switch showing {
        case .card: "Everything works. Your work is on the Lock Screen."
        case .hidden: "Everything works. You put the card away for today."
        case .none: isBusy ? "The card is on its way. It can take a minute." : "Everything works. The card appears when an agent starts something."
        }
    }

    /// In the order a person would have to fix them.
    private var fault: String? {
        switch cloud {
        case .noAccount: return "Sign in to iCloud on this iPhone, with the same Apple Account as your Mac."
        case .offline: return "This iPhone can’t reach iCloud. Check its connection."
        case .looking: return nil
        case .fine: break
        }
        if !hasMac { return "Open Underway on your Mac. Nothing has come from it yet." }
        if !isAllowed { return "Live Activities are off for Underway, so the card can’t appear. Turn them on in Settings." }
        if !isTold { return "Your Mac doesn’t know how to reach this iPhone yet. Keep Underway open for a moment." }
        if showing == .card, opened == false { return "The card is there but can’t be read. Put it away and show it again from the menu." }
        return nil
    }
}
