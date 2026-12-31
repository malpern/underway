import Foundation

/// One outcome an agent is working toward. One file on disk, one ring on screen.
public struct Work: Codable, Equatable, Identifiable, Sendable {
    public enum State: String, Codable, Sendable { case working, needsYou, stuck, done }

    /// A choice, and what happens if the person makes it.
    public struct Option: Codable, Equatable, Sendable {
        public var label: String
        public var result: String
        public init(_ label: String, _ result: String) { (self.label, self.result) = (label, result) }
    }

    public struct Question: Codable, Equatable, Sendable {
        public var id: String
        public var text: String
        /// Why it matters, in one line.
        public var why: String?
        public var options: [Option]
        /// The label the agent would pick.
        public var recommended: String?
        /// A picture that helps to decide.
        public var picture: URL?
        public var answer: String?
        public var asked: Date?
    }

    public var id: String
    public var title: String
    public var agent: String?
    public var steps: [String]
    /// Index of the step under way. Steps before it are finished.
    public var step: Int
    public var line: String
    public var state: State
    public var question: Question?
    public var started: Date
    public var updated: Date
    public var estimatedFinish: Date?
    var interrupted: Bool?
    var firstVisible: Date?

    public struct Screenshot: Codable, Equatable, Identifiable, Sendable {
        public let id: UUID
        public let caption: String?
        public var origin: String?
        public var key: String { "result-" + id.uuidString }
    }
    public var simulator: String?
    public var screenshots: [Screenshot]?
    public var gallery: [Screenshot] { screenshots ?? [] }

    // Permission requests temporarily borrow the conversation's start time.
    public func currentGallery(in rows: [Work]) -> [Screenshot] {
        guard let anchor = gallery.first?.id else { return [] }
        return rows.first { row in
            row.id == id && row.gallery.contains { $0.id == anchor }
        }?.gallery ?? []
    }

    var blockedSince: Date?
    /// The conversation it belongs to, as Little Herd names it: `claude:…` or `codex:…`.
    public var session: String?
    /// The machine it runs on, when that isn't this Mac.
    public var place: String?
    /// The agent has stopped and waits for the person's next message. Quieter than a question. Not a state of its own,
    /// so a phone app from before this can still read the rest.
    public var isYourTurn: Bool?
    public var pauseReason: String?
    public var pauseReset: Date?

    public var isPaused: Bool {
        state == .working && isYourTurn == true && isCompacting != true &&
            question == nil && (pauseReason == "usage" || pauseReason == "context")
    }

    public func groupedPause(at now: Date) -> Bool {
        isPaused && now.timeIntervalSince(updated) >= Self.fresh
    }

    public static func pauseSummary(_ rows: [Work], at now: Date) -> String? {
        let details = Set(rows.filter(\.isPaused).map { $0.pauseDetail(at: now) })
        if details.count > 1 { return details.sorted().joined(separator: " · ") }
        return details.first
    }

    public func pauseDetail(at now: Date) -> String {
        let prefix = agent.map { $0 + " · " } ?? ""
        if pauseReason == "context" { return prefix + "Context full" }
        let reason = prefix + "Usage limit reached"
        guard let reset = pauseReset else { return reason }
        if reset <= now { return reason + " · Check availability" }
        return reason + " · Resets at " + reset.formatted(date: .omitted, time: .shortened)
            + " (in " + Self.span(reset.timeIntervalSince(now)) + ")"
    }
    public var isCompacting: Bool?
    /// Opens its conversation in Claude or ChatGPT on the phone.
    public var link: URL?

    /// A dismissal belongs to just one report, even when the title is reused.
    public struct Block: Codable, Equatable, Hashable, Sendable {
        public let id: String
        let report: UUID?
        let updated: Date
    }
    var report: UUID?
    var dismissed: Bool?
    /// Only the exact report the watcher has superseded. New reports clear this.
    var retired: Bool?
    public var block: Block? {
        state == .stuck ? Block(id: id, report: report, updated: updated) : nil
    }
    public func isVisible(at now: Date) -> Bool {
        retired != true && (!isSuccess || now.timeIntervalSince(updated) < 86400) && (state != .stuck || (dismissed != true && now.timeIntervalSince(updated) < 86400))
    }

    /// Little Herd sends fixed request phrases. Never infer approval from
    /// a task title, ordinary progress text, or an Underway question.
    public static func approvalDetail(state: State, line: String, hasQuestion: Bool) -> String? {
        guard state == .needsYou, !hasQuestion else { return nil }
        switch line {
        case "Needs permission in Codex": return "Review in Codex"
        case "Needs permission": return "Permission requested"
        case "Has a plan for you to approve": return "Review plan in Claude"
        default:
            let prefix = "Asks permission: "
            guard line.hasPrefix(prefix) else { return nil }
            let action = line.dropFirst(prefix.count)
            return action.isEmpty ? "Review in Claude" : String(action)
        }
    }

    public var approvalDetail: String? {
        Self.approvalDetail(state: state, line: line, hasQuestion: question != nil)
    }

    public enum Request: String, Sendable {
        case answer = "Awaiting answer"
        case approval = "Awaiting approval"
    }

