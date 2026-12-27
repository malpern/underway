import CryptoKit
import Foundation
import ImageIO
import Observation
import os
import UniformTypeIdentifiers
import UnderwayCore

/// `log show --predicate 'subsystem == "com.malpern.Underway"'`
let phoneLog = Logger(subsystem: "com.malpern.Underway", category: "phone")

/// Keeps the person's iPhone up to date, and takes its answers. The two meet in iCloud; the card goes through Apple's push.
/// Off until `~/.config/underway/phone.json` names the push keys to use.
@MainActor
final class PhoneLink {
    struct Setup: Codable {
        struct Key: Codable { var id: String; var file: String }
        var team: String
        var topic: String
        /// For Apple's live service, and the one for apps installed from Xcode.
        var key: Key?
        var trialKey: Key?
    }
    private struct Saved: Codable { var seal: String; var phone: PhoneCard; var chosen: Date?
        var refused: String? }

    private let setup: Setup
    private let board: Board
    private let store: Store
    private let mail: any Mailbox
    private let file: URL
    private let seal: Seal
    private var phone = PhoneCard()
    /// The person's last word on having the card, so it is acted on once.
    private var chosen: Date?
    private var endedCard: String?
    /// The phone's last address that Apple turned down. The phone may say it again.
    private var refused: String?
    private var shared: Desk?
    private var pictures: Set<String> = []
    private var isLooking = false, lookAgain = false, isSharing = false, isSending = false
    private var lookedAt = Date.distantPast, retryAfter = Date.distantPast, sharedAt = Date.distantPast
    private var passes: [String: (text: String, made: Date)] = [:]

