import CryptoKit
import Foundation
import ImageIO
import Network
import Observation
import UniformTypeIdentifiers
import UnderwayCore

/// Keeps one paired iPhone up to date, and takes its answers.
/// Off until `~/.config/underway/phone.json` says how to reach this Mac and which push keys to use.
@MainActor @Observable
final class PhoneLink {
    /// address: where the phone finds this Mac, over HTTPS. Something such as `tailscale serve` passes it on to `port` here.
    struct Setup: Codable {
        struct Key: Codable { var id: String; var file: String }
        var address: String
        var port: UInt16
        var team: String
        var topic: String
        /// Apple's live service, and the one for apps installed from Xcode.
        var key: Key?
        var trialKey: Key?
    }
    private struct Saved: Codable { var seal: String; var phone: PhoneCard }

    let setup: Setup
    private(set) var isPaired = false
    /// The code on screen, until a phone uses it.
    private(set) var offer: Seal?

    @ObservationIgnored private let board: Board
    @ObservationIgnored private let store: Store
    @ObservationIgnored private let file: URL
    @ObservationIgnored private var seal: Seal?
    @ObservationIgnored private var phone = PhoneCard()
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var isSending = false
    @ObservationIgnored private var retryAfter = Date.distantPast
    @ObservationIgnored private var tokens: [String: (text: String, made: Date)] = [:]

