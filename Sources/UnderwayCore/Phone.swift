import CryptoKit
import Foundation

// The card on the phone, and when it changes. Both apps compile this file.

/// Seals the card, so Apple carries it and can't read it.
public struct Seal: Sendable {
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

    public func close(_ value: some Encodable) throws -> Data {
        guard let box = try AES.GCM.seal(JSONEncoder().encode(value), using: key).combined else { throw CocoaError(.coderInvalidValue) }
        return box
    }
    public func open<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try JSONDecoder().decode(type, from: AES.GCM.open(.init(combined: data), using: key))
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
    public var estimatedFinish: Date?
    public var estimating: Bool?
    public var started: Date
    /// Set once it is finished.
    public var took: String?
    public var others: Int
    public var isAllDone: Bool
    public var question: String?
    public var options: [String]
    public var recommended: String?
    /// Nothing runs any more, and the newest of it waits for the person's next message.
    public var isYourTurn: Bool?
    public var isPaused: Bool?
    public var isCompacting: Bool?
    /// Opens its conversation on the phone.
    public var link: URL?

    /// Work silent for this long is taken for dead, so it doesn't hold the card up all day.
    static let forgotten: TimeInterval = 7200
    public init?(_ all: [Work], now: Date) {
        var live = all.filter { $0.isVisible(at: now) && ($0.state != .working || $0.isCompacting == true || now.timeIntervalSince($0.updated) < Self.forgotten) }
        let isBusy = live.contains { $0.state != .done && $0.isYourTurn != true }
        live.removeAll { isBusy && ($0.grouped(at: now) || $0.isPaused) }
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
        estimatedFinish = lead.forecast(at: now)
        estimating = lead.showsEstimate(at: now) && estimatedFinish == nil ? true : nil
        took = lead.state == .done ? lead.elapsed(at: now) : nil
        // Said as "more running", so only what runs is counted.
        others = live.filter { $0.isRunning && $0.id != lead.id }.count
        isYourTurn = lead.isYourTurn
        isPaused = lead.isPaused ? true : nil
        isCompacting = lead.isCompacting
        link = lead.link
        isAllDone = !isBusy
        let open = lead.state == .needsYou ? lead.question : nil
        question = open?.id
        options = open?.options.map(\.label) ?? []
        // Too long to press with confidence on a small card: the app has the room.
        if options.contains(where: { $0.count > 60 }) { options = [] }
        recommended = open?.recommended
    }
}

/// A tap on the card always opens Underway first, which passes it on.
public extension Card {
    var request: Work.Request? {
        Work.request(state: state, line: line, hasQuestion: question != nil)
    }

    var approvalDetail: String? {
        Work.approvalDetail(state: state, line: line, hasQuestion: question != nil)
    }

    /// Nil opens Underway itself: a question is answered there.
    var tap: URL? {
        guard question == nil, let link else { return nil }
        var tap = URLComponents(string: "underway://open")
        tap?.queryItems = [.init(name: "link", value: link.absoluteString)]
        return tap?.url
    }

    /// Only ever a conversation in Claude or ChatGPT, whatever the tap says.
    static func link(from tap: URL) -> URL? {
        guard tap.scheme == "underway", let text = URLComponents(url: tap, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "link" })?.value,
              text.hasPrefix("https://claude.ai/code/") || text.hasPrefix("https://chatgpt.com/codex/") else { return nil }
        return URL(string: text)
    }
}

/// Decides what the phone is sent, and when. Never anything that disturbs: a card is
/// started with an empty alert, because Apple drops a start without one, and changes have none.
public struct PhoneCard: Codable, Equatable, Sendable {
    public enum Push: Equatable, Sendable { case start(Card), update(Card, soon: Bool), end
        public var name: String { switch self { case .start: "started"; case .update: "changed"; case .end: "ended" } }
    }

    /// A line at Apple that a card listens on from the start, so changes reach it without the phone first saying where to
    /// send them. iOS doesn't always wake the app to say it, and such a card stood still for hours.
    public struct Channel: Codable, Equatable, Sendable {
        public var id: String
        /// Made at Apple's test service, which knows nothing of the live one's.
        public var isTrial: Bool
        public init(id: String, isTrial: Bool) { (self.id, self.isTrial) = (id, isTrial) }
    }

    public var startToken: String?
    /// The card as the phone last told of it: its own address, or its channel.
    public var cardToken: String?
    /// Nil when Apple wouldn't make one. Then the card waits for the phone to say where it is.
    public var channel: Channel?
    /// Lines no card listens on any more, to be closed.
    public var spent: [Channel]?
    public var isTrial = false
    public private(set) var hiddenUntil: Date?
    public private(set) var started: Date?
    private var sent: Card?
    private var sentAt: Date?
    private var restingSince: Date?
    /// The work on the card, and since when.
    private var lead: String?
    private var leadSince: Date?
    /// What was left of Apple's allowance for this channel, and when.
    private var left: Double?
    private var leftAt: Date?
    private var isEnding = false

    /// Ordinary news waits this long, so a chatty agent doesn't use up what Apple allows.
    static let pace: TimeInterval = 15
    /// What an agent happens to be doing changes all the time, and matters less than what it chose to report.
    static let idlePace: TimeInterval = 60
    /// Work keeps the card at least this long. With several agents busy, the first of the list changes all the time.
    static let hold: TimeInterval = 120
    /// Measured in December 2026: a channel takes ten changes at once, then one a minute, and refuses the
    /// rest. Ordinary news leaves some, so a question never has to wait.
    static let allowance = 10.0, refill: TimeInterval = 65, reserve = 3.0
    /// How long a finished card stays, and an empty one, in case more work follows.
    static let afterDone: TimeInterval = 900, afterEmpty: TimeInterval = 120
    /// Apple ends a card after eight hours, so it is replaced a little before.
    static let life: TimeInterval = 7.75 * 3600