    static func setup(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> Setup? {
        let place = environment["UNDERWAY_PHONE"].map { URL(filePath: $0) } ?? URL.homeDirectory.appending(path: ".config/underway/phone.json")
        return (try? Data(contentsOf: place)).flatMap { try? JSONDecoder().decode(Setup.self, from: $0) }
    }

    init(_ setup: Setup, board: Board, store: Store, mail: any Mailbox) {
        (self.setup, self.board, self.store, self.mail) = (setup, board, store, mail)
        file = store.folder.deletingLastPathComponent().appending(path: "phone.json")
        let saved = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
        seal = saved.flatMap { Seal(text: $0.seal) } ?? Seal()
        if let saved { (phone, chosen, refused) = (saved.phone, saved.chosen, saved.refused) }
        save()
    }

    func start() {
        Task { [weak self, board] in
            for await _ in Observations({ board.work }) {
                self?.send()
                await self?.share()
                // A burst of news is left once, not line by line.
                try? await Task.sleep(for: .seconds(2))
            }
        }
        Task { [weak self] in
            // News held back for pace, a card due to leave, and anything iCloud forgot to mention.
            while let self {
                self.send()
                let isAsking = self.board.work.contains { $0.state == .needsYou && $0.question != nil }
                // Looking leaves the work as well. Otherwise leave whatever changed while the last was on its way.
                let now = Date()
                if now.timeIntervalSince(self.lookedAt) > self.phone.patience(isAsking: isAsking, now: now) { await self.look() } else { await self.share() }
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    // MARK: iCloud

    private func save() {
        guard let data = try? JSONEncoder().encode(Saved(seal: seal.text, phone: phone, chosen: chosen, refused: refused)) else { return }
        // Private from the first byte: it holds the key.
        let fresh = file.appendingPathExtension("new")
        try? FileManager.default.removeItem(at: fresh)
        guard FileManager.default.createFile(atPath: fresh.path, contents: data, attributes: [.posixPermissions: 0o600]) else { return }
        _ = rename(fresh.path, file.path)
    }

    /// Reads what the phone left. Run it when iCloud says something changed, and now and then in case it didn't.
    func look() async {
        guard !isLooking else { lookAgain = true; return }
        isLooking = true
        defer { isLooking = false }
        repeat {
            lookAgain = false
            do {
                let now = Date(), letters = try await mail.news()
                for letter in letters { hear(letter, now) }
                try await mail.remove(letters.map(\.name).filter { $0.hasPrefix("answer-") })
                lookedAt = now
            } catch { phoneLog.error("iCloud can\'t be read: \(error, privacy: .public)") }
        } while lookAgain
        send()
        await share()
    }

    private func hear(_ letter: Letter, _ now: Date) {
        if letter.name == Letter.handset, let handset = letter.read(Handset.self) {
            phoneLog.notice("The phone is at \(handset.startToken?.prefix(6) ?? "no address", privacy: .public), its card \(handset.cardToken?.prefix(6) ?? "none", privacy: .public), ours \(self.phone.cardToken?.prefix(6) ?? "none", privacy: .public)")
            phone.meet(handset.startToken == refused ? nil : handset.startToken, isTrial: handset.isTrial, hasCard: handset.cardToken != nil)
            if let card = handset.vanished { phone.vanished(card, now: now) }
            // An old card's token must not be taken for the new one's.
            if let card = handset.cardToken, card != handset.vanished, card != endedCard { phone.cardToken = card }
            if let time = handset.chosen, time != chosen { chosen = time; phone.hide(handset.isHidden, now: now) }
            save()
        } else if letter.name.hasPrefix("answer-"), let answer = letter.read(Answer.self) {
            // Only a choice that was offered, and only while the question is open.
            guard (try? store.find(answer.work))?.question?.options.contains(where: { $0.label == answer.option }) == true else { return }
            _ = try? store.answer(answer.work, question: answer.question, with: answer.option)
            board.reload()
        }
    }

    /// Leaves the work where the phone's app can read it.
    private func share() async {
        let desk = Desk(key: seal.text, work: board.work, isHidden: phone.isHidden(at: Date()), isPartial: board.isPartial ? true : nil)
        guard !isSharing, desk != shared, shared.map({ !desk.isSmallNews(after: $0) }) ?? true || Date().timeIntervalSince(sharedAt) > 30, let body = try? JSONEncoder().encode(desk) else { return }
        isSharing = true
        defer { isSharing = false }
        do {
            let asked = Dictionary(desk.work.compactMap { work in work.question.flatMap { q in q.picture.map { (q.id, $0) } } }, uniquingKeysWith: { a, _ in a })
            for (id, url) in asked where !pictures.contains(id) {
                guard let small = Self.small(url) else { continue }
                let copy = FileManager.default.temporaryDirectory.appending(path: "underway-\(UUID().uuidString).jpg")
                defer { try? FileManager.default.removeItem(at: copy) }
                try small.write(to: copy)
                try await mail.leave(Letter(Letter.picture(id), file: copy))
                pictures.insert(id)
            }
            try await mail.leave(Letter(Letter.desk, body))
            (shared, sharedAt) = (desk, Date())
            let over = pictures.subtracting(asked.keys)
            try await mail.remove(over.map(Letter.picture))
            pictures.subtract(over)
        } catch { phoneLog.error("iCloud can\'t be written: \(error, privacy: .public)") }
    }

    private static func small(_ url: URL) -> Data? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 1400, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil }
        let data = NSMutableData()
        guard let file = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(file, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(file) ? data as Data : nil
    }

    // MARK: Telling the phone

    private func send() {
        let now = Date()
        guard !isSending, now >= retryAfter, let push = phone.next(board.work, now: now) else { return }
        isSending = true
        save()
        Task {
            let status = await post(push, now)
            phoneLog.notice("Card \(push.name, privacy: .public): \(status, privacy: .public)")
            isSending = false
            switch (push, status) {
            case (.end, 200), (.end, 410): endedCard = phone.cardToken; phone.forget()
            case (_, 200): break
            // The card is gone: swiped away. It stays away for the day.
            case (.update, 410): phone.hide(true, now: now)
            case (.start, 410): (refused, phone.startToken) = (phone.startToken, nil); phone.forget()
            default:
                phoneLog.error("The card was not sent: \(status, privacy: .public)")
                phone.failed(push)
                retryAfter = now + 60
            }
            save()
            send()
            await share()
        }
    }

    private struct Box: Encodable { var box: Data }
    private struct Empty: Encodable {}
    private struct Payload: Encodable {
        struct Alert: Encodable { var title = "", body = "" }
        struct Aps: Encodable {
            var timestamp: Int
            var event: String
            var content: Box?
            var type: String?, attributes: Empty?, alert: Alert?, token: Int?
            var stale: Int?, dismissal: Int?
            enum CodingKeys: String, CodingKey {
                case timestamp, event, attributes, alert
                case content = "content-state", type = "attributes-type", token = "input-push-token", stale = "stale-date", dismissal = "dismissal-date"
            }
        }
        var aps: Aps
    }

    private func post(_ push: PhoneCard.Push, _ now: Date) async -> Int {
        let time = Int(now.timeIntervalSince1970)
        var aps: Payload.Aps, token = phone.cardToken, priority = "10"
        do {
            switch push {
            case .start(let card):
                // The empty alert is what lets it start at all, and what keeps it quiet.
                aps = .init(timestamp: time, event: "start", content: .init(box: try seal.close(card)), type: "CardAttributes", attributes: .init(), alert: .init(), token: 1)
                token = phone.startToken
            case .update(let card, let soon):
                aps = .init(timestamp: time, event: "update", content: .init(box: try seal.close(card)))
                if !soon { priority = "5" }
            case .end: aps = .init(timestamp: time, event: "end", dismissal: 1)
            }
            // This Mac asleep or off: after an hour the card stops claiming to be current.
            if aps.event != "end" { aps.stale = time + 3600 }
            guard let token else { return 0 }
            let body = try JSONEncoder().encode(Payload(aps: aps))
            // Apple runs a live and a test service, and an address works on one. After a change of builds the phone can still
            // hold the other kind, so being unknown to one isn't the last word.
            var status = 0
            for trial in [phone.isTrial, !phone.isTrial] where trial == phone.isTrial || (trial ? setup.trialKey : setup.key) != nil {
                status = try await post(body, to: token, trial: trial, priority: priority, now)
                if status != Self.unknown { return status }
            }
            // It won't start working. Wait for the phone to give a new one.
            if case .start = push { return 410 }
            return 400
        } catch { return 0 }
    }

    private static let unknown = -1

    private func post(_ body: Data, to token: String, trial: Bool, priority: String, _ now: Date) async throws -> Int {
        guard let url = URL(string: "https://api.\(trial ? "sandbox." : "")push.apple.com/3/device/\(token)") else { return 0 }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.httpBody = body
        for (name, value) in ["authorization": "bearer \(try passport(trial, now))", "apns-push-type": "liveactivity",
                              "apns-topic": "\(setup.topic).push-type.liveactivity", "apns-priority": priority] { request.setValue(value, forHTTPHeaderField: name) }
        let (reply, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status != 200 { phoneLog.error("Apple's \(trial ? "test" : "live", privacy: .public) service says: \(String(decoding: reply.prefix(200), as: UTF8.self), privacy: .public)") }
        return status == 400 && String(decoding: reply, as: UTF8.self).contains("BadDeviceToken") ? Self.unknown : status
    }

    /// What shows Apple who is sending. Good for an hour, and Apple minds a new one too often.
    private func passport(_ trial: Bool, _ now: Date) throws -> String {
        guard let key = trial ? setup.trialKey : setup.key else { throw CocoaError(.fileNoSuchFile) }
        if let old = passes[key.id], now.timeIntervalSince(old.made) < 2700 { return old.text }
        func plain(_ data: Data) -> String { data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
        let secret = try P256.Signing.PrivateKey(pemRepresentation: String(contentsOf: URL(filePath: NSString(string: key.file).expandingTildeInPath), encoding: .utf8))
        let claim = plain(Data(#"{"alg":"ES256","kid":"\#(key.id)"}"#.utf8)) + "." + plain(Data(#"{"iss":"\#(setup.team)","iat":\#(Int(now.timeIntervalSince1970))}"#.utf8))
        let text = claim + "." + plain(try secret.signature(for: Data(claim.utf8)).rawRepresentation)
        passes[key.id] = (text, now)
        return text
    }
}
