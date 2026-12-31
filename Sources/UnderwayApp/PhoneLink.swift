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
    private struct Delivery: Codable {
        let result: IsolatedReply
        let expires: Date
    }
    private var deliveries: [String: Delivery] = [:]
    private var delivering = false
    private struct Saved: Codable { var seal: String; var phone: PhoneCard; var chosen: Date?
        var refused: String?, ended: String?
        var results: [String: Delivery]? }

    private let setup: Setup
    private let board: Board
    private let store: Store
    private let mail: any Mailbox
    private let file: URL
    private let seal: Seal
    private var phone = PhoneCard()
    private var cleanup: [String: Date] = [:]
    /// The person's last word on having the card, so it is acted on once.
    private var chosen: Date?
    /// The last card this Mac took down. The phone may go on naming it, also after this Mac restarts.
    private var endedCard: String?
    /// The phone's last address that Apple turned down. The phone may say it again.
    private var refused: String?
    private let permissions = ThreadPermissions(control: CodexControl())
    private var pendingFeedback: [String: Letter] = [:]
    private var pendingChanges: [String: [Dismissal]] = [:]
    private var pendingDismissals: [String: Work.Block] = [:]
    private var shared: Desk?
    private let gallery = GalleryDelivery()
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
        deliveries = saved?.results ?? [:]
        if let saved { (phone, chosen, refused, endedCard) = (saved.phone, saved.chosen, saved.refused, saved.ended) }
        save()
    }

    func pollInterval(at now: Date) -> TimeInterval {
        let asking = board.work.contains { $0.state == .needsYou && $0.question != nil }
        // A phone request has only 45 seconds. A delayed push must not
        // leave an offered handoff waiting for the five-minute idle poll.
        let handoff = !board.checkpoints.offers.isEmpty || board.checkpoints.running != nil
        return phone.patience(isAsking: asking || handoff, now: now)
    }

    func start() {
        Task { [weak self, board] in
            for await _ in Observations({ (board.displayed, board.inbox, board.lowCapacity, board.feedback.receipts) }) {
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
                // Looking leaves the work as well. Otherwise leave whatever changed while the last was on its way.
                let now = Date()
                if now.timeIntervalSince(self.lookedAt) > self.pollInterval(at: now) { await self.look() } else { await self.share() }
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    // MARK: iCloud

    private func save() {
        guard let data = try? JSONEncoder().encode(Saved(seal: seal.text, phone: phone, chosen: chosen, refused: refused, ended: endedCard, results: deliveries)) else { return }
        // Private from the first byte: it holds the key.
        let fresh = file.appendingPathExtension("new")
        try? FileManager.default.removeItem(at: fresh)
        guard FileManager.default.createFile(atPath: fresh.path, contents: data, attributes: [.posixPermissions: 0o600]) else { return }
        _ = rename(fresh.path, file.path)
    }

    // Only the write receipt survives a delivery failure. Never replay an approval.
    func deliverEdit(_ reply: IsolatedReply) async {
        guard reply.result.edit == nil, reply.result.excerpts == nil, reply.result.answer == nil, reply.result.chat == nil,
              reply.result.problem != nil || reply.result.applied != nil || reply.result.taskSummary != nil else { return }
        deliveries[reply.name] = Delivery(result: reply, expires: Date() + 900)
        save()
        await flushEdits()
    }

    private func flushEdits() async {
        guard !delivering, !deliveries.isEmpty else { return }
        delivering = true
        defer { delivering = false; save() }
        for (name, entry) in deliveries {
            if entry.expires <= Date() { deliveries[name] = nil; continue }
            do {
                try await mail.leave(entry.result.letter())
                cleanup[name] = entry.expires
                deliveries[name] = nil
            } catch { phoneLog.error("Will retry delivery of the edit result.") }
        }
    }

    private func showTaskProgress(_ request: IsolatedRequest) async {
        let name = "taskProgress-" + request.id.uuidString
        var last: String?
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            guard let running = board.checkpoints.running, running.request.id == request.id else { return }
            if board.handoff == nil {
                board.handoff = request.timedWork(store.handoffDurations())
            }
            let query = IsolatedRequest(controlFor: request, cancel: false, at: Date())
            guard let result = try? await IsolatedHelper.installed.run(query, running.path),
                  let progress = result.progress, progress != last, !Task.isCancelled else { continue }
            do {
                try await mail.leave(Letter(name, try JSONEncoder().encode(IsolatedReply(request, result))))
                cleanup[name] = Date() + 900
                last = progress
            } catch { phoneLog.error("Task progress unavailable.") }
        }
    }

    /// Reads what the phone left. Run it when iCloud says something changed, and now and then in case it didn't.
    func look() async {
        guard !isLooking else { lookAgain = true; return }
        isLooking = true
        defer { isLooking = false }
        repeat {
            lookAgain = false
            do {
                await flushEdits()
                let now = Date(), letters = try await mail.news()
                for letter in letters {
                    if letter.name.hasPrefix("feedback-") { pendingFeedback[letter.name] = letter }
                    gallery.observe(letter)
                    hear(letter, now)
                    if let change = letter.change { pendingChanges[letter.name] = [change] }
                    if let batch = letter.batch { pendingChanges[letter.name] = batch }
                    if let block = letter.dismissal { pendingDismissals[letter.name] = block }
                }
                // CloudKit advances the change token on read. Retry local failures independently.
                var consumed = letters.map(\.name).filter { $0.hasPrefix("answer-") }
                if !pendingChanges.isEmpty {
                    try board.apply(pendingChanges.values.flatMap { $0 })
                    consumed.append(contentsOf: pendingChanges.keys)
                }
                for letter in pendingFeedback.values {
                    if let packet = letter.read(Feedback.self), packet.name == letter.name, packet.valid,
                       (-60...86400).contains(now.timeIntervalSince(packet.issued)),
                       !board.feedback.accept(packet) { continue }
                    consumed.append(letter.name)
                }
                for letter in letters where letter.name.hasPrefix("mode-") {
                    await permissions.handle(letter, local: board.localCodex)
                    consumed.append(letter.name)
                }
                // A local scan must not hold up a permission or answer. The
                // checkpoint handler admits only one running process.
                for letter in letters where letter.name.hasPrefix("checkpoint-") {
                    Task { [weak self] in
                        guard let self else { return }
                        await board.checkpoints.handle(letter, directories: board.localProjects)
                        await share()
                    }
                    consumed.append(letter.name)
                }
                for letter in letters where letter.name.hasPrefix("isolatedResult-") || letter.name.hasPrefix("taskProgress-") {
                    cleanup[letter.name] = (letter.left ?? now) + 900
                }
                for letter in letters where letter.name.hasPrefix("isolated-") {
                    Task { [weak self] in
                        guard let self, let request = letter.read(IsolatedRequest.self) else { return }
                        let preview = request.action == "preview"
                        if preview {
                            if Date().timeIntervalSince1970 - request.issued >= 45 {
                                phoneLog.notice("Preview received after the request deadline")
                            } else {
                                phoneLog.notice("Preview received")
                            }
                        }
                        let progress = Task {
                            if request.action == "takeover" { await showTaskProgress(request) }
                        }
                        defer { progress.cancel() }
                        guard let reply = await board.checkpoints.isolated(
                            letter, directories: board.localProjects) else {
                            if preview { phoneLog.notice("Preview ignored by request validation") }
                            return
                        }
                        if board.checkpoints.running?.request.id != request.id,
                           board.handoff?.id == "handoff:" + request.id.uuidString { board.handoff = nil }
                        store.recordHandoff(request, result: reply.result, started: Date(timeIntervalSince1970: request.issued))
                        if (["keep","wait"].contains(request.action) && reply.result.progress == "Saved") ||
                           reply.result.chat != nil || reply.result.finished == true {
                            board.clearOffer(request)
                        }
                        if request.action == "apply" || request.action == "takeover" {
                            await deliverEdit(reply)
                            await share()
                            return
                        }
                        do {
                            try await mail.leave(reply.letter())
                            if preview {
                                if reply.result.problem == nil { phoneLog.notice("Preview delivered to iCloud") }
                                else { phoneLog.notice("Preview refusal delivered to iCloud") }
                            }
                            cleanup[reply.name] = Date() + 900
                        } catch { phoneLog.error("Could not deliver the isolated result.") }
                        await share()
                    }
                    consumed.append(letter.name)
                }
                let expired = cleanup.filter { $0.value <= now }.map(\.key)
                consumed += expired
                for (name, block) in pendingDismissals {
                    do {
                        try store.dismiss(block)
                        consumed.append(name)
                    } catch { phoneLog.error("Couldn’t dismiss an alert. Will retry.") }
                }
                if !pendingDismissals.isEmpty { board.reload() }
                try await mail.remove(consumed)
                for name in expired { cleanup[name] = nil }
                for name in consumed { pendingFeedback[name] = nil; pendingDismissals[name] = nil; pendingChanges[name] = nil }
                lookedAt = now
            } catch { phoneLog.error("iCloud can\'t be read: \(error, privacy: .public)") }
        } while lookAgain
        send()
        await share()
    }

    private func hear(_ letter: Letter, _ now: Date) {
        if letter.name == Letter.handset, let handset = letter.read(Handset.self) {
            phoneLog.notice("The phone is at \(handset.startToken?.prefix(6) ?? "no address", privacy: .public), its card \(handset.cardToken?.prefix(6) ?? "none", privacy: .public), ours \(self.phone.cardToken?.prefix(6) ?? "none", privacy: .public)")
            phone.meet(handset.startToken == refused ? nil : handset.startToken, isTrial: handset.isTrial, hasCard: handset.cardToken != nil, said: letter.left)
            if let card = handset.vanished { phone.vanished(card, now: now) }
            // An old card's token must not be taken for the new one's.
            if let card = handset.cardToken, card != handset.vanished, card != endedCard, phone.channel == nil || card == phone.channel?.id { phone.cardToken = card }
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
        var desk = Desk(key: seal.text, work: board.phoneWork, isHidden: phone.isHidden(at: Date()), isPartial: board.isPartial ? true : nil)
        desk.feedbackReceipts = board.feedback.receipts
        desk.taskTimings = try? store.taskTimings()
        desk.handoffDurations = store.handoffDurations()
        desk.inbox = board.inbox
        desk.supportsGroups = true
        desk.isolatedReview = FileManager.default.isExecutableFile(atPath: IsolatedHelper.executable.path) ? true : nil
        if desk.isolatedReview == true,
           let build = Bundle(path: "/Applications/Little Herd.app")?.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
           (Int(build) ?? 0) >= 119 { desk.taskHandoff = true }
        if IsolatedHelper.supportsContinuity {
            desk.continuity = true
            if !board.lowCapacity.isEmpty { desk.lowCapacity = board.lowCapacity }
        }
        desk.checkpointServer = board.checkpoints.server
        desk.checkpointReplies = board.checkpoints.replies
        desk.checkpointOffers = board.checkpoints.offers.filter { board.localProjects[$0.key] != nil }
        desk.modeServer = permissions.server
        desk.modeReply = permissions.reply
        desk.prompts = board.prompts.filter { session, _ in board.work.contains { $0.session == session } }
        if let shared { gallery.sync(shared.work, store: store, mail: mail) }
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
            if !board.samples.isEmpty {
                let count = board.samples.filter { desk.lowCapacity?[$0.id]?.current(at: Date()) == true && desk.checkpointOffers?[$0.id] != nil }.count
                phoneLog.notice("Rehearsal offers delivered to iCloud: \(count, privacy: .public)")
            }
            (shared, sharedAt) = (desk, Date())
            gallery.sync(desk.work, store: store, mail: mail)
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

    private var sentInbox = Inbox()

    private func send() {
        let now = Date()
        guard !isSending, now >= retryAfter, let push = phone.next(board.displayed, now: now, inboxChanged: sentInbox != board.inbox) else { return }
        let sendingInbox = board.inbox
        isSending = true
        save()
        Task {
            let (status, channel) = await post(push, now)
            phoneLog.notice("Card \(push.name, privacy: .public): \(status, privacy: .public)\((channel ?? self.phone.channel) == nil ? "" : ", on a channel", privacy: .public)")
            isSending = false
            if status == 200 { sentInbox = sendingInbox }
            if status != 200, let channel { phone.spent = (phone.spent ?? []) + [channel] }
            switch (push, status) {
            case (.end, 200), (.end, 410): endedCard = phone.channel?.id ?? phone.cardToken; phone.forget()
            case (.start, 200):
                phone.channel = channel
                await closeSpent(now)
            case (_, 200): break
            // The card is gone: swiped away. It stays away for the day.
            case (.update, 410) where phone.channel == nil: phone.hide(true, now: now)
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
    private struct Attributes: Encodable { var channel: String? }
    private struct Payload: Encodable {
        struct Alert: Encodable { var title = "", body = "" }
        struct Aps: Encodable {
            var timestamp: Int
            var event: String
            var content: Box?
            var type: String?, attributes: Attributes?, alert: Alert?, token: Int?, channel: String?
            var stale: Int?, dismissal: Int?
            enum CodingKeys: String, CodingKey {
                case timestamp, event, attributes, alert
                case content = "content-state", type = "attributes-type", token = "input-push-token", channel = "input-push-channel", stale = "stale-date", dismissal = "dismissal-date"
            }
        }
        var aps: Aps
    }

    private func post(_ push: PhoneCard.Push, _ now: Date) async -> (status: Int, channel: PhoneCard.Channel?) {
        let time = Int(now.timeIntervalSince1970)
        var aps: Payload.Aps, token = phone.cardToken, priority = "10"
        do {
            switch push {
            case .start(let card):
                // The empty alert is what lets it start at all, and what keeps it quiet.
                aps = .init(timestamp: time, event: "start", content: .init(box: try seal.close(card)), type: "CardAttributes", attributes: .init(), alert: .init())
                token = phone.startToken
            case .update(let card, let soon):
                aps = .init(timestamp: time, event: "update", content: .init(box: try seal.close(card)))
                if !soon { priority = "5" }
            case .end: aps = .init(timestamp: time, event: "end", dismissal: 1)
            }
            // This Mac asleep or off: after an hour the card stops claiming to be current.
            if aps.event != "end" { aps.stale = time + 3600 }
            if let channel = phone.channel, push.name != "started" {
                let headers = ["apns-channel-id": channel.id, "apns-push-type": "liveactivity", "apns-priority": priority, "apns-expiration": "\(time + 3600)"]
                let url = "https://api-broadcast.\(channel.isTrial ? "sandbox." : "")push.apple.com/4/broadcasts/apps/\(setup.topic)"
                return (try await ask(url, headers, JSONEncoder().encode(Payload(aps: aps)), trial: channel.isTrial, now).status, nil)
            }
            guard let token else { return (0, nil) }
            // Apple runs a live and a test service, and an address works on one. After a change of builds the phone can still
            // hold the other kind, so being unknown to one isn't the last word.
            var status = 0
            for trial in [phone.isTrial, !phone.isTrial] where trial == phone.isTrial || (trial ? setup.trialKey : setup.key) != nil {
                var channel: PhoneCard.Channel?
                if case .start = push {
                    channel = await openChannel(trial: trial, now)
                    (aps.channel, aps.token, aps.attributes) = (channel?.id, channel == nil ? 1 : nil, .init(channel: channel?.id))
                }
                status = try await post(JSONEncoder().encode(Payload(aps: aps)), to: token, trial: trial, priority: priority, now)
                if status != Self.unknown { return (status, channel) }
                if let channel { phone.spent = (phone.spent ?? []) + [channel] }
            }
            // It won't start working. Wait for the phone to give a new one.
            if case .start = push { return (410, nil) }
            return (400, nil)
        } catch { return (0, nil) }
    }

    private static let unknown = -1

    private func post(_ body: Data, to token: String, trial: Bool, priority: String, _ now: Date) async throws -> Int {
        let (status, reply, _) = try await ask("https://api.\(trial ? "sandbox." : "")push.apple.com/3/device/\(token)",
            ["apns-push-type": "liveactivity", "apns-topic": "\(setup.topic).push-type.liveactivity", "apns-priority": priority], body, trial: trial, now)
        return status == 400 && reply.contains("BadDeviceToken") ? Self.unknown : status
    }

    private func ask(_ address: String, _ headers: [String: String], _ body: Data?, method: String = "POST", patience: TimeInterval = 20, trial: Bool, _ now: Date) async throws -> (status: Int, reply: String, answer: HTTPURLResponse?) {
        guard let url = URL(string: address) else { return (0, "", nil) }
        var request = URLRequest(url: url, timeoutInterval: patience)
        request.httpMethod = method
        request.httpBody = body
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.setValue("bearer \(try passport(trial, now))", forHTTPHeaderField: "authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        let answer = response as? HTTPURLResponse, status = answer?.statusCode ?? 0, reply = String(decoding: data.prefix(200), as: UTF8.self)
        if !(200..<300).contains(status) { phoneLog.error("Apple's \(trial ? "test" : "live", privacy: .public) service says: \(status) \(reply, privacy: .public)") }
        return (status, reply, answer)
    }

    // MARK: Channels

    private func channels(trial: Bool) -> String {
        "https://api-manage-broadcast.\(trial ? "sandbox.push.apple.com:2195" : "push.apple.com:2196")/1/apps/\(setup.topic)/channels"
    }

    /// A line for one card. It keeps the latest change for a phone that is offline.
    private func openChannel(trial: Bool, _ now: Date) async -> PhoneCard.Channel? {
        // Apple usually answers in under a second. Once it never did, and the card went without.
        for _ in 0..<3 {
            do {
                let made = try await ask(channels(trial: trial), ["content-type": "application/json"], Data(#"{"message-storage-policy":1,"push-type":"LiveActivity"}"#.utf8), patience: 5, trial: trial, now)
                return made.answer?.value(forHTTPHeaderField: "apns-channel-id").map { .init(id: $0, isTrial: trial) }
            } catch { phoneLog.error("No channel: \(error.localizedDescription, privacy: .public)") }
        }
        return nil
    }

    /// Only once the next card is up: until then the last word on an old line may still be on its way to the phone.
    private func closeSpent(_ now: Date) async {
        for old in phone.spent ?? [] {
            guard let status = try? await ask(channels(trial: old.isTrial), ["apns-channel-id": old.id], nil, method: "DELETE", trial: old.isTrial, now).status, status < 500, status != 429 else { continue }
            phone.spent?.removeAll { $0 == old }
        }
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
