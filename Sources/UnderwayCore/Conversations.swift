import Foundation

/// How the Claude app on this Mac knows a conversation, which is what it takes to open it here or on the phone.
/// Codex needs none of this: its links use the conversation's own id.
public struct Conversation: Equatable, Sendable {
    /// Its name in the Claude app, `local_…`.
    public var app: String
    /// Its name at claude.ai, once it can be reached from elsewhere.
    public var remote: String?
    public init(app: String, remote: String? = nil) { (self.app, self.remote) = (app, remote) }
}

/// Reads the Claude app's own notes. They are its business and may change, and then tasks just can't be opened.
public actor Conversations {
    private struct Note: Decodable { var sessionId: String, cliSessionId: String?, bridgeSessionIds: [String]? }
    /// Notes older than this belong to nothing that would still be shown.
    static let recent: TimeInterval = 86400
    private let folder: URL
    private var known: [URL: (changed: Date, session: String?, conversation: Conversation?)] = [:]

    public init(folder: URL = .applicationSupportDirectory.appending(path: "Claude/claude-code-sessions")) { self.folder = folder }

    /// By the name Little Herd and the command use, `claude:…`. Only what changed since the last time is read.
    public func all(now: Date = Date()) -> [String: Conversation] {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.contentModificationDateKey], options: .skipsHiddenFiles)
        var next: [URL: (changed: Date, session: String?, conversation: Conversation?)] = [:]
        while let file = files?.nextObject() as? URL {
            guard file.lastPathComponent.hasPrefix("local_"), file.pathExtension == "json",
                  let changed = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  now.timeIntervalSince(changed) < Self.recent else { continue }
            if let old = known[file], old.changed == changed { next[file] = old; continue }
            // Half written, it is read again next time.
            guard let data = try? Data(contentsOf: file), let note = try? JSONDecoder().decode(Note.self, from: data) else { next[file] = known[file]; continue }
            next[file] = (changed, note.cliSessionId.map { "claude:\($0)" }, Conversation(app: note.sessionId, remote: note.bridgeSessionIds?.last))
        }
        known = next
        var found: [String: (changed: Date, conversation: Conversation)] = [:]
        for case let (changed, session?, conversation?) in next.values where found[session].map({ $0.changed < changed }) ?? true {
            found[session] = (changed, conversation)
        }
        return found.mapValues(\.conversation)
    }
}

/// Where a click on the Mac leads.
public struct Door: Equatable, Sendable {
    public var url: URL
    /// The app it opens.
    public var app: String
}

public extension Work {
    /// Its conversation on the phone. Only Claude and ChatGPT decide whether it is there.
    func phoneLink(_ known: [String: Conversation]) -> URL? {
        guard let session else { return nil }
        if let thread = Self.id(session, of: "codex:") { return URL(string: "https://chatgpt.com/codex/open-app?codex_thread_id=\(thread)") }
        return known[session]?.remote.flatMap(Self.claude)
    }

    /// The Claude app and Claude Code write the same name with a different start.
    static func claude(_ remote: String) -> URL? {
        (id(remote, of: "cse_") ?? id(remote, of: "session_")).flatMap { URL(string: "https://claude.ai/code/session_\($0)") }
    }

    /// Its conversation on this Mac. One on another machine can't be opened from here, so Little Herd shows it.
    func door(_ known: [String: Conversation]) -> Door? {
        guard let session else { return nil }
        if place == nil {
            if let thread = Self.id(session, of: "codex:"), let url = URL(string: "codex://threads/\(thread)") { return Door(url: url, app: "ChatGPT") }
            if let id = known[session].flatMap({ Self.id($0.app, of: "local_") }), let url = URL(string: "claude://code/continue?session=local_\(id)") { return Door(url: url, app: "Claude") }
        }
        return URL(string: "littleherd-work://live").map { Door(url: $0, app: "Little Herd") }
    }

    /// Nothing that could change where a link leads.
    private static func id(_ text: String, of kind: String) -> String? {
        guard text.hasPrefix(kind) else { return nil }
        let id = text.dropFirst(kind.count)
        return !id.isEmpty && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") } ? String(id) : nil
    }
}

/// Some Claude shells omit the session variable. Only trust a live ancestor
/// whose PID and start time both agree with Claude's own registration.
public enum ClaudeParent {
    private struct Registration: Decodable {
        let pid: Int32
        let procStart: String
        let sessionId: String
    }

    static func session(from first: Int32, parent: (Int32) -> (Int32, Date)?,
                        registration: (Int32) -> Data?) -> String? {
        var pid = first
        for _ in 0..<16 {
            guard pid > 1, let (next, started) = parent(pid) else { break }
            if let data = registration(pid),
               let entry = try? JSONDecoder().decode(Registration.self, from: data),
               entry.pid == pid, UUID(uuidString: entry.sessionId) != nil {
                let format = DateFormatter()
                format.locale = Locale(identifier: "en_US_POSIX")
                format.timeZone = TimeZone(secondsFromGMT: 0)
                format.dateFormat = "EEE MMM d HH:mm:ss yyyy"
                if format.string(from: started) == entry.procStart.split(separator: " ").joined(separator: " ") {
                    return "claude:\(entry.sessionId)"
                }
            }
            pid = next
        }
        return nil
    }

    public static func current() -> String? {
        let folder = URL.homeDirectory.appending(path: ".claude/sessions")
        return session(from: getppid(), parent: { pid in
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
            return (Int32(info.pbi_ppid), Date(timeIntervalSince1970: Double(info.pbi_start_tvsec)))
        }, registration: { try? Data(contentsOf: folder.appending(path: "\($0).json")) })
    }
}
