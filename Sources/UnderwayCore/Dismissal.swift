import Foundation

/// Only the identity of the work and a label for recovery travel with a dismissal.
public struct Dismissal: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let title: String
    public let date: Date
    let task: String
    let session: String?
    // Store persists Unix seconds. Converting between that epoch and
    // Foundation's reference date can shift a Date by a fraction of a microsecond.
    let started: TimeInterval
    // A finished report can share a conversation with ongoing work.
    private(set) var finished: TimeInterval?
    private var finishedSession: String?
    // Older clients ignore the new fields. Never let them interpret a finish as
    // a thread mute. A colon cannot occur in a reported task's slug.
    private static func completionKey(_ id: String) -> String { "completed:" + id }
    var isPause: Bool { pausedAt != nil && session == nil && task.hasPrefix("paused:") && finished == nil }
    fileprivate var pausedAt: TimeInterval?
    let block: Work.Block?
    public private(set) var restored = false

    public init?(_ work: Work, at date: Date) {
        guard work.state != .needsYou else { return nil }
        id = UUID()
        self.date = date
        title = work.title
        if work.isPaused { pausedAt = work.updated.timeIntervalSince1970 }
        task = work.isPaused ? "paused:" + (work.session ?? work.id) : work.isSuccess ? Self.completionKey(work.id) : work.id
        session = work.isPaused || work.isSuccess ? nil : work.session
        finishedSession = work.isSuccess ? work.session : nil
        started = work.started.timeIntervalSince1970
        block = work.block
        if work.isSuccess { finished = work.updated.timeIntervalSince1970 }
    }

    func recoverable(at now: Date) -> Bool {
        !restored && now.timeIntervalSince(date) < 86400 &&
            (finished.map { now.timeIntervalSince1970 - $0 < 86400 } ?? true)
    }

    public var undo: Self {
        var copy = self
        copy.restored = true
        return copy
    }

    public func hides(_ work: Work, prompts: [String: Date]) -> Bool {
        guard !restored, work.state != .needsYou else { return false }
        if let pausedAt {
            return work.isPaused && task == "paused:" + (work.session ?? work.id) &&
                work.updated.timeIntervalSince1970 == pausedAt &&
                (work.session.flatMap { prompts[$0] } ?? .distantPast) <= work.updated
        }
        if work.isPaused { return false }
        if let finished {
            return work.isSuccess && Self.completionKey(work.id) == task && work.started.timeIntervalSince1970 == started &&
                work.updated.timeIntervalSince1970 == finished && work.session == finishedSession
        }
        if let session {
            guard work.session == session, (prompts[session] ?? .distantPast) <= date else { return false }
            // A fresh explicit start can reuse a title or a conversation.
            if work.id != session && work.started > date && work.started.timeIntervalSince1970 != started { return false }
        } else if work.id != task || work.started.timeIntervalSince1970 != started { return false }
        if let current = work.block { return current == block }
        return true
    }
}

public struct Inbox: Codable, Equatable, Sendable {
    public private(set) var changes: [Dismissal] = []
    public init() {}
    public func acknowledges(_ change: Dismissal) -> Bool {
        var copy = self
        copy.apply(change)
        return copy == self
    }

    // A restore can arrive before the original swipe. Keep it as a receipt.
    public mutating func apply(_ change: Dismissal) {
        if let i = changes.firstIndex(where: { $0.id == change.id }) {
            if change.restored { changes[i] = changes[i].undo }
            return
        }
        // Two devices may dismiss the same row. Restore must undo both copies,
        // but an old restore must never unmute a subsequent dismissal.
        let index = changes.firstIndex {
            if change.pausedAt != nil || $0.pausedAt != nil {
                return change.task == $0.task && change.pausedAt == $0.pausedAt
            }
            if change.finished != nil || $0.finished != nil {
                return change.finished == $0.finished && change.task == $0.task &&
                    change.started == $0.started && change.session == $0.session
            }
            if let session = change.session { return $0.session == session }
            return $0.task == change.task && $0.started == change.started && $0.session == nil
        }
        if let index {
            let previous = changes[index]
            if (previous.date, previous.id.uuidString) > (change.date, change.id.uuidString) { return }
            changes[index] = change
        } else {
            changes.append(change)
        }
    }

    public mutating func reconcile(_ rows: [Work], prompts: [String: Date], now: Date) {
        for i in changes.indices {
            let change = changes[i]
            if change.finished == nil, let session = change.session, let asked = prompts[session], asked > change.date {
                changes[i] = change.undo
            }
        }
        changes.removeAll { change in
            now.timeIntervalSince(change.date) >= 86400 &&
                !rows.contains { change.hides($0, prompts: prompts) }
        }
    }

    public func recent(at now: Date) -> [Dismissal] {
        changes.filter { $0.recoverable(at: now) }
            .sorted { $0.date > $1.date }
    }
    public func visible(_ work: [Work], prompts: [String: Date]) -> [Work] {
        work.filter { row in !changes.contains { $0.hides(row, prompts: prompts) } }
    }
}

public extension Dismissal {
    static func pauses(_ rows: [Work], at now: Date) -> [Dismissal] {
        rows.filter { $0.groupedPause(at: now) }.compactMap { Dismissal($0, at: now) }
    }

    static func completions(_ rows: [Work], at now: Date) -> [Dismissal] {
        rows.filter { $0.isSuccess && $0.isVisible(at: now) }.compactMap { Dismissal($0, at: now) }
    }
}
