import Observation
import SwiftUI

/// What the Mac last said.
@MainActor @Observable
final class Desk {
    enum Reach { case looking, fine, notConnected, unreachable, refused }

    private(set) var work: [Work] = []
    private(set) var reach: Reach = Mac.paired == nil ? .notConnected : .looking
    private(set) var isHidden = false
    /// The last answer sent, while the Mac hasn't confirmed it.
    private(set) var sending: String?
    /// Goes up when an answer has landed.
    private(set) var landed = 0
    private(set) var failed = 0
    private(set) var pictures: [String: UIImage] = [:]

    func connect(_ code: URL) {
        guard let mac = Mac(code: code) else { return }
        do { try mac.keep() } catch { return reach = .notConnected }
        reach = .looking
        Task { await refresh(); await CardWatch.tellAll() }
    }

    func follow() async {
        await CardWatch.tellAll()
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(3))
        }
    }

    private func refresh() async { _ = await say(.fetch) }

    @discardableResult
    private func say(_ kind: Note.Kind) async -> Reply? {
        guard let mac = Mac.paired else { reach = .notConnected; return nil }
        do {
            let reply = try await mac.say(kind)
            if work != reply.work { work = reply.work }
            (isHidden, reach) = (reply.isHidden, .fine)
            #if DEBUG
            await CardWatch.draw(reply.work)
            #endif
            return reply
        } catch Mac.Trouble.refused { reach = .refused } catch is CancellationError {} catch { if !Task.isCancelled { reach = .unreachable } }
        return nil
    }

    func answer(_ work: Work, _ option: String) {
        guard let question = work.question, sending == nil else { return }
        sending = option
        Task {
            if let reply = await say(.answer(work: work.id, question: question.id, option: option)), reply.accepted { landed += 1 } else { failed += 1 }
            sending = nil
        }
    }

    func showCard(_ shown: Bool) { Task { await say(.hide(!shown)) } }

    func loadPicture(_ work: Work) async {
        guard let question = work.question, question.picture != nil, pictures[question.id] == nil else { return }
        if let data = await say(.picture(work: work.id))?.picture { pictures[question.id] = UIImage(data: data) }
    }
}
