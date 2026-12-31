import CloudKit
import CryptoKit
import Foundation
import Security

// The Mac and the phone meet in the person's own iCloud. Both apps compile this file.

/// What the Mac leaves for the phone.
public struct Desk: Codable, Equatable, Sendable {
    /// Opens the card, which reaches the phone another way.
    public var key: String
    public var feedbackReceipts: [String: String]?
    public var work: [Work]
    /// Missing on Macs that only support dismissing blocked alerts.
    public var inbox: Inbox?
    public var supportsGroups: Bool?
    public var checkpointServer: UUID?
    public var isolatedReview: Bool?
    public var taskHandoff: Bool?
    public var continuity: Bool?
    public var taskTimings: TaskTimings?
    public var handoffDurations: [String: TimeInterval]?
    public var lowCapacity: [String: CapacityOffer]?
    public var checkpointReplies: [CheckpointReply]?
    public var checkpointOffers: [String: UUID]?
    public var modeServer: UUID?
    public var modeReply: ModeReply?
    public var prompts: [String: Date]?
    public var isHidden: Bool
    /// Little Herd has stopped answering, so only what agents report is here.
    public var isPartial: Bool?
    public init(key: String, work: [Work], isHidden: Bool, isPartial: Bool? = nil) {
        (self.key, self.isHidden, self.isPartial) = (key, isHidden, isPartial)
        self.work = work.map { row in
            var shared = row
            shared.firstVisible = nil
            shared.blockedSince = nil
            return shared
        }
    }

    /// Only what agents are doing moved on. That happens every few seconds, and can wait a little.
    public func isSmallNews(after old: Desk) -> Bool {
        func plain(_ desk: Desk) -> Desk {
            var desk = desk
            for index in desk.work.indices where desk.work[index].session != nil && desk.work[index].isRunning {
                (desk.work[index].line, desk.work[index].updated) = ("", .distantPast)
            }
            return desk
        }
        return plain(self) == plain(old)
    }
}

/// What the phone leaves for the Mac: where to send the card, and whether it is wanted.
public struct Handset: Codable, Equatable, Sendable {
    public var startToken: String?
    public var cardToken: String?
    /// Installed from Xcode, which Apple serves separately.
    public var isTrial = false
    /// The last card that left the screen.
    public var vanished: String?
    /// The person's last word on having the card today, and when they said it.
    public var isHidden = false
    public var chosen: Date?
    public init() {}
}

public struct Answer: Codable, Equatable, Sendable {
    public var work: String
    public var question: String
    public var option: String
    public init(work: String, question: String, option: String) { (self.work, self.question, self.option) = (work, question, option) }
}

/// Something left in iCloud. The name says which kind it is.
public struct Letter: Sendable {
    public static let desk = "desk", handset = "handset"
    public static func change(_ change: Dismissal) throws -> Letter {
        Letter("inbox-" + UUID().uuidString, try JSONEncoder().encode(change))
    }
    public var change: Dismissal? { name.hasPrefix("inbox-") ? read(Dismissal.self) : nil }

    public static func batch(_ changes: [Dismissal]) throws -> Letter {
        Letter((changes.allSatisfy(\.isPause) ? "paused-" : "completed-") + UUID().uuidString, try JSONEncoder().encode(changes))
    }
    public var batch: [Dismissal]? {
        guard let changes = read([Dismissal].self), !changes.isEmpty else { return nil }
        if name.hasPrefix("paused-") { return changes.allSatisfy(\.isPause) ? changes : nil }
        guard name.hasPrefix("completed-"), changes.allSatisfy({ $0.finished != nil }) else { return nil }
        return changes
    }

    public static func dismissal(_ block: Work.Block) throws -> Letter {
        Letter("dismiss-\(UUID().uuidString)", try JSONEncoder().encode(block))
    }
    public var dismissal: Work.Block? { name.hasPrefix("dismiss-") ? read(Work.Block.self) : nil }

    public static func answer(_ question: String) -> String { "answer-\(question)" }
    public static func picture(_ question: String) -> String { "picture-\(question)" }

