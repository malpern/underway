import CloudKit
import Observation
import SwiftUI

/// What the Mac last left in iCloud.
@MainActor @Observable
final class Model {
    enum Reach { case looking, fine, noMac, noAccount, offline }

    private(set) var work: [Work] = []
    private(set) var reach = Reach.looking
    private(set) var isHidden = false
    /// An answer on its way: the question, and the choice.
    private(set) var sending: (question: String, option: String)?
    /// It is in iCloud, but the Mac hasn't taken it yet.
    private(set) var isWaitingForMac = false
    /// Each goes up when an answer has landed, or couldn't be sent.
    private(set) var landed = 0
    private(set) var failed = 0
    private(set) var pictures: [String: UIImage] = [:]

    private let cloud = Cloud()

    /// While the app is on screen.
    func follow() async {
        async let telling: Void = keepTelling()
        while !Task.isCancelled {
            await look()
            try? await Task.sleep(for: .seconds(sending == nil ? 3 : 1))
        }
        await telling
    }

    /// Says nothing when the Mac is up to date, and tries again when the last try failed.
    private nonisolated func keepTelling() async {
        while !Task.isCancelled {
            await Told.shared.tell()
            try? await Task.sleep(for: .seconds(5))
        }
    }

    private func look() async {
        do {
            for letter in try await cloud.news() { read(letter) }
            if reach != .fine { reach = work.isEmpty && !hasDesk ? .noMac : .fine }
        } catch {
            guard !Task.isCancelled else { return }
            reach = (error as? CKError)?.code == .notAuthenticated ? .noAccount : .offline
        }
        #if DEBUG
        await CardWatch.draw(work)
        #endif
    }

    private var hasDesk = false

    private func read(_ letter: Letter) {
        if letter.name == Letter.desk, let desk = letter.read(Desk.self) {
            let isNew = CardKey.seal?.text != desk.key
            CardKey.keep(desk.key)
            // The phone holds back until it has the key, so say it all now.
            if isNew { Task { await Told.shared.tell() } }
            hasDesk = true
            if work != desk.work { work = desk.work }
            isHidden = desk.isHidden
            if let sending, !desk.work.contains(where: { $0.state == .needsYou && $0.question?.id == sending.question }) {
                (self.sending, isWaitingForMac) = (nil, false)
                landed += 1
            }
        } else if letter.name.hasPrefix("picture-"), let file = letter.file, let data = try? Data(contentsOf: file) {
            pictures[String(letter.name.dropFirst("picture-".count))] = UIImage(data: data)
        }
    }

    func answer(_ work: Work, _ option: String) {
        guard let question = work.question?.id, sending == nil else { return }
        sending = (question, option)
        Task {
            do {
                try await cloud.leave(Letter(Letter.answer(question), JSONEncoder().encode(Answer(work: work.id, question: question, option: option))))
            } catch {
                sending = nil
                failed += 1
                return
            }
            try? await Task.sleep(for: .seconds(15))
            if sending?.question == question { isWaitingForMac = true }
        }
    }

    func showCard(_ shown: Bool) {
        let old = isHidden
        isHidden = !shown
        Task {
            if await !Told.shared.tell({ ($0.isHidden, $0.chosen) = (!shown, Date()) }) { isHidden = old }
        }
    }
}
