import CloudKit
import Foundation
import Security

// The Mac and the phone meet in the person's own iCloud. Both apps compile this file.

/// What the Mac leaves for the phone.
public struct Desk: Codable, Equatable, Sendable {
    /// Opens the card, which reaches the phone another way.
    public var key: String
    public var work: [Work]
    public var isHidden: Bool
    public init(key: String, work: [Work], isHidden: Bool) { (self.key, self.work, self.isHidden) = (key, work, isHidden) }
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
    public static func answer(_ question: String) -> String { "answer-\(question)" }
    public static func picture(_ question: String) -> String { "picture-\(question)" }

    public var name: String
    public var body: Data
    public var file: URL?
    public init(_ name: String, _ body: Data = Data(), file: URL? = nil) { (self.name, self.body, self.file) = (name, body, file) }
    public func read<T: Decodable>(_ type: T.Type) -> T? { try? JSONDecoder().decode(type, from: body) }
}

public protocol Mailbox: Sendable {
    /// Everything left or changed since the last look.
    func news() async throws -> [Letter]
    func leave(_ letter: Letter) async throws
    func remove(_ names: [String]) async throws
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
                    letters.append(Letter(change.record.recordID.recordName, change.record.encryptedValues["body"] ?? Data(), file: (change.record["file"] as? CKAsset)?.fileURL))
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
        _ = try await database.modifyRecords(saving: [], deleting: names.map { .init(recordName: $0, zoneID: zone.zoneID) })
    }
}
