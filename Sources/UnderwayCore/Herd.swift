import Foundation

// Little Herd (https://github.com/malpern/little-herd) already knows every Claude and Codex conversation on every
// machine. Its server on this Mac says so, and this turns the answer into work to show.

/// The part of Little Herd's answer used here. Anything else in it may change freely.
struct Herd: Decodable, Sendable {
    struct Machine: Decodable, Sendable {
        var shortName: String
        /// The Mac that answers, which is this one.
        var isWatcher: Bool
        var lastUpdated: Date?
        var state: String
        var sessions: [Session]
        var retiredSessions: [String]?
    }
    struct Session: Decodable, Sendable {
        var id: String
        var provider: String
        /// `active`, `waiting`, `completed` or `stalled`.
        var state: String
        var title: String
        var updatedAt: Date
        var activity: String?
        /// Set when it can't go on until the person answers: what it wants.
        var needs: String?
        /// When the person last asked it for something.
        var askedAt: Date?
        /// What claude.ai calls it. Since 0.1.109.
        var workingDirectory: String?
        var remoteID: String?
        var pauseReason: String?
        var pauseReset: Date?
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
    /// A clock survives a silence this long. After a longer one it may well be another turn.
    static let memory: TimeInterval = 600

    /// Only a fresh prompt proves work resumed. Tool output can arrive after a block.
    public private(set) var prompts: [String: Date] = [:]
    public private(set) var retired: Set<String> = []
    public private(set) var inactive: [String: Date] = [:]
    public private(set) var work: [Work] = []
    /// It should answer and doesn't. Said, because an empty list would look like nobody is working.
    public private(set) var isLost = false
    public private(set) var watcherUpdated: Date?
    public private(set) var localDirectories: [String: String] = [:]
    private var hasHeard = false
    /// Since when it hasn't answered.
    private var silent: Date?
    /// When each running agent was first seen running, and last.
    private var turns: [String: (began: Date, seen: Date)] = [:]

    public init() {}

    public mutating func hear(_ data: Data, now: Date) throws {
        let live = try Herd(data).machines.filter { $0.state == "live" }
        localDirectories = [:]
        watcherUpdated = live.first(where: { $0.isWatcher })?.lastUpdated
        let counts = Dictionary(grouping: live.flatMap(\.sessions), by: \.id)
        for machine in live where machine.isWatcher {
            for session in machine.sessions where session.needs == nil && ["active", "waiting"].contains(session.state) {
                guard counts[session.id]?.count == 1, let path = session.workingDirectory,
                      path.hasPrefix("/"), !path.contains("\0"),
                      ["claude", "codex"].contains(session.provider),
                      session.id.hasPrefix(session.provider + ":"),
                      UUID(uuidString: String(session.id.dropFirst(session.provider.count + 1))) != nil else { continue }
                localDirectories[session.id] = path
            }
        }
        prompts = Dictionary(live.flatMap(\.sessions).compactMap { session in
            session.askedAt.map { (session.id, $0) }
        }, uniquingKeysWith: max)
        let old = turns
        // What a machine out of reach was doing is remembered for a while. What a machine in reach says has ended is forgotten below.
        turns = old.filter { now.timeIntervalSince($0.value.seen) < Self.memory }
        var found: [String: Work] = [:]
        for machine in live {
            for session in machine.sessions {
                let isRunning = session.state == "active"
                let needs = session.state == "waiting" ? session.needs : nil
                let paused = session.state == "waiting" && needs == nil &&
                    (session.pauseReason == "usage" || session.pauseReason == "context") &&
                    (session.askedAt ?? .distantPast) <= session.updatedAt
                guard paused || isRunning || needs != nil || (session.state == "waiting" && now.timeIntervalSince(session.updatedAt) < Self.turn) else { continue }
                // One conversation can be in two files, or on two machines after a move. The one still going is the real one.
                if let other = found[session.id], (other.isYourTurn == true ? 0 : 1, other.updated) >= (isRunning || needs != nil ? 1 : 0, session.updatedAt) { continue }
                let began = needs != nil ? session.updatedAt : isRunning ? session.askedAt ?? turns[session.id]?.began ?? (hasHeard ? now : session.updatedAt) : session.updatedAt
                var work = Work(id: session.id, title: session.title, agent: session.provider.capitalized, steps: [], step: 0, line: needs ?? session.activity ?? "",
                                state: needs == nil ? .working : .needsYou, question: nil, started: began, updated: session.updatedAt)
                work.session = session.id
                work.link = session.remoteID.flatMap(Work.claude)
                work.place = machine.isWatcher ? nil : machine.shortName.prefix(1).uppercased() + machine.shortName.dropFirst()
                work.isYourTurn = isRunning || needs != nil ? nil : true
                if paused {
                    work.pauseReason = session.pauseReason
                    work.pauseReset = session.pauseReset
                }
                found[session.id] = work
            }
        }
        for session in live.flatMap(\.sessions) where found[session.id]?.isRunning != true { turns[session.id] = nil }
        for work in found.values where work.isRunning { turns[work.id] = (work.started, now) }
        // Never infer closure from a missing row. Older watchers omit retired IDs,
        // and a live copy on a new machine wins over an archived source.
        retired = Set(live.flatMap { $0.retiredSessions ?? [] }).subtracting(found.keys)
        inactive = Dictionary(live.flatMap(\.sessions).compactMap { session -> (String, Date)? in
            guard found[session.id] == nil, ["stalled", "completed", "waiting"].contains(session.state)
                else { return nil }
            return (session.id, session.updatedAt)
        }, uniquingKeysWith: max)
        work = Work.inOrder(Array(found.values), now: now)
        (hasHeard, silent, isLost) = (true, nil, false)
    }

    /// No answer, or one that makes no sense.
    public mutating func miss(now: Date) {
        localDirectories = [:]
        silent = silent ?? now
        guard let silent, now.timeIntervalSince(silent) >= Self.patience else { return }
        (work, prompts, isLost) = ([], [:], true)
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
            // A dismissible blocker cannot stand in for a pending permission.
            if work.state == .stuck && agent.state == .needsYou { return work }
            // Finished work says it all, unless its agent has moved on to something else.
            if work.state != .done || (agent.isYourTurn == true && agent.updated <= work.updated) { covered.insert(id) }
            var work = work
            (work.place, work.link) = (agent.place, agent.link ?? work.link)
            guard work.state == .working else { return work }
            // Its own steps stay, under what it is stopped on.
            if agent.state == .needsYou {
                // A past answer stays in Store for the CLI, never on a new request.
                work.question = nil
                (work.state, work.line, work.started) = (.needsYou, agent.line, agent.started)
            }
            if agent.isPaused {
                guard work.updated <= agent.updated, work.question?.answer != nil || work.question == nil else { return work }
                work.question = nil
                work.pauseReason = agent.pauseReason
                work.pauseReset = agent.pauseReset
                work.updated = agent.updated
                work.agent = agent.agent
            }
            work.isYourTurn = agent.isYourTurn
            if work.isSilent(at: now), agent.updated > work.updated { (work.line, work.updated) = (agent.line, agent.updated) }
            return work
        }
        return inOrder(own + seen.filter { !covered.contains($0.id) }, now: now)
    }
}