    init?(board: Board, store: Store, environment: [String: String] = ProcessInfo.processInfo.environment) {
        let place = environment["UNDERWAY_PHONE"].map { URL(filePath: $0) } ?? URL.homeDirectory.appending(path: ".config/underway/phone.json")
        guard let data = try? Data(contentsOf: place), let setup = try? JSONDecoder().decode(Setup.self, from: data) else { return nil }
        (self.setup, self.board, self.store) = (setup, board, store)
        file = store.folder.deletingLastPathComponent().appending(path: "phone.json")
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Saved.self, from: data), let seal = Seal(text: saved.seal) {
            (self.seal, phone, isPaired) = (seal, saved.phone, true)
        }
        listen()
        Task { [weak self, board] in
            for await _ in Observations({ board.work }) { self?.send() }
        }
        Task { [weak self] in
            // News held back for pace, and a card that is due to leave.
            while let self { try? await Task.sleep(for: .seconds(15)); self.send() }
        }
    }

    // MARK: Pairing

    func makeOffer() -> URL? {
        let seal = offer ?? Seal()
        offer = seal
        var parts = URLComponents()
        (parts.scheme, parts.host) = ("underway", "pair")
        parts.queryItems = [.init(name: "to", value: setup.address), .init(name: "key", value: seal.text)]
        // A plus is legal here but reads back as a space in some scanners.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url
    }

    private func save() {
        guard let seal, let data = try? JSONEncoder().encode(Saved(seal: seal.text, phone: phone)) else { return }
        // Private from the first byte: it holds the key.
        let fresh = file.appendingPathExtension("new")
        try? FileManager.default.removeItem(at: fresh)
        guard FileManager.default.createFile(atPath: fresh.path, contents: data, attributes: [.posixPermissions: 0o600]) else { return }
        _ = rename(fresh.path, file.path)
    }

    // MARK: Hearing from the phone

    private func listen() {
        let options = NWParameters.tcp
        options.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .init(rawValue: setup.port)!)
        options.allowLocalEndpointReuse = true
        guard let listener = try? NWListener(using: options) else { return }
        listener.stateUpdateHandler = { [weak self] state in
            guard case .failed(let error) = state else { return }
            NSLog("Underway: can't hear the phone (%@). Trying again in a minute.", "\(error)")
            Task { @MainActor in try? await Task.sleep(for: .seconds(60)); self?.listen() }
        }
        listener.newConnectionHandler = { [weak self] connection in
            connection.start(queue: .main)
            MainActor.assumeIsolated { self?.read(connection, so: Data()) }
        }
        listener.start(queue: .main)
        self.listener = listener
    }

    private func read(_ connection: NWConnection, so far: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isOver, error in
            MainActor.assumeIsolated {
                let all = far + (data ?? Data())
                guard let self, error == nil, all.count <= 65536 else { return connection.cancel() }
                if let body = Self.body(of: all) {
                    let answer = self.hear(body)
                    let head = "HTTP/1.1 \(answer == nil ? "403 Forbidden" : "200 OK")\r\nContent-Length: \(answer?.count ?? 0)\r\nConnection: close\r\n\r\n"
                    connection.send(content: Data(head.utf8) + (answer ?? Data()), contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
                } else if isOver { connection.cancel() } else { self.read(connection, so: all) }
            }
        }
    }

    /// The body once all of it has come.
    nonisolated static func body(of request: Data) -> Data? {
        guard let end = request.range(of: Data("\r\n\r\n".utf8)), let head = String(data: request[..<end.lowerBound], encoding: .utf8) else { return nil }
        var length = 0
        for line in head.split(separator: "\r\n") where line.lowercased().hasPrefix("content-length:") {
            length = Int(line.dropFirst(15).trimmingCharacters(in: .whitespaces)) ?? -1
        }
        let body = request[end.upperBound...]
        return length >= 0 && body.count >= length ? Data(body.prefix(length)) : nil
    }

    /// Nil for anyone without the key.
    func hear(_ body: Data) -> Data? {
        let now = Date()
        var used = seal
        var note = seal.flatMap { try? $0.open(Note.self, from: body, .toMac) }
        if note == nil, let offer, let first = try? offer.open(Note.self, from: body, .toMac), first.isFresh(at: now) {
            // A new phone takes the old one's place.
            (seal, used, note, phone, isPaired) = (offer, offer, first, PhoneCard(), true)
            self.offer = nil
        }
        guard let used, let note, note.isFresh(at: now) else { return nil }
        var accepted = true, picture: Data?
        switch note.kind {
        case .fetch: break
        case .register(let start, let card, let isTrial):
            phone.isTrial = isTrial
            if let start { phone.startToken = start }
            if let card { phone.cardToken = card }
        case .answer(let work, let question, let option):
            // Only a choice that was offered.
            let isOffered = (try? store.find(work))?.question?.options.contains { $0.label == option } ?? false
            accepted = isOffered && ((try? store.answer(work, question: question, with: option)) ?? false)
        case .picture(let work): picture = (try? store.find(work))?.question?.picture.flatMap(Self.small)
        case .vanished(let card): phone.vanished(card, now: now)
        case .hide(let hidden): phone.hide(hidden, now: now)
        }
        save()
        board.reload()
        send()
        return try? used.close(Reply(work: board.work, isHidden: phone.isHidden(at: now), accepted: accepted, picture: picture), .toPhone)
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
        guard let seal, !isSending, now >= retryAfter, let push = phone.next(board.work, now: now) else { return }
        isSending = true
        save()
        Task {
            let status = await post(push, seal, now)
            isSending = false
            switch (push, status) {
            case (.end, 200), (.end, 410): phone.forget()
            case (_, 200): break
            // The card is gone: swiped away. It stays away for the day.
            case (.update, 410): phone.hide(true, now: now)
            case (.start, 410): phone.startToken = nil; phone.forget()
            default:
                NSLog("Underway: the phone's card was not sent (%d)", status)
                phone.failed(push)
                retryAfter = now + 60
            }
            save()
            send()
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

    private func post(_ push: PhoneCard.Push, _ seal: Seal, _ now: Date) async -> Int {
        let time = Int(now.timeIntervalSince1970)
        var aps: Payload.Aps, token = phone.cardToken, priority = "10"
        do {
            switch push {
            case .start(let card):
                // The empty alert is what lets it start at all, and what keeps it quiet.
                aps = .init(timestamp: time, event: "start", content: .init(box: try seal.close(card, .card)), type: "CardAttributes", attributes: .init(), alert: .init(), token: 1)
                token = phone.startToken
            case .update(let card, let soon):
                aps = .init(timestamp: time, event: "update", content: .init(box: try seal.close(card, .card)))
                if !soon { priority = "5" }
            case .end: aps = .init(timestamp: time, event: "end", dismissal: 1)
            }
            // This Mac asleep or off: after an hour the card stops claiming to be current.
            if aps.event != "end" { aps.stale = time + 3600 }
            guard let token, let url = URL(string: "https://api.\(phone.isTrial ? "sandbox." : "")push.apple.com/3/device/\(token)") else { return 0 }
            var request = URLRequest(url: url, timeoutInterval: 20)
            request.httpMethod = "POST"
            request.httpBody = try JSONEncoder().encode(Payload(aps: aps))
            for (name, value) in ["authorization": "bearer \(try passport(now))", "apns-push-type": "liveactivity",
                                  "apns-topic": "\(setup.topic).push-type.liveactivity", "apns-priority": priority] { request.setValue(value, forHTTPHeaderField: name) }
            let (_, response) = try await URLSession.shared.data(for: request)
            return (response as? HTTPURLResponse)?.statusCode ?? 0
        } catch { return 0 }
    }

    /// What shows Apple who is sending. Good for an hour, and Apple minds a new one too often.
    private func passport(_ now: Date) throws -> String {
        guard let key = phone.isTrial ? setup.trialKey : setup.key else { throw CocoaError(.fileNoSuchFile) }
        if let old = tokens[key.id], now.timeIntervalSince(old.made) < 2700 { return old.text }
        func plain(_ data: Data) -> String { data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
        let secret = try P256.Signing.PrivateKey(pemRepresentation: String(contentsOf: URL(filePath: NSString(string: key.file).expandingTildeInPath), encoding: .utf8))
        let claim = plain(Data(#"{"alg":"ES256","kid":"\#(key.id)"}"#.utf8)) + "." + plain(Data(#"{"iss":"\#(setup.team)","iat":\#(Int(now.timeIntervalSince1970))}"#.utf8))
        let text = claim + "." + plain(try secret.signature(for: Data(claim.utf8)).rawRepresentation)
        tokens[key.id] = (text, now)
        return text
    }
}