    public init() {}

    public func isHidden(at now: Date) -> Bool { hiddenUntil.map { now < $0 } ?? false }

    /// How long the Mac may go without reading what the phone left. iCloud's nudges can be minutes late,
    /// which is too long for someone who has just answered, or asked for the card back.
    public func patience(isAsking: Bool, now: Date) -> TimeInterval { isAsking || isHidden(at: now) ? 14 : 300 }

    public mutating func hide(_ hidden: Bool, now: Date, calendar: Calendar = .current) {
        hiddenUntil = hidden ? calendar.nextDate(after: now, matching: DateComponents(hour: 4), matchingPolicy: .nextTime) : nil
        if hidden { forget() }
    }

    /// The card is no longer on the phone.
    public mutating func forget() {
        if let channel { spent = (spent ?? []) + [channel] }
        channel = nil
        (cardToken, started, sent, sentAt, restingSince, isEnding) = (nil, nil, nil, nil, nil, false)
        (lead, leadSince, left, leftAt) = (nil, nil, nil, nil)
    }

    /// The phone says how to reach it. A new app there has no card, whatever the old one had.
    public mutating func meet(_ token: String?, isTrial trial: Bool, hasCard: Bool, said: Date? = nil) {
        let isNewApp = trial != isTrial || (token != nil && token != startToken && !hasCard)
        // iOS drops the card when the app is updated.
        // Before it has told of the card, only word from well after the start counts: the card may still be on its way.
        let isLate = started.flatMap { start in said.map { $0.timeIntervalSince(start) > 60 } } ?? false
        let lostCard = (cardToken != nil || isLate) && !hasCard
        if isNewApp || lostCard { forget() }
        if token != nil || trial != isTrial { startToken = token }
        isTrial = trial
    }

    /// Swiped away, it stays away until tomorrow. Ended by this Mac, it just ended.
    public mutating func vanished(_ card: String, now: Date) {
        if card == cardToken || card == channel?.id, !isEnding { hide(true, now: now) }
    }

    /// The work on the card first, unless its time is up or something the person should know at once goes before it.
    private func held(_ work: [Work], now: Date) -> [Work] {
        if work.first?.id.hasPrefix("handoff:") == true { return work }
        guard let leadSince, now.timeIntervalSince(leadSince) < Self.hold, work.first?.state == .working,
              let place = work.firstIndex(where: { $0.id == lead }) else { return work }
        var work = work
        work.insert(work.remove(at: place), at: 0)
        return work
    }

    private func left(at now: Date) -> Double {
        guard let left, let leftAt else { return Self.allowance }
        return min(Self.allowance, left + now.timeIntervalSince(leftAt) / Self.refill)
    }

    private mutating func show(_ card: Card, now: Date) {
        if card.id != lead { (lead, leadSince) = (card.id, now) }
        (sent, sentAt) = (card, now)
    }

    /// What to send now. Call it when the work changes and every so often.
    public mutating func next(_ work: [Work], now: Date, inboxChanged: Bool = false) -> Push? {
        guard startToken != nil, !isHidden(at: now) else { return nil }
        let card = Card(held(work, now: now), now: now)
        let leavingHandoff = sent?.id.hasPrefix("handoff:") == true && card?.id != sent?.id
        let isResting = card?.isAllDone ?? true
        restingSince = isResting ? restingSince ?? now : nil
        guard let started else {
            guard let card, !isResting else { return nil }
            self.started = now
            show(card, now: now)
            return .start(card)
        }
        guard cardToken != nil || channel != nil else {
            // The phone hasn't said where to send changes. Apple has ended that card by now.
            if now.timeIntervalSince(started) > Self.life { forget() }
            return nil
        }
        let rested = restingSince.map { now.timeIntervalSince($0) } ?? 0
        if now.timeIntervalSince(started) > Self.life || rested >= Self.afterDone
            || (card == nil && (leavingHandoff || inboxChanged || rested >= Self.afterEmpty || sent?.state == .needsYou || sent?.state == .stuck)) {
            isEnding = true
            return .end
        }
        guard let card, card != sent else { return nil }
        let requestChanged = card.request != sent?.request || card.approvalDetail != sent?.approvalDetail ||
            (card.request != nil && card.id != sent?.id)
        let soon = leavingHandoff || card.isPaused != sent?.isPaused || inboxChanged || requestChanged || card.isCompacting != sent?.isCompacting || card.state != sent?.state || card.question != sent?.question || card.isYourTurn != sent?.isYourTurn
        let enteringHandoff = card.id.hasPrefix("handoff:") && card.id != sent?.id
        guard soon || enteringHandoff || now.timeIntervalSince(sentAt ?? .distantPast) >= (card.id.contains(":") ? Self.idlePace : Self.pace) else { return nil }
        // Leave room to restore the prior card and still protect decision updates.
        guard soon || channel == nil || left(at: now) >= Self.reserve + (enteringHandoff ? 2 : 0) else { return nil }
        (left, leftAt) = (max(0, left(at: now) - 1), now)
        show(card, now: now)
        return .update(card, soon: soon)
    }

    /// Apple didn't take it, so it counts as not sent.
    public mutating func failed(_ push: Push) {
        if case .start = push { return forget() }
        sent = nil
        // Most likely more than Apple allows.
        if channel != nil { left = 0 }
    }
}