    public var name: String
    public var body: Data
    public var file: URL?
    /// When it was left, by iCloud's clock.
    public var left: Date?
    public init(_ name: String, _ body: Data = Data(), file: URL? = nil, left: Date? = nil) { (self.name, self.body, self.file, self.left) = (name, body, file, left) }
    public func read<T: Decodable>(_ type: T.Type) -> T? { try? JSONDecoder().decode(type, from: body) }
}

public protocol Mailbox: Sendable {
    /// Everything left or changed since the last look.
    func news() async throws -> [Letter]
    func leave(_ letter: Letter) async throws
    func remove(_ names: [String]) async throws
}

/// Leaves what the phone has to say, one letter at a time and the newest last. Two on their way together can land in either order.
public actor Outbox {
    private let mail: any Mailbox
    private let waits: [Double]
    private var newest: Handset?
    private var landed: Handset?
    private var sending: Task<Bool, Never>?
    public private(set) var trouble: String?

    /// The phone may only just be finding its network, so each letter gets a few tries.
    public init(_ mail: any Mailbox, waits: [Double] = [0, 2, 6]) { (self.mail, self.waits) = (mail, waits) }

    /// Whether the Mac can now read it, or something newer. Does nothing when it already can.
    @discardableResult
    public func leave(_ handset: Handset) async -> Bool {
        newest = handset
        let task = sending ?? Task { await send() }
        sending = task
        return await task.value
    }

    private func send() async -> Bool {
        defer { sending = nil }
        while newest != landed {
            var isThere = false
            for wait in waits where !isThere {
                try? await Task.sleep(for: .seconds(wait))
                guard let handset = newest, let body = try? JSONEncoder().encode(handset) else { return false }
                do {
                    try await mail.leave(Letter(Letter.handset, body))
                    (landed, isThere, trouble) = (handset, true, nil)
                } catch { trouble = error.localizedDescription }
            }
            if !isThere { return false }
        }
        return true
    }
}

public actor Cloud: Mailbox {
    public static let container = "iCloud.com.malpern.Underway"

    /// CloudKit stops an app that isn't signed for it, such as one built from source by someone else.
    public static var isAvailable: Bool {
        #if os(macOS)
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        return (SecTaskCopyValueForEntitlement(task, "com.apple.developer.icloud-container-identifiers" as CFString, nil) as? [String])?.contains(container) == true
        #else
        true
        #endif
    }

    private let database = CKContainer(identifier: Cloud.container).privateCloudDatabase
    private let zone = CKRecordZone(zoneName: "Underway")
    private var setUp: Task<Void, any Error>?
    private var token: CKServerChangeToken?

    public init() {}

    private func prepare() async throws {
        // Reading and writing both start here, at the same moment on a new account. Only one may set up.
        let task = setUp ?? Task { try await makeRoom() }
        setUp = task
        do { try await task.value } catch { if setUp == task { setUp = nil }; throw error }
    }

    private func makeRoom() async throws {
        _ = try await database.modifyRecordZones(saving: [zone], deleting: []).saveResults[zone.zoneID]?.get()
        let subscription = CKRecordZoneSubscription(zoneID: zone.zoneID, subscriptionID: "changes")
        // Wakes the app and shows nothing.
        let info = CKSubscription.NotificationInfo()
        info.shouldSendContentAvailable = true
        subscription.notificationInfo = info
        _ = try await database.modifySubscriptions(saving: [subscription], deleting: []).saveResults["changes"]?.get()
    }

    public func news() async throws -> [Letter] {
        try await prepare()
        var letters: [Letter] = [], more = true
        while more {
            do {
                let page = try await database.recordZoneChanges(inZoneWith: zone.zoneID, since: token)
                for case .success(let change) in page.modificationResultsByID.values {
                    letters.append(Letter(change.record.recordID.recordName, change.record.encryptedValues["body"] ?? Data(), file: (change.record["file"] as? CKAsset)?.fileURL, left: change.record.modificationDate))
                }
                (token, more) = (page.changeToken, page.moreComing)
            } catch let error as CKError where error.code == .changeTokenExpired { token = nil }
        }
        return letters
    }

    public func leave(_ letter: Letter) async throws {
        try await prepare()
        let record = CKRecord(recordType: "Letter", recordID: .init(recordName: letter.name, zoneID: zone.zoneID))
        record.encryptedValues["body"] = letter.body
        if let file = letter.file { record["file"] = CKAsset(fileURL: file) }
        // Each letter has one writer, so the newest is right.
        _ = try await database.modifyRecords(saving: [record], deleting: [], savePolicy: .allKeys).saveResults[record.recordID]?.get()
    }

    public func remove(_ names: [String]) async throws {
        guard !names.isEmpty else { return }
        let ids = names.map { CKRecord.ID(recordName: $0, zoneID: zone.zoneID) }
        let result = try await database.modifyRecords(saving: [], deleting: ids, atomically: false)
        for deletion in result.deleteResults.values {
            do { try deletion.get() }
            catch let error as CKError where error.code == .unknownItem { continue }
        }
    }

    /// Recover an asset missed by the incremental feed, only on demand.
    public func screenshot(_ shot: Work.Screenshot) async throws -> Data? {
        try await prepare()
        let record = try await database.record(for: .init(recordName: shot.key, zoneID: zone.zoneID))
        guard let url = (record["file"] as? CKAsset)?.fileURL else { return nil }
        return try Data(contentsOf: url)
    }
}