    /// Only explicit questions qualify. Quiet "Your turn" sessions and
    /// unrelated status text are never requests for an answer.
    static func request(state: State, line: String, hasQuestion: Bool) -> Request? {
        guard state == .needsYou else { return nil }
        if hasQuestion || line == "Has a question for you" { return .answer }
        return approvalDetail(state: state, line: line, hasQuestion: false) == nil ? nil : .approval
    }

    public var request: Request? {
        Self.request(state: state, line: line, hasQuestion: question != nil)
    }

    public var isSuccess: Bool {
        state == .done && question == nil && isYourTurn != true && isCompacting != true
    }

    public func grouped(at now: Date) -> Bool {
        isSuccess && now.timeIntervalSince(updated) >= Self.fresh
    }

    /// An agent is busy with it now.
    public var isRunning: Bool { state == .working && isYourTurn != true }

    /// Quiet for this long, a working agent is reported as silent, never as busy.
    public static let silence: TimeInterval = 600

    public func isSilent(at now: Date) -> Bool {
        isCompacting != true && isRunning && now.timeIntervalSince(updated) >= Self.silence
    }

    public func subtitle(at now: Date) -> String {
        let text = words(at: now)
        return state == .working ? place.map { "\($0) · \(text)" } ?? text : text
    }

    private func words(at now: Date) -> String {
        switch state {
        case .needsYou: question?.text ?? line
        case .working where isCompacting == true: "Compacting…"
        case .working where isPaused: "Paused · " + pauseDetail(at: now)
        case .working where isYourTurn == true: "Your turn"
        case .working where isSilent(at: now): "No update for \(Self.span(now.timeIntervalSince(updated)))"
        default: line.isEmpty ? (steps.indices.contains(step) ? steps[step] : "Working") : line
        }
    }

    public func showsEstimate(at now: Date) -> Bool {
        isRunning && isCompacting != true && request == nil && !isSilent(at: now) && now >= started
    }

    public func forecast(at now: Date) -> Date? {
        guard showsEstimate(at: now), let finish = estimatedFinish, finish > now,
              finish.timeIntervalSince(now) <= 86400 else { return nil }
        return finish
    }

    public func timeLabel(at now: Date, compact: Bool = false, spoken: Bool = false) -> String {
        if state == .done { return elapsed(at: now) }
        guard showsEstimate(at: now) else { return "" }
        guard let finish = forecast(at: now) else {
            return spoken ? "Estimating time remaining" : compact ? "…" : "Estimating…"
        }
        let seconds = finish.timeIntervalSince(now)
        let suffix = compact ? "" : " left"
        if seconds < 60 {
            let count = Int(ceil(seconds))
            return spoken ? "About \(count) \(count == 1 ? "second" : "seconds") left" : "~\(count)s" + suffix
        }
        let minutes = Int(ceil(seconds / 60))
        if minutes < 60 {
            return spoken ? "About \(minutes) \(minutes == 1 ? "minute" : "minutes") left" : "~\(minutes)m" + suffix
        }
        let hours = minutes / 60, rest = minutes % 60
        if spoken {
            let detail = rest == 0 ? "" : " \(rest) \(rest == 1 ? "minute" : "minutes")"
            return "About \(hours) \(hours == 1 ? "hour" : "hours")\(detail) left"
        }
        return "~\(hours)h" + (rest == 0 ? "" : "\(rest)m")
    }

    public func elapsed(at now: Date) -> String {
        let end = state == .done ? updated : now
        let seconds = max(0, Int(end.timeIntervalSince(started)))
        // A clock running beside "Your turn" would press.
        if !isRunning, state == .working || state == .done { return Self.span(TimeInterval(seconds)) }
        if seconds >= 3600 { return Self.span(TimeInterval(seconds)) }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    static func span(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds) / 60
        if minutes < 1 { return "\(max(1, Int(seconds))) sec" }
        return minutes < 60 ? "\(minutes) min" : "\(minutes / 60)h \(minutes % 60)m"
    }

    /// What needs the person comes first, then what just finished. The rest is as in Claude's and Codex's own lists: the
    /// latest activity first, running or not.
    /// Questions wait their turn, oldest first, so a new one never pushes away the one being read.
    /// Agents busy at this moment would trade places every few seconds, so among those the one asked last leads.
    public static func inOrder(_ all: [Work], now: Date = Date()) -> [Work] {
        func rank(_ work: Work) -> Int {
            switch work.state {
            case .needsYou: 0
            case .stuck: 1
            case .done: now.timeIntervalSince(work.updated) < fresh ? 2 : 4
            case .working: 3
            }
        }
        func asked(_ work: Work) -> Date { work.question?.asked ?? work.started }
        func isBusy(_ work: Work) -> Bool { work.isRunning && now.timeIntervalSince(work.updated) < fresh }
        return all.sorted {
            rank($0) != rank($1) ? rank($0) < rank($1)
                : $0.state == .needsYou ? (asked($0), $0.id) < (asked($1), $1.id)
                : isBusy($0) != isBusy($1) ? isBusy($0)
                : isBusy($0) ? ($0.started, $0.id) > ($1.started, $1.id) : ($0.updated, $0.id) > ($1.updated, $1.id)
        }
    }
    /// Activity this recent counts as now.
    static let fresh: TimeInterval = 120
}
