import Foundation

public enum ThreadMode: String, Codable, CaseIterable, Sendable {
    case ask, review, full
    public var title: String {
        switch self {
        case .ask: "Ask for approval"
        case .review: "Approve for me"
        case .full: "Full Access"
        }
    }

    public var explanation: String {
        switch self {
        case .ask: "You review requests outside the workspace."
        case .review: "Codex reviews eligible requests. Workspace limits stay in place."
        case .full: "Unrestricted file and network access without routine approvals."
        }
    }
}

public enum ThreadProvider: Sendable { case codex, claude }

public extension Work {
    var provider: ThreadProvider? {
        guard let session, let split = session.firstIndex(of: ":"), !session[session.index(after: split)...].isEmpty else { return nil }
        switch session[..<split] {
        case "codex": return .codex
        case "claude": return .claude
        default: return nil
        }
    }
}

/// A read asks the Mac for a one-use offer. A write must refer to that exact offer.
public struct ModeRequest: Codable, Equatable, Sendable {
    public let id: UUID
    public let server: UUID
    public let session: String
    public let date: Date
    public let change: Change?
    public struct Change: Codable, Equatable, Sendable {
        public let offer: UUID
        public let mode: ThreadMode
        public init(offer: UUID, mode: ThreadMode) { self.offer = offer; self.mode = mode }
    }

    public init(server: UUID, session: String, date: Date, change: Change? = nil) {
        id = UUID()
        self.server = server
        self.session = session
        self.date = date
        self.change = change
    }
    public var name: String { "mode-" + id.uuidString }
    public func letter() throws -> Letter { Letter(name, try JSONEncoder().encode(self)) }
}

public struct ModeReply: Codable, Equatable, Sendable {
    public let request: UUID
    public let session: String
    public let mode: ThreadMode?
    public let offer: UUID
    public let expires: Date
    public init(_ request: ModeRequest, mode: ThreadMode?, now: Date) {
        self.request = request.id
        session = request.session
        self.mode = mode
        offer = UUID()
        expires = now + 90
    }
}
