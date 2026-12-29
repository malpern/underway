import ActivityKit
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
    /// Little Herd isn't answering on the Mac, so tasks may be missing.
    private(set) var isPartial = false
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
            let now = Date()
            if work.contains(where: { !$0.isVisible(at: now) }) { work.removeAll { !$0.isVisible(at: now) } }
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
            lookedAt = Date()
            if reach != .fine { reach = work.isEmpty && !hasDesk ? .noMac : .fine }
        } catch {
            guard !Task.isCancelled else { return }
            trouble = (error.localizedDescription, Date())
            reach = (error as? CKError)?.code == .notAuthenticated ? .noAccount : .offline
        }
        #if DEBUG
        await CardWatch.draw(work)
        #endif
    }

    private var hasDesk = false

    // MARK: Status

    private(set) var health = Health()
    /// When the work was last read, and the last thing that went wrong.
    private(set) var lookedAt: Date?
    private(set) var trouble: (text: String, time: Date)?

    func check() async {
        var new = Health()
        new.cloud = switch reach { case .looking: .looking; case .fine, .noMac: .fine; case .noAccount: .noAccount; case .offline: .offline }
        new.hasMac = hasDesk
        new.isAllowed = ActivityAuthorizationInfo().areActivitiesEnabled
        let report = await Told.shared.report
        new.isTold = report.isTold
        if let text = report.trouble, text != trouble?.text { trouble = (text, Date()) }
        let isThere = Activity<CardAttributes>.activities.contains { $0.activityState == .active || $0.activityState == .stale }
        new.showing = isHidden ? .hidden : isThere ? .card : .none
        new.opened = CardKey.opened
        new.isBusy = work.contains { $0.state != .done && $0.isYourTurn != true }
        health = new
    }

    private func read(_ letter: Letter) {
        if letter.name == Letter.desk, let desk = letter.read(Desk.self) {
            let isNew = CardKey.seal?.text != desk.key
            CardKey.keep(desk.key)
            // The phone holds back until it has the key, so say it all now.
            if isNew { Task { await Told.shared.tell() } }
            hasDesk = true
            let visible = desk.work.filter { item in
                item.isVisible(at: Date()) && item.block.map { !hiddenBlocks.contains($0) } != false
            }
            if work != visible { work = visible }
            isHidden = desk.isHidden
            isPartial = desk.isPartial == true
            if let sending, !desk.work.contains(where: { $0.state == .needsYou && $0.question?.id == sending.question }) {
                (self.sending, isWaitingForMac) = (nil, false)
                landed += 1
            }
        } else if letter.name.hasPrefix("picture-"), let file = letter.file, let data = try? Data(contentsOf: file) {
            pictures[String(letter.name.dropFirst("picture-".count))] = UIImage(data: data)
        }
    }

    private var dismissing: Set<Work.Block> = []
    private var hiddenBlocks: Set<Work.Block> = []

    func dismiss(_ block: Work.Block) {
        guard dismissing.insert(block).inserted else { return }
        Task {
            defer { dismissing.remove(block) }
            do {
                try await cloud.leave(Letter.dismissal(block))
                hiddenBlocks.insert(block)
                work.removeAll { $0.block == block }
            } catch {
                note = Note(title: "Couldn’t dismiss alert", text: "Check your iCloud connection and try again.")
            }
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

    // MARK: Opening a conversation

    struct Note: Equatable { var title: String, text: String }
    /// Why a conversation didn't open.
    var note: Note?

    func open(_ work: Work) {
        guard let link = work.link else {
            return note = Note(title: "No conversation link", text: "Underway didn’t receive a link for “\(work.title)”.")
        }
        open(link)
    }

    /// Straight into the app, never a web page.
    func open(_ link: URL) {
        Task {
            if await UIApplication.shared.open(link, options: [.universalLinksOnly: true]) { return }
            let isClaude = link.host() == "claude.ai"
            // Claude's own way in, for when its web links open in the browser on this phone.
            if isClaude, let direct = URL(string: "claude://code/\(link.lastPathComponent)"), await UIApplication.shared.open(direct) { return }
            let app = isClaude ? "Claude" : "ChatGPT"
            note = Note(title: "\(app) didn’t open", text: "Check that the \(app) app is on this iPhone and up to date.")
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
