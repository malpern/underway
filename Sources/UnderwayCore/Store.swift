import Foundation
import ImageIO
import CryptoKit

/// A folder with one JSON file per piece of work. The command and the app share it,
/// so nothing has to be running for an agent to report.
public struct Store: Sendable {
    public struct Problem: Error, Equatable, CustomStringConvertible {
        public let description: String
        public init(_ description: String) { self.description = description }
    }

    public let folder: URL
    var origin = "mini"
    var reportingSession: String?
    let now: @Sendable () -> Date

    public init(folder: URL, now: @escaping @Sendable () -> Date = { Date() }) {
        self.folder = folder
        self.now = now
    }

    public static func standardFolder(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let home = environment["UNDERWAY_HOME"], !home.isEmpty { return URL(fileURLWithPath: home, isDirectory: true) }
        return URL.applicationSupportDirectory.appending(path: "Underway/work", directoryHint: .isDirectory)
    }

    public static func slug(_ title: String) -> String {
        let plain = title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US")).lowercased()
        let words = plain.split { !($0.isLetter || $0.isNumber) }
        return String(words.joined(separator: "-").prefix(60))
    }

    private var inboxFile: URL { folder.appending(path: ".inbox") }

    public func readInbox() throws -> Inbox {
        guard FileManager.default.fileExists(atPath: inboxFile.path) else { return Inbox() }
        return try JSONDecoder().decode(Inbox.self, from: Data(contentsOf: inboxFile))
    }

    public func saveInbox(_ inbox: Inbox) throws {
        try locked { try JSONEncoder().encode(inbox).write(to: inboxFile, options: .atomic) }
    }

