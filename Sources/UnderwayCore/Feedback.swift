import Foundation
import Observation

public struct FeedbackMark: Codable, Sendable {
    public let x, y, width, height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        (self.x, self.y, self.width, self.height) = (x, y, width, height)
    }
    public var valid: Bool {
        x >= 0 && y >= 0 && width >= 0 && height >= 0 && x + width <= 1 && y + height <= 1
    }
}

public struct Feedback: Codable, Sendable {
    public let id, shot: UUID
    public let issued: Date
    public let task, session, note: String
    public let mark: FeedbackMark?
    public let audio: Data?
    public init(task: String, session: String, shot: UUID, mark: FeedbackMark?, note: String, audio: Data?) {
        id = UUID()
        issued = Date()
        (self.task, self.session, self.shot, self.mark, self.note, self.audio) = (task, session, shot, mark, note, audio)
    }
    public static func destination(_ session: String?) -> String? {
        guard let parts = session?.components(separatedBy: ":"), parts.count == 2,
              UUID(uuidString: parts[1]) != nil else { return nil }
        return ["codex": "Codex", "claude": "Claude"][parts[0]]
    }
    public var valid: Bool {
        Self.destination(session) != nil && task.utf8.count <= 512 && !task.isEmpty &&
        mark?.valid != false && note.utf8.count <= 4000 &&
        (!note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || audio != nil) &&
        (audio.map { (1...384000).contains($0.count) } ?? true)
    }
    public var name: String { "feedback-" + id.uuidString }
}

public enum FeedbackState: String, Codable, Sendable {
    case pending, uploaded, queued, stale, uncertain, failed
    public var label: String {
        switch self {
        case .pending: "Waiting to send"
        case .uploaded: "Waiting for Mac"
        case .queued: "Queued for agent"
        case .stale: "Not sent · task changed or expired"
        case .uncertain: "Delivery unconfirmed · check the conversation"
        case .failed: "Couldn’t queue feedback"
        }
    }
}

@MainActor @Observable public final class FeedbackBox {
    private struct Entry: Codable {
        var shot: UUID
        var issued: Date
        var state: FeedbackState
        var packet: Feedback?
    }
    private var entries: [String: Entry] = [:]
    private var file: URL?
    private var sending = false
    public var deliver: ((Feedback) async -> FeedbackState)?
    public init() {}

    public func open(_ url: URL) {
        guard file == nil else { return }
        file = url
        if let data = try? Data(contentsOf: url) {
            entries = (try? JSONDecoder().decode([String: Entry].self, from: data)) ?? [:]
        }
    }
    public var receipts: [String: String] {
        entries.compactMapValues { $0.state == .pending ? nil : $0.state.rawValue }
    }
    public func status(_ shot: UUID) -> String? {
        entries.values.filter { $0.shot == shot }.max { $0.issued < $1.issued }?.state.label
    }
    private func save() throws {
        guard let file else { return }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(entries).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
    @discardableResult public func accept(_ packet: Feedback) -> Bool {
        let key = packet.id.uuidString
        if entries[key] != nil { return true }
        guard packet.valid, (-60...86400).contains(Date().timeIntervalSince(packet.issued)) else { return false }
        entries[key] = Entry(shot: packet.shot, issued: packet.issued, state: .pending, packet: packet)
        do { try save() } catch { entries[key] = nil; return false }
        Task { await flush() }
        return true
    }
    private func record(_ state: FeedbackState, for key: String) {
        guard entries[key] != nil, entries[key]?.state != state else { return }
        entries[key]?.state = state
        entries[key]?.packet = nil
        try? save()
    }
    public func acknowledge(_ receipts: [String: String]) {
        for (key, value) in receipts {
            if let state = FeedbackState(rawValue: value), state != .pending && state != .uploaded {
                record(state, for: key)
            }
        }
    }
    public func flush() async {
        guard !sending, let deliver else { return }
        sending = true
        defer { sending = false }
        let cutoff = Date() - 86400
        for (key, entry) in entries where entry.issued < cutoff {
            if entry.issued < cutoff - 86400 { entries[key] = nil; try? save() }
            else if entry.state == .pending || entry.state == .uploaded { record(.uncertain, for: key) }
        }
        var attempted = Set<String>()
        while let packet = entries.values.compactMap(\.packet).filter({ !attempted.contains($0.id.uuidString) })
            .min(by: { $0.issued < $1.issued }) {
            let key = packet.id.uuidString
            attempted.insert(key)
            let result = await deliver(packet)
            if entries[key]?.state == .pending { record(result, for: key) }
        }
    }
}