/// This requests a local checkpoint only. It grants no provider access.
public struct CheckpointRequest: Codable, Sendable {
    public let id: UUID
    public let server: UUID
    public let session: String
    public let date: Date
    public let offer: UUID
    public init(server: UUID, session: String, date: Date, offer: UUID) {
        self.offer = offer
        id = UUID()
        self.server = server
        self.session = session
        self.date = date
    }
    public var name: String { "checkpoint-" + id.uuidString }
    public func letter() throws -> Letter { Letter(name, try JSONEncoder().encode(self)) }
}

public struct CheckpointSummary: Codable, Equatable, Sendable {
    public let changes: Int
    public let excluded: Int
    public let shared: Bool
}

public struct CheckpointReply: Codable, Equatable, Sendable {
    public let request: UUID
    public let session: String
    public let summary: CheckpointSummary?
    public init(_ request: CheckpointRequest, summary: CheckpointSummary?) {
        self.request = request.id
        self.session = request.session
        self.summary = summary?.shared == false ? summary : nil
    }
}

/// Counts and a window identifier only. Chat contents travel separately.
public struct CapacityOffer: Codable, Equatable, Sendable {
    public let token: String
    public let remaining, alternate: Double
    public var extraUsage: Bool?
    public let reset: TimeInterval?
    public let validUntil: TimeInterval

    public func current(at now: Date) -> Bool {
        let stamp = now.timeIntervalSince1970
        return (0...5).contains(remaining) && alternate > remaining && alternate <= 100 &&
            stamp < validUntil && validUntil <= stamp + 240 && (reset ?? .infinity) > stamp
    }
}

public struct ConversationInfo: Codable, Identifiable, Equatable, Sendable {
    public let id, revision: UUID
    public let provider, project, destination, session: String
    public let updated: TimeInterval
    public var agent: String { provider == "codex" ? "Codex" : "Claude" }
}

public struct SuccessorChat: Codable, Equatable, Sendable {
    public let info: ConversationInfo
    public let messages: [String]
    public let pending: Bool
}

/// Preview and approval travel separately from Desk, card data and ordinary checkpoints.
public struct IsolatedRequest: Codable, Sendable {
    public let id: UUID
    public let server: UUID
    public let session: String
    public let offer: UUID
    public let issued: TimeInterval
    public let action: String
    public let scope: String?
    public let ticket: UUID?
    public let indices: [Int]
    public let includeFile: Bool
    public let stopped: Bool?
    public let editDigest: String?
    public let projectKey: String?
    public let fileKey: String?
    public let taskMode: Bool?
    public let excluded: [Int]?
    public var window: String?
    public var conversation: Bool?
    public var note: String?
    public var candidates: [String]?