    private func reports() -> [Work] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { try? read($0) }
    }

    public func all() -> [Work] {
        let time = now()
        return Work.inOrder(reports().filter { $0.isVisible(at: time) }, now: time)
    }

    /// Only the island cleans up. Listing work from the command line stays read-only.
    public func pruneCompleted() throws {
        let time = now()
        let expired = reports().filter { !$0.isVisible(at: time) && time.timeIntervalSince($0.updated) >= 86400 }
        let completed = expired.filter(\.isSuccess)
        if !completed.isEmpty { try clear(seen: completed) }
        // Hidden reports can resume. Keep their clocks but expire the pictures.
        for report in expired where !report.isSuccess && !report.gallery.isEmpty {
            try locked {
                guard var current = try? read(file(report.id)), current == report else { return }
                current.screenshots = nil
                _ = try write(current)
                discardGallery(report)
            }
        }
    }

    public func find(_ name: String) throws -> Work {
        let file = file(Self.slug(name))
        guard FileManager.default.fileExists(atPath: file.path) else {
            throw Problem("No work called \"\(name)\". Start it first: underway start \"\(name)\"")
        }
        return try read(file)
    }

    @discardableResult
    public func start(_ title: String, steps: [String] = [], agent: String? = nil, line: String = "", session: String? = nil, remaining: Int? = nil) throws -> Work {
        let id = Self.slug(title)
        guard !id.isEmpty else { throw Problem("The title needs at least one letter or number.") }
        let time = now()
        var work = Work(id: id, title: title, agent: agent, steps: steps, step: 0, line: line,
                        state: .working, question: nil, started: time, updated: time, session: session)
        return try locked {
            if let seconds = remaining {
                work.estimatedFinish = seconds > 0 ? time + Double(seconds) : nil
            } else if let duration = prediction(for: work, at: time) {
                work.estimatedFinish = time + duration
            }
            let old = try? find(title)
            let saved = try write(work)
            if let old { discardGallery(old) }
            return saved
        }
    }

    @discardableResult
    public func update(_ name: String, line: String?, step: String? = nil, remaining: Int? = nil) throws -> Work {
        try change(name) { work in
            if let step { work.step = try Self.index(of: step, in: work) }
            if let line { work.line = line }
            if let seconds = remaining, work.state != .needsYou {
                work.estimatedFinish = seconds > 0 ? now() + Double(seconds) : nil
            }
            // An open question stays up: routine news must not push it away.
            if work.state != .needsYou { work.state = .working }
        }
    }

    public func visible(_ name: String) throws {
        try locked {
            var work = try find(name)
            guard work.firstVisible == nil else { return }
            let time = now()
            work.firstVisible = time
            _ = try write(work)
            record(.visible, from: work.started, to: time)
        }
    }

    @discardableResult
    public func ask(_ name: String, _ text: String, why: String? = nil, options: [Work.Option],
                    recommended: String? = nil, picture: URL? = nil) throws -> Work {
        guard 1...3 ~= options.count, Set(options.map(\.label)).count == options.count,
              !options.contains(where: { $0.label.isEmpty || $0.result.isEmpty }) else {
            throw Problem("Give one to three different choices, each with what happens: --option \"Ask first: one more click, nothing lost\"")
        }
        guard recommended == nil || options.contains(where: { $0.label == recommended }) else {
            throw Problem("--recommend must be one of: \(options.map(\.label).joined(separator: ", "))")
        }
        if let picture, !FileManager.default.isReadableFile(atPath: picture.path) { throw Problem("No picture at \(picture.path)") }
        return try change(name) { work in
            work.interrupted = true
            if work.firstVisible == nil, let picture,
               let source = CGImageSourceCreateWithURL(picture as CFURL, nil),
               CGImageSourceGetCount(source) > 0 {
                work.firstVisible = now()
            }
            work.estimatedFinish = nil
            work.question = .init(id: UUID().uuidString, text: text, why: why, options: options, recommended: recommended, picture: picture, answer: nil, asked: now())
            work.state = .needsYou
        }
    }

    /// Returns false when that question is no longer open.
    @discardableResult
    public func answer(_ name: String, question: String, with option: String) throws -> Bool {
        try locked {
            var work = try find(name)
            guard work.state == .needsYou, work.question?.id == question else { return false }
            let blocked = work.blockedSince
            work.blockedSince = nil
            work.question?.answer = option
            work.state = .working
            work.line = "You chose: \(option)"
            work.updated = now()
            _ = try write(work)
            if let blocked { record(.recovery, from: blocked, to: work.updated) }
            if let asked = work.question?.asked { record(.answer, from: asked, to: work.updated) }
            return true
        }
    }

    @discardableResult
    public func finish(_ name: String, line: String, stuck: Bool = false) throws -> Work {
        try change(name) { work in
            if stuck { work.interrupted = true }
            work.estimatedFinish = nil
            work.report = stuck ? UUID() : nil
            work.dismissed = nil
            work.state = stuck ? .stuck : .done
            work.line = line
            work.question = nil
            if !stuck { work.step = work.steps.count }
        }
    }

    // A title truncated at 60 characters may have a trailing hyphen.
    private static func validID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 60 && id.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
    }

    /// Keep a verified Claude link when the remote agent later leaves the live list.
    public func remember(_ work: Work) throws {
        guard let link = work.link, work.session?.hasPrefix("claude:") == true,
              Work.claude(link.lastPathComponent) == link, Self.validID(work.id) else { return }
        try locked {
            var current = try read(file(work.id))
            guard current.session == work.session, current.started == work.started, current.link != link else { return }
            current.link = link
            _ = try write(current)
        }
    }

    /// A disappearing watcher cannot bring an old progress line back. Compare
    /// under the lock so a late poll cannot retire a new report or a question.
    public func retire(_ work: Work) throws {
        guard Self.validID(work.id), work.state != .needsYou else { return }
        try locked {
            var current = try read(file(work.id))
            guard current == work else { return }
            current.retired = true
            _ = try write(current)
        }
    }

    /// Hiding keeps the record available to the next update. Never reset its clock.
    public func dismiss(_ block: Work.Block) throws {
        guard Self.validID(block.id) else { return }
        try locked {
            guard FileManager.default.fileExists(atPath: file(block.id).path) else { return }
            var current = try read(file(block.id))
            guard current.block == block, current.dismissed != true else { return }
            current.dismissed = true
            _ = try write(current)
        }
    }

    public func remove(_ name: String) throws {
        try locked {
            let file = file(Self.slug(name))
            if FileManager.default.fileExists(atPath: file.path) {
                let old = try? read(file)
                try FileManager.default.removeItem(at: file)
                if let old { discardGallery(old) }
            }
        }
    }

    /// Clears finished work the person has seen, unless it changed since.
    public func clear(seen: [Work]) throws {
        try locked {
            for work in seen where work.state == .done {
                let file = file(work.id)
                if (try? read(file)) == work {
                    try FileManager.default.removeItem(at: file)
                    discardGallery(work)
                }
            }
        }
    }

    // MARK: Files

    static func index(of step: String, in work: Work) throws -> Int {
        if let number = Int(step), (1...max(1, work.steps.count)).contains(number) { return number - 1 }
        if let match = work.steps.firstIndex(where: { $0.caseInsensitiveCompare(step) == .orderedSame }) { return match }
        let known = work.steps.isEmpty ? "It has no steps." : "Its steps: \(work.steps.joined(separator: ", "))."
        throw Problem("\"\(work.title)\" has no step \"\(step)\". \(known)")
    }

    private func file(_ id: String) -> URL { folder.appending(path: "\(id).json") }

    private func read(_ file: URL) throws -> Work {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try decoder.decode(Work.self, from: Data(contentsOf: file))
    }

    func write(_ work: Work) throws -> Work {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        try encoder.encode(work).write(to: file(work.id), options: .atomic)
        return work
    }

    @discardableResult
    private func change(_ name: String, _ body: (inout Work) throws -> Void) throws -> Work {
        try locked {
            var work = try find(name)
            let before = work
            try body(&work)
            work.retired = nil
            if work.session == nil { work.session = reportingSession }
            work.updated = now()
            guard work != before else { return work }
            if work.state == .stuck { work.blockedSince = before.blockedSince ?? work.updated }
            else if work.state != .needsYou { work.blockedSince = nil }
            let saved = try write(work)
            if let blocked = before.blockedSince, saved.blockedSince == nil {
                record(.recovery, from: blocked, to: work.updated)
            }
            if before.firstVisible == nil, let visible = work.firstVisible {
                record(.visible, from: work.started, to: visible)
            }
            if before.isRunning && saved.isSuccess && saved.interrupted != true {
                recordDuration(saved)
            }
            return saved
        }
    }

    /// The command and the app both read, change and write, so they take turns.
    func locked<T>(_ body: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let lock = open(folder.appending(path: ".lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard lock >= 0, flock(lock, LOCK_EX) == 0 else { throw Problem("Can't write to \(folder.path).") }
        defer { close(lock) }
        return try body()
    }
}

extension Store {
    // A watcher sends a bounded list. Absence from it never closes paused work.
    public func pauses() throws -> [Work] {
        let path = folder.appending(path: ".paused")
        guard FileManager.default.fileExists(atPath: path.path) else { return [] }
        return try JSONDecoder().decode([Work].self, from: Data(contentsOf: path)).filter(\.isPaused)
    }

    public func rememberPauses(_ rows: [Work], observed: [Work] = []) throws {
        try locked {
            let prior = try pauses()
            try JSONEncoder().encode(rows.filter(\.isPaused)).write(to: folder.appending(path: ".paused"), options: .atomic)
            // A missing session or a dismissal is not proof of recovery.
            for paused in prior where !rows.contains(where: { $0.id == paused.id }) {
                if let active = observed.first(where: {
                    $0.id == paused.id && $0.updated > paused.updated && $0.state == .working &&
                    $0.isYourTurn != true && $0.isCompacting != true
                }) {
                    record(.recovery, from: paused.updated, to: active.updated)
                }
            }
        }
    }
}

// Only successful, uninterrupted repeats with matching steps count. This
// cache is local to the reporter. Never retain prompts, paths or titles.
private extension Store {
    struct Timing: Codable {
        let key: String
        let ended: Date
        let duration: TimeInterval
    }

    var timingFile: URL { folder.appending(path: ".durations") }

    func timingKey(_ work: Work) -> String {
        let parts = [work.title, work.agent ?? ""] + work.steps
        return Data(SHA256.hash(data: Data(parts.map { "\($0.utf8.count):\($0)" }.joined().utf8))).base64EncodedString()
    }

    func timings(at time: Date) -> [Timing] {
        guard let data = try? Data(contentsOf: timingFile),
              let values = try? JSONDecoder().decode([Timing].self, from: data) else { return [] }
        return values.filter { (0.0..<2592000.0).contains(time.timeIntervalSince($0.ended)) }
    }

    func recordDuration(_ work: Work) {
        guard work.steps.count >= 2 else { return }
        var history = timings(at: work.updated)
        history.append(Timing(key: timingKey(work), ended: work.updated, duration: work.updated.timeIntervalSince(work.started)))
        try? JSONEncoder().encode(history.suffix(256)).write(to: timingFile, options: .atomic)
    }

    func prediction(for work: Work, at time: Date) -> TimeInterval? {
        guard work.steps.count >= 2 else { return nil }
        let key = timingKey(work)
        let times = timings(at: time).filter { $0.key == key }.suffix(5).map(\.duration).sorted()
        guard times.count >= 4, let first = times.first, let last = times.last,
              first >= 60, last <= 86400, last <= first * 1.25 else { return nil }
        return (times[(times.count - 1) / 2] + times[times.count / 2]) / 2
    }
}

// One writer (PhoneLink). Keep only the operation class and measured duration.
// Never train on a refused, stopped or incomplete operation.
extension Store {
    private var handoffFile: URL { folder.appending(path: ".handoff-times") }

    private func history(at date: Date) -> [Timing] {
        guard let data = try? Data(contentsOf: handoffFile),
              let runs = try? JSONDecoder().decode([Timing].self, from: data) else { return [] }
        return runs.filter { (0..<2592000).contains(date.timeIntervalSince($0.ended)) }
    }

    public func recordHandoff(_ request: IsolatedRequest, result: IsolatedResult, started: Date) {
        let end = now()
        let seconds = end.timeIntervalSince(started)
        guard let key = request.timingGroup, result.problem == nil, (1...700).contains(seconds),
              request.action == "takeover" ? result.finished == true :
                request.action == "preview" ? result.scope != nil :
                request.action == "apply" ? result.applied != nil : result.answer != nil || result.chat != nil
        else { return }
        var runs = history(at: end)
        runs.append(Timing(key: key, ended: end, duration: seconds))
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(runs.suffix(256)).write(to: handoffFile, options: .atomic)
    }

    public func handoffDurations() -> [String: TimeInterval]? {
        let groups = Dictionary(grouping: history(at: now()), by: \.key)
        let predictions = groups.compactMapValues { group -> TimeInterval? in
            let values = group.suffix(5).map(\.duration).sorted()
            guard values.count >= 4, let low = values.first, let high = values.last,
                  low >= 1, high <= 700, high <= low * 1.25 else { return nil }
            return (values[(values.count - 1)/2] + values[values.count/2]) / 2
        }
        return predictions.isEmpty ? nil : predictions
    }
}
