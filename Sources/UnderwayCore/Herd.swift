import Foundation

// Little Herd (https://github.com/malpern/little-herd) already knows every Claude and Codex conversation on every
// machine. Its server on this Mac says so, and this turns the answer into work to show.

/// The part of Little Herd's answer used here. Anything else in it may change freely.
struct Herd: Decodable, Sendable {
    struct Machine: Decodable, Sendable {
        var shortName: String
        /// The Mac that answers, which is this one.
        var isWatcher: Bool
        var state: String
        var sessions: [Session]
    }
    struct Session: Decodable, Sendable {
        var id: String
        var provider: String
        /// `active`, `waiting`, `completed` or `stalled`.
        var state: String
        var title: String
        var updatedAt: Date
        var activity: String?
    }
    var machines: [Machine]

    init(_ data: Data) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self = try decoder.decode(Herd.self, from: data)
    }
}

/// Turns one answer after another into work: what runs, and what stopped and waits for the person.
public struct HerdWatch: Sendable {
    /// An agent that stopped is mentioned for this long. After that the person knows, or doesn't mind.
    static let turn: TimeInterval = 3600
    /// One missed answer is nothing. After this long, old news would pass for new.
    static let patience: TimeInterval = 60

    public private(set) var work: [Work] = []
    /// It used to answer and doesn't now. Said, because an empty list would look like nobody is working.
    public private(set) var isLost = false
    private var heard: Date?
    /// When each running agent was first seen running.
    private var began: [String: Date] = [:]

    public init() {}

    public mutating func hear(_ data: Data, now: Date) throws {
        let herd = try Herd(data)
        var running: [String: Date] = [:]
        work = herd.machines.filter { $0.state == "live" }.flatMap { machine in
            machine.sessions.compactMap { session -> Work? in
                let isRunning = session.state == "active"
                guard isRunning || (session.state == "waiting" && now.timeIntervalSince(session.updatedAt) < Self.turn) else { return nil }
                if isRunning { running[session.id] = began[session.id] ?? (heard == nil ? session.updatedAt : now) }
                var work = Work(id: session.id, title: session.title, agent: session.provider.capitalized, steps: [], step: 0, line: session.activity ?? "",
                                state: .working, question: nil, started: running[session.id] ?? session.updatedAt, updated: session.updatedAt)
                work.session = session.id
                work.place = machine.isWatcher ? nil : machine.shortName.prefix(1).uppercased() + machine.shortName.dropFirst()
                work.isYourTurn = isRunning ? nil : true
                return work
            }
        }
        (began, heard, isLost) = (running, now, false)
    }

    /// No answer, or one that makes no sense.
    public mutating func miss(now: Date) {
        guard let heard, now.timeIntervalSince(heard) >= Self.patience else { return }
        (work, began, isLost) = ([], [:], true)
    }

    /// Little Herd isn't in use on this Mac, so there is nothing to miss.
    public mutating func forget() { self = HerdWatch() }
}

public extension Work {
    /// What agents report themselves, and what Little Herd sees, each piece once. An agent's own words, steps and
    /// questions come first. Little Herd knows better whether it is still going.
    static func together(_ reported: [Work], _ seen: [Work], now: Date) -> [Work] {
        let known = Dictionary(seen.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var covered: Set<String> = []
        let own = reported.map { work -> Work in
            guard let id = work.session, let agent = known[id] else { return work }
            // Finished work says it all, unless its agent has moved on to something else.
            if work.state != .done || !agent.isRunning { covered.insert(id) }
            guard work.state == .working else { return work }
            var work = work
            work.place = agent.place
            work.isYourTurn = agent.isYourTurn
            if work.isSilent(at: now), agent.updated > work.updated { (work.line, work.updated) = (agent.line, agent.updated) }
            return work
        }
        return inOrder(own + seen.filter { !covered.contains($0.id) })
    }
}