    public init(operation: String, server: UUID, session: String = "", offer: UUID = UUID(),
                scope: String? = nil, info: ConversationInfo? = nil, note: String? = nil, at: Date) {
        id = UUID()
        self.server = server
        self.session = info?.session ?? session
        self.offer = info?.revision ?? offer
        self.scope = scope
        self.note = note
        issued = at.timeIntervalSince1970
        action = operation
        ticket = info?.id
        indices = []
        includeFile = false
        stopped = nil
        editDigest = nil
        projectKey = nil
        fileKey = nil
        taskMode = nil
        excluded = nil
    }

    public init?(takingOver preview: IsolatedReply, selected: [Int], excluding: [Int], at: Date) {
        let data = preview.result
        guard let files = data.taskFiles, let excerpts = data.excerpts, data.scope != nil,
              excluding.count < files.count, selected == Array(Set(selected)).sorted(),
              excluding == Array(Set(excluding)).sorted(),
              excluding.allSatisfy(files.indices.contains), selected.allSatisfy(excerpts.indices.contains),
              selected.contains(where: { excerpts[$0].hasPrefix("Request\n") }) else { return nil }
        id = UUID()
        server = preview.server
        session = preview.session
        offer = preview.offer
        issued = at.timeIntervalSince1970
        action = "takeover"
        ticket = preview.id
        indices = selected
        excluded = excluding
        scope = data.scope
        stopped = true
        includeFile = true
        taskMode = true
        editDigest = data.taskDigest
        projectKey = data.projectKey
        fileKey = nil
    }

    public init(controlFor task: IsolatedRequest, cancel: Bool, at: Date) {
        id = UUID()
        server = task.server
        session = task.session
        offer = task.offer
        issued = at.timeIntervalSince1970
        action = cancel ? "cancel" : "progress"
        ticket = task.id
        indices = []
        excluded = nil
        scope = nil
        stopped = nil
        includeFile = false
        taskMode = nil
        editDigest = nil
        projectKey = nil
        fileKey = nil
    }

    /// A separate, single-use grant. Never send a path or file bytes back to the Mac.
    public init?(confirmingStopFor draft: IsolatedReply, at: Date) {
        guard let edit = draft.result.edit, draft.result.answer != nil else { return nil }
        taskMode = nil
        excluded = nil
        id = UUID()
        server = draft.server
        session = draft.session
        offer = draft.offer
        issued = at.timeIntervalSince1970
        action = "apply"
        ticket = draft.id
        indices = []
        scope = edit.scope
        stopped = true
        includeFile = true
        editDigest = edit.digest
        projectKey = draft.result.projectKey
        fileKey = draft.result.fileKey
    }

    public init(server: UUID, session: String, offer: UUID, at: Date,
                preview: IsolatedReply? = nil, indices: [Int] = [], includeFile: Bool = false, projectKey: String? = nil, fileKey: String? = nil, taskMode: Bool = false) {
        self.taskMode = taskMode ? true : nil
        excluded = nil
        self.id = UUID()
        self.server = server
        self.session = session
        self.offer = offer
        self.issued = at.timeIntervalSince1970
        self.action = preview == nil ? "preview" : "continue"
        self.scope = preview?.result.scope
        self.ticket = preview?.id
        self.indices = indices
        self.includeFile = includeFile
        self.projectKey = preview?.result.projectKey ?? projectKey
        self.fileKey = preview?.result.fileKey ?? fileKey
        stopped = nil
        editDigest = nil
    }

    public var name: String { "isolated-" + id.uuidString }
    public func letter() throws -> Letter { Letter(name, try JSONEncoder().encode(self)) }
}

public struct ReviewedEdit: Codable, Sendable {
    public let file, before, after, project, source, destination, scope: String

    public var digest: String {
        var hash = SHA256()
        for value in [file, before, after, project, source, destination, scope] {
            hash.update(data: Data(String(value.utf8.count).utf8))
            hash.update(data: Data([0]))
            hash.update(data: Data(value.utf8))
        }
        return Data(hash.finalize()).base64EncodedString()
    }
}

