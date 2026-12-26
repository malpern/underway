import CryptoKit
import Foundation

// What the Mac and the phone say to each other. Both apps compile this file.

/// Seals everything that leaves either device. Apple carries the card and can't read it.
public struct Seal: Sendable {
    /// Keeps a message meant for one side from being played back at the other.
    public enum Lane: String, Sendable { case card, toMac, toPhone }

    private let key: SymmetricKey
    public let text: String

    public init() { self.init(key: SymmetricKey(size: .bits256)) }
    public init?(text: String) {
        guard let data = Data(base64Encoded: text), data.count == 32 else { return nil }
        self.init(key: SymmetricKey(data: data))
    }
    private init(key: SymmetricKey) {
        self.key = key
        text = key.withUnsafeBytes { Data($0) }.base64EncodedString()
    }

    public func close(_ value: some Encodable, _ lane: Lane) throws -> Data {
        guard let box = try AES.GCM.seal(JSONEncoder().encode(value), using: key, authenticating: Data(lane.rawValue.utf8)).combined else { throw CocoaError(.coderInvalidValue) }
        return box
    }
    public func open<T: Decodable>(_ type: T.Type, from data: Data, _ lane: Lane) throws -> T {
        try JSONDecoder().decode(type, from: AES.GCM.open(.init(combined: data), using: key, authenticating: Data(lane.rawValue.utf8)))
    }
}

/// The one card on the phone: the work that matters most, and how much else is going on.
public struct Card: Codable, Hashable, Sendable {
    public var id: String
    public var title: String
    public var line: String
    public var steps: [String]
    public var step: Int
    public var state: Work.State
    public var started: Date
    /// Set once it is finished.
    public var took: String?
    public var others: Int
    public var question: String?
    public var options: [String]
    public var recommended: String?

    /// Work silent for this long is taken for dead, so it doesn't hold the card up all day.
    static let forgotten: TimeInterval = 7200

    public init?(_ all: [Work], now: Date) {
        let live = all.filter { $0.state != .working || now.timeIntervalSince($0.updated) < Self.forgotten }
        guard let lead = live.first else { return nil }
        // Apple allows four kilobytes in all, sealed.
        func cut(_ text: String, _ most: Int) -> String { text.count > most ? text.prefix(most - 1) + "…" : text }
        id = lead.id
        title = cut(lead.title, 80)
        line = cut(lead.isSilent(at: now) ? "No news for a while" : lead.subtitle(at: now), 220)
        steps = lead.steps.prefix(12).map { cut($0, 24) }
        step = lead.step
        state = lead.state
        started = lead.started
        took = lead.state == .done ? lead.elapsed(at: now) : nil
        others = live.count - 1
        let open = lead.state == .needsYou ? lead.question : nil
        question = open?.id
        options = open?.options.map(\.label) ?? []
        // Too long to press with confidence on a small card: the app has the room.
        if options.contains(where: { $0.count > 60 }) { options = [] }
        recommended = open?.recommended
    }
}

/// Phone to Mac.
public struct Note: Codable, Sendable {
    public enum Kind: Codable, Sendable {
        case fetch
        case register(start: String?, card: String?, isTrial: Bool)
        case answer(work: String, question: String, option: String)
        case picture(work: String)
        /// A card, by its token, left the screen.
        case vanished(card: String)
        /// The person asked for the card back, or to be without it today.
        case hide(Bool)
    }
    public var kind: Kind
    public var time: Date
    public init(_ kind: Kind, time: Date = Date()) { (self.kind, self.time) = (kind, time) }
    public func isFresh(at now: Date) -> Bool { abs(now.timeIntervalSince(time)) < 300 }
}

/// Mac to phone.
public struct Reply: Codable, Sendable {
    public var work: [Work]
    public var isHidden: Bool
    /// False when the question had already been settled.
    public var accepted: Bool
    public var picture: Data?
    public init(work: [Work], isHidden: Bool, accepted: Bool = true, picture: Data? = nil) {
        (self.work, self.isHidden, self.accepted, self.picture) = (work, isHidden, accepted, picture)
    }
}

/// Decides what the phone is sent, and when. Never anything that disturbs: a card is
/// started with an empty alert, because Apple drops a start without one, and changes have none.
public struct PhoneCard: Codable, Equatable, Sendable {
    public enum Push: Equatable, Sendable { case start(Card), update(Card, soon: Bool), end }

    public var startToken: String?
    public var cardToken: String?
    public var isTrial = false
    public private(set) var hiddenUntil: Date?
    public private(set) var started: Date?
    private var sent: Card?
    private var sentAt: Date?
    private var restingSince: Date?
    private var isEnding = false

    /// Ordinary news waits this long, so a chatty agent doesn't use up what Apple allows.
    static let pace: TimeInterval = 15
    /// How long a finished card stays, and an empty one, in case more work follows.
    static let afterDone: TimeInterval = 900, afterEmpty: TimeInterval = 120
    /// Apple ends a card after eight hours, so it is replaced a little before.
    static let life: TimeInterval = 7.75 * 3600

    public init() {}

    public func isHidden(at now: Date) -> Bool { hiddenUntil.map { now < $0 } ?? false }

    public mutating func hide(_ hidden: Bool, now: Date, calendar: Calendar = .current) {
        hiddenUntil = hidden ? calendar.nextDate(after: now, matching: DateComponents(hour: 4), matchingPolicy: .nextTime) : nil
        if hidden { forget() }
    }

    /// The card is no longer on the phone.
    public mutating func forget() { (cardToken, started, sent, sentAt, restingSince, isEnding) = (nil, nil, nil, nil, nil, false) }

    /// Swiped away, it stays away until tomorrow. Ended by this Mac, it just ended.
    public mutating func vanished(_ card: String, now: Date) {
        if card == cardToken, !isEnding { hide(true, now: now) }
    }

    /// What to send now. Call it when the work changes and every so often.
    public mutating func next(_ work: [Work], now: Date) -> Push? {
        guard startToken != nil, !isHidden(at: now) else { return nil }
        let card = Card(work, now: now)
        let isResting = card == nil || card?.state == .done
        restingSince = isResting ? restingSince ?? now : nil
        guard let started else {
            guard let card, !isResting else { return nil }
            (self.started, sent, sentAt) = (now, card, now)
            return .start(card)
        }
        guard cardToken != nil else {
            // The phone hasn't said where to send changes. Apple has ended that card by now.
            if now.timeIntervalSince(started) > Self.life { forget() }
            return nil
        }
        let rested = restingSince.map { now.timeIntervalSince($0) } ?? 0
        if now.timeIntervalSince(started) > Self.life || rested >= Self.afterDone
            || (card == nil && (rested >= Self.afterEmpty || sent?.state == .needsYou || sent?.state == .stuck)) {
            isEnding = true
            return .end
        }
        guard let card, card != sent else { return nil }
        let soon = card.state != sent?.state || card.question != sent?.question
        guard soon || now.timeIntervalSince(sentAt ?? .distantPast) >= Self.pace else { return nil }
        (sent, sentAt) = (card, now)
        return .update(card, soon: soon)
    }

    /// Apple didn't take it, so it counts as not sent.
    public mutating func failed(_ push: Push) {
        if case .start = push { forget() } else { (sent, sentAt) = (nil, sentAt) }
    }
}