public struct IsolatedResult: Codable, Sendable {
    public var source: String?
    public var destination: String?
    public var scope: String?
    public var excerpts: [String]?
    public var project: String?
    public var answer: String?
    public var edit: ReviewedEdit?
    public var projects: [String: String]?
    public var files: [String: String]?
    public var fileKey: String?
    public var projectKey: String?
    public var applied: String?
    public var offers: [String: CapacityOffer]?
    public var conversations: [ConversationInfo]?
    public var chatRef: ConversationInfo?
    public var chat: SuccessorChat?
    public var taskFiles: [String]?
    public var branch: String?
    public var taskSummary: String?
    public var previewExpiresAt: TimeInterval?
    public var changed: [String]?
    public var finished: Bool?
    public var progress: String?
    public var taskDigest: String? {
        guard let taskFiles, let excerpts, let scope, let project, let branch, let source, let destination else { return nil }
        let data = [[scope, project, branch, source, destination, projectKey ?? ""], excerpts, taskFiles]
        guard let bytes = try? JSONEncoder().encode(data) else { return nil }
        return Data(SHA256.hash(data: bytes)).base64EncodedString()
    }
    public var problem: String?
    public init(problem: String) { self.problem = problem }
}

public struct IsolatedReply: Codable, Sendable {
    public let id: UUID
    public let server: UUID
    public let session: String
    public let offer: UUID
    public let result: IsolatedResult
    public init(_ request: IsolatedRequest, _ result: IsolatedResult) {
        (id, server, session, offer) = (request.id, request.server, request.session, request.offer)
        self.result = result
    }
    public var name: String { "isolatedResult-" + id.uuidString }
    public func letter() throws -> Letter { Letter(name, try JSONEncoder().encode(self)) }
    public func matches(_ request: IsolatedRequest) -> Bool {
        id == request.id && server == request.server && session == request.session && offer == request.offer
    }
}

extension IsolatedRequest {
    public var timingGroup: String? {
        guard ["preview","takeover","continue","apply"].contains(action) else { return nil }
        let direction = session.hasPrefix("claude:") ? "codex" : "claude"
        let family = session.contains(":demo-") ? "sample" : "regular"
        let mode = taskMode == true ? "task" : includeFile ? "file" : "brief"
        return [family, direction, action, mode].joined(separator: ".")
    }

    public func timedWork(_ durations: [String: TimeInterval]?) -> Work {
        let start = Date(timeIntervalSince1970: issued)
        let target = session.hasPrefix("claude:") ? "Codex" : "Claude"
        var work = Work(id: "handoff:" + id.uuidString, title: "Handoff", agent: nil,
                        steps: [], step: 0, line: "Continuing in " + target, state: .working,
                        question: nil, started: start, updated: start)
        if let key = timingGroup, let seconds = durations?[key], (1...700).contains(seconds) {
            work.estimatedFinish = start + seconds
        }
        return work
    }

    public static func statusLine(_ progress: String) -> String {
        // Older coordinators append elapsed seconds after the step number.
        guard progress.hasPrefix("Waiting for "), progress.contains(" · Step "),
              let tail = progress.range(of: #" · [0-9]+s$"#, options: .regularExpression) else { return progress }
        return String(progress[..<tail.lowerBound])
    }
}

/// Only aggregates travel with Desk. No titles, answers, or artifact locations.
public struct TaskTimings: Codable, Equatable, Sendable {
    public struct Row: Codable, Equatable, Sendable {
        public let label: String
        public let count: Int
        public let median: Double?

        public var value: String {
            guard let median else { return "No samples" }
            let duration = median < 1 ? "<1 sec" : Work.span(median)
            return "\(duration) · \(count) sample\(count == 1 ? "" : "s")"
        }
    }
    public let rows: [Row]
    public static let explanation = "From start to first shared result, from question to answer, and from interruption to resumed work. Only completed intervals count."
}
