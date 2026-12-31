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
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["UNDERWAY_PAUSE_PREVIEW"] == "1" {
            let reverse = ProcessInfo.processInfo.environment["REVERSE_PREVIEW"] == "1"
            var rows = ["Unit conversion", "Export layout"].map { title in
                let stamp = Date() - 240
                var row = Work(id: (reverse ? "codex:" : "claude:") + UUID().uuidString, title: title, agent: reverse ? "Codex" : "Claude",
                               steps: [], step: 0, line: "", state: .working, question: nil, started: stamp, updated: stamp)
                row.session = row.id
                row.isYourTurn = true
                row.pauseReason = "usage"
                return row
            }
            let grouped = ProcessInfo.processInfo.environment["GROUP_PREVIEW"] == "1"
            if grouped {
                for i in rows.indices {
                    let source = i == 0 ? "Claude" : "Codex"
                    rows[i].id = source.lowercased() + ":demo-" + UUID().uuidString
                    rows[i].session = rows[i].id
                    rows[i].agent = source
                    rows[i].title = i == 0 ? "Demo · Claude → Codex" : "Demo · Codex → Claude"
                    rows[i].pauseReason = nil
                }
            }
            var sample = Desk(key: "", work: rows, isHidden: false)
            if ProcessInfo.processInfo.environment["UNDERWAY_TIME_PREVIEW"] == "1" {
                let now = Date()
                var build = Work(id: "build", title: "Release checks", agent: nil, steps: ["Build", "Test"],
                                 step: 1, line: "Running unit tests", state: .working, question: nil,
                                 started: now - 90, updated: now)
                build.estimatedFinish = now + 290
                sample.work.insert(build, at: 0)
                reach = .fine
            }
            sample.taskTimings = TaskTimings(rows: [
                .init(label: "First visible result", count: 3, median: 120),
                .init(label: "Waiting for you", count: 1, median: 27),
                .init(label: "Recovery", count: 0, median: nil)
            ])
            sample.inbox = Inbox()
            sample.supportsGroups = true
            if ProcessInfo.processInfo.environment["ISOLATED_PREVIEW"] == "1" {
                sample.checkpointServer = UUID()
                sample.isolatedReview = true
                sample.taskHandoff = ProcessInfo.processInfo.environment["TASK_PREVIEW"] == "1"
                sample.checkpointOffers = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, UUID()) })
                reach = .fine
            }
            if ProcessInfo.processInfo.environment["CONTINUITY_PREVIEW"] == "1" {
                sample.continuity = true
                sample.lowCapacity = [rows[0].id: CapacityOffer(token: "test", remaining: 5, alternate: 68,
                    reset: Date().timeIntervalSince1970 + 7200, validUntil: Date().timeIntervalSince1970 + 200)]
                if grouped, let offer = sample.lowCapacity?[rows[0].id] { sample.lowCapacity?[rows[1].id] = offer }
            }
            if ProcessInfo.processInfo.environment["HANDOFF_TIME_PREVIEW"] == "1", let server = sample.checkpointServer {
                let request = IsolatedRequest(operation: "takeover", server: server,
                                              session: "claude:sample", at: Date())
                if let group = request.timingGroup { sample.handoffDurations = [group: 105] }
                isolatedPending = request
                taskProgress = IsolatedRequest.statusLine("Waiting for Codex · Step 1 · 10s")
            }
            if ProcessInfo.processInfo.environment["UNDERWAY_GALLERY_PREVIEW"] == "1" {
                var task = rows[0]
                task.isYourTurn = nil
                task.pauseReason = nil
                task.title = "Release checks"
                task.steps = ["Build", "Test", "Install"]
                task.step = 1
                task.line = "Checking the iPhone app"
                let shots = [Work.Screenshot(id: UUID(), caption: "Tests complete"),
                             Work.Screenshot(id: UUID(), caption: "Build started")]
                for (index, shot) in shots.enumerated() {
                    var pictured = task
                    pictured.step = index == 0 ? 2 : 0
                    pictured.line = index == 0 ? "Ready to install" : "Building the app"
                    let renderer = ImageRenderer(content: Row(work: pictured).padding(20).frame(width: 370)
                        .foregroundStyle(.white).background(Color(white: 0.12)).environment(\.colorScheme, .dark))
                    renderer.scale = 2
                    pictures[shot.key] = renderer.uiImage
                }
                task.screenshots = shots
                sample.work = [task]
                reach = .fine
            }
            receive(sample)
            if ProcessInfo.processInfo.arguments.contains("-localCard") {
                if CardKey.seal == nil { CardKey.keep(Seal().text) }
                await CardWatch.draw(sample.work)
            }
            return
        }
        #endif
        if !restoredTask {
            restoredTask = true
            if let data = UserDefaults.standard.data(forKey: "handoff.links"),
               let links = try? JSONDecoder().decode([String: Transfer].self, from: data) {
                transfers = links.filter { $0.value.expires > Date() }
                saveLinks()
            }
            if let data = UserDefaults.standard.data(forKey: "handoff.source"),
               let source = try? JSONDecoder().decode(SourceStamp.self, from: data) {
                sourceStamp = source
            }
            if let data = UserDefaults.standard.data(forKey: "isolated.request"),
               let prior = try? JSONDecoder().decode(IsolatedRequest.self, from: data),
               prior.action == "takeover", (-5..<690).contains(Date().timeIntervalSince1970 - prior.issued),
               isolatedPending == nil {
                isolatedPending = prior
                expire(prior)
            }
        }
        async let telling: Void = keepTelling()
        while !Task.isCancelled {
            await look()
            refresh()
            try? await Task.sleep(for: .seconds(sending == nil && modeRequest == nil ? 3 : 1))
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
            let letters = try await cloud.news()
            for letter in letters { read(letter) }
            if let desk, letters.contains(where: { $0.name == Letter.desk }) {
                let active = Set(desk.work.flatMap(\.gallery).map(\.key))
                for key in pictures.keys where key.hasPrefix("result-") && !active.contains(key) {
                    pictures[key] = nil
                }
            }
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

    func recover(_ shot: Work.Screenshot) async {
        for delay in [2, 5, 15] {
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, pictures[shot.key] == nil,
                  work.contains(where: { $0.gallery.contains(shot) }) else { return }
            if let data = try? await cloud.screenshot(shot), !Task.isCancelled,
               work.contains(where: { $0.gallery.contains(shot) }) {
                pictures[shot.key] = UIImage(data: data)
                return
            }
        }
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
        if let pending = isolatedPending, pending.action == "takeover",
           letter.name == "taskProgress-" + pending.id.uuidString,
           let update = letter.read(IsolatedReply.self), update.matches(pending),
           let at = letter.left, Date().timeIntervalSince(at) < 120, !stoppingTask {
            taskProgress = update.result.progress.map(IsolatedRequest.statusLine)
        } else if letter.name.hasPrefix("isolatedResult-"), let reply = letter.read(IsolatedReply.self),
           letter.name == reply.name, let stamp = letter.left, (-5..<900).contains(Date().timeIntervalSince(stamp)) {
            if let request = isolatedPending, reply.matches(request) {
                accept(reply)
            } else if let stored = UserDefaults.standard.data(forKey: "isolated.request"),
                      let prior = try? JSONDecoder().decode(IsolatedRequest.self, from: stored),
                      reply.matches(prior), (prior.action == "continue" && (reply.result.answer != nil || reply.result.chat != nil)) || prior.action == "apply" || prior.action == "takeover" {
                // Restore recent drafts on relaunch, never a preview or authorization.
                if recovered[reply.session].map({ $0.0 < stamp }) ?? true {
                    recovered[reply.session] = (stamp, reply)
                    recordTransfer(reply, for: prior)
                }
            }
        } else if letter.name == Letter.desk, let desk = letter.read(Desk.self) {
            let isNew = CardKey.seal?.text != desk.key
            CardKey.keep(desk.key)
            // The phone holds back until it has the key, so say it all now.
            if isNew { Task { await Told.shared.tell() } }
            hasDesk = true
            receive(desk)
            isHidden = desk.isHidden
            isPartial = desk.isPartial == true
            if let sending, !desk.work.contains(where: { $0.state == .needsYou && $0.question?.id == sending.question }) {
                (self.sending, isWaitingForMac) = (nil, false)
                landed += 1
            }
        } else if letter.name.hasPrefix("result-"), let file = letter.file,
                  let data = try? Data(contentsOf: file) {
            pictures[letter.name] = UIImage(data: data)
        } else if letter.name.hasPrefix("picture-"), let file = letter.file, let data = try? Data(contentsOf: file) {
            pictures[String(letter.name.dropFirst("picture-".count))] = UIImage(data: data)
        }
    }

    var taskTimings: TaskTimings? { desk?.taskTimings }
    private var desk: Desk?
    private var pending: [Dismissal] = []
    private var hiddenBlocks: Set<Work.Block> = []
    private(set) var recent: [Dismissal] = []
    private(set) var undo: [Dismissal]?
    private(set) var dismissed = 0
    private var timeout: Task<Void, Never>?

    func receive(_ desk: Desk) {
        self.desk = desk
        if let receipt = isolatedReply, receipt.result.finished == true, let chat = receipt.result.chatRef,
           let row = desk.work.first(where: { $0.session == receipt.session }),
           successor(row)?.id == chat.id, sourceStamp?.request == receipt.id {
            arrival = receipt.id
        }
        let obsolete = desk.work.compactMap { row -> String? in
            guard let key = row.session, let link = transfers[key],
                  link.server == desk.checkpointServer, row.updated >= link.sourceUpdated,
                  successor(row) == nil else { return nil }
            return key
        }
        if !obsolete.isEmpty {
            for key in obsolete { transfers[key] = nil }
            saveLinks()
        }
        if let pending = checkpoint, let reply = desk.checkpointReplies?.first(where: { $0.request == pending.id }),
           pending.id == reply.request, reply.session == pending.session,
           pending.server == desk.checkpointServer {
            checkpoint = nil
            checkpointMessage = reply.summary.map {
                "Saved a partial checkpoint on the Mac. Changed paths included: \($0.changes). Excluded: \($0.excluded). No conversation was shared."
            } ?? "Couldn’t verify a registered project on the Mac. Nothing was shared."
        }
        if let request = modeRequest {
            if request.server != desk.modeServer || !desk.work.contains(where: { $0.session == request.session }) {
                modeUnavailable()
            } else if let reply = desk.modeReply, reply.request == request.id, reply.session == request.session {
                modeRequest = nil
                if reply.mode == nil || reply.expires <= Date() || (request.change != nil && request.change?.mode != reply.mode) {
                    modeUnavailable(changing: request.change != nil)
                } else {
                    modeResult = reply
                    modeMessage = request.change == nil ? nil : "Verified for the next turn."
                }
            }
        }
        if let inbox = desk.inbox {
            pending.removeAll { inbox.acknowledges($0) }
        }
        refresh()
    }

    private func refresh() {
        guard let desk else { return }
        var inbox = desk.inbox ?? Inbox()
        for change in pending { inbox.apply(change) }
        let now = Date()
        let visible = inbox.visible(desk.work, prompts: desk.prompts ?? [:]).filter { item in
            item.isVisible(at: now) && item.block.map { !hiddenBlocks.contains($0) } != false
        }
        let grouped = visible.filter { $0.grouped(at: now) }.sorted { $0.updated > $1.updated }
        let blocked = visible.filter { $0.groupedPause(at: now) && successor($0) == nil }.sorted { $0.updated > $1.updated }
        if paused != blocked { paused = blocked }
        if completed != grouped { completed = grouped }
        if work != visible { work = visible }
        recent = inbox.recent(at: now)
        if let undo, undo.allSatisfy({ !recent.contains($0) }) { self.undo = nil }
    }

    var supportsGroups: Bool { desk?.supportsGroups == true }
    private(set) var paused: [Work] = []
    private(set) var completed: [Work] = []

    func canDismiss(_ row: Work) -> Bool {
        row.state != .needsYou && (!row.isSuccess || supportsGroups) && (desk?.inbox != nil || row.block != nil)
    }

    func dismiss(_ row: Work) {
        guard canDismiss(row), let change = Dismissal(row, at: Date()) else { return }
        guard desk?.inbox != nil else {
            if let block = row.block { dismissLegacy(block) }
            return
        }
        hide([change])
    }

    func clearPaused(_ rows: [Work]) {
        guard supportsGroups else { return }
        hide(Dismissal.pauses(rows, at: Date()))
    }

    func clearCompleted(_ rows: [Work]) {
        guard supportsGroups else { return }
        hide(Dismissal.completions(rows, at: Date()))
    }

    private func hide(_ changes: [Dismissal]) {
        guard !changes.isEmpty else { return }
        send(changes)
        dismissed += 1
        undo = changes
        timeout?.cancel()
        timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { self?.undo = nil }
        }
    }

    func restore(_ change: Dismissal) { restore([change]) }
    func restore(_ changes: [Dismissal]) { send(changes.map(\.undo)) }

    private func send(_ changes: [Dismissal]) {
        guard let change = changes.first else { return }
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["UNDERWAY_PAUSE_PREVIEW"] == "1" {
            for change in changes { desk?.inbox?.apply(change) }
            refresh()
            return
        }
        #endif
        pending.append(contentsOf: changes)
        refresh()
        Task {
            do {
                try await cloud.leave(changes.count == 1 ? Letter.change(change) : Letter.batch(changes))
            } catch {
                pending.removeAll { changes.contains($0) }
                refresh()
                note = Note(title: change.restored ? "Couldn’t restore thread" : "Couldn’t dismiss thread",
                            text: "Check your iCloud connection and try again.")
            }
        }
    }

    private func dismissLegacy(_ block: Work.Block) {
        guard hiddenBlocks.insert(block).inserted else { return }
        refresh()
        Task {
            do { try await cloud.leave(Letter.dismissal(block)) }
            catch {
                hiddenBlocks.remove(block)
                refresh()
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

    // MARK: Per-thread permissions

    private(set) var modeRequest: ModeRequest?
    private(set) var modeResult: ModeReply?
    private(set) var modeMessage: String?

    private(set) var checkpoint: CheckpointRequest?
    private(set) var checkpointMessage: String?

    private var presentedOffer: UUID?
    private var presentedServer: UUID?

    private(set) var isolatedPending: IsolatedRequest?
    private(set) var isolatedReply: IsolatedReply?
    private(set) var isolatedMessage: String?
    private var recovered: [String: (Date, IsolatedReply)] = [:]
    private struct SourceStamp: Codable {
        let request: UUID
        let updated: Date
    }
    private var sourceStamp: SourceStamp?
    private struct Transfer: Codable {
        let server: UUID
        let sourceUpdated: Date
        let chatID, revision: UUID
        let updated: TimeInterval
        var expires: Date { Date(timeIntervalSince1970: updated + 604800) }
    }
    private var transfers: [String: Transfer] = [:]
    private(set) var arrival: UUID?

    private func saveLinks() {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["UNDERWAY_PAUSE_PREVIEW"] == "1" { return }
        #endif
        UserDefaults.standard.set(try? JSONEncoder().encode(transfers), forKey: "handoff.links")
    }

    func successor(_ row: Work) -> ConversationInfo? {
        guard let key = row.session, let item = transfers[key],
              item.server == desk?.checkpointServer, item.sourceUpdated == row.updated,
              row.state == .working, row.isYourTurn == true, row.question == nil,
              row.isCompacting != true, row.place == nil,
              item.expires > Date() else { return nil }
        // Persist opaque references only. Load the project and account from the Mac on open.
        return ConversationInfo(id: item.chatID, revision: item.revision,
            provider: key.hasPrefix("claude:") ? "codex" : "claude", project: row.title,
            destination: "", session: key, updated: item.updated)
    }

    private func recordTransfer(_ reply: IsolatedReply, for request: IsolatedRequest) {
        guard request.action == "takeover", request.conversation == true, reply.matches(request),
              reply.result.finished == true, reply.result.problem == nil,
              let chat = reply.result.chatRef, chat.id == request.ticket,
              chat.session == request.session, chat.provider == (request.session.hasPrefix("claude:") ? "codex" : "claude"),
              let stamp = sourceStamp, stamp.request == request.id,
              stamp.updated.timeIntervalSince1970 <= request.issued,
              (-60..<604800).contains(Date().timeIntervalSince1970 - chat.updated) else { return }
        transfers[request.session] = Transfer(server: request.server, sourceUpdated: stamp.updated,
                                              chatID: chat.id, revision: chat.revision, updated: chat.updated)
        saveLinks()
        refresh()
        if let row = work.first(where: { $0.session == request.session }), successor(row) != nil {
            arrival = reply.id
        }
    }

    private var openSession: String?
    private var restoredTask = false
    private(set) var taskProgress: String?
    var pendingEstimate: Work? {
        guard let request = isolatedPending, request.timingGroup != nil, !stoppingTask else { return nil }
        return request.timedWork(desk?.checkpointServer == request.server ? desk?.handoffDurations : nil)
    }
    private(set) var stoppingTask = false
    private(set) var conversationList: [ConversationInfo]?
    private(set) var dialogue: SuccessorChat?
    private(set) var chatMessage: String?
    private var suppressed: [String: String] = [:]
    var supportsContinuity: Bool { desk?.continuity == true }

    func capacity(_ row: Work, at now: Date) -> CapacityOffer? {
        guard supportsContinuity, reach == .fine, !isPartial, row.state == .working, row.place == nil,
              row.question == nil, row.isCompacting != true, let key = row.session,
              desk?.checkpointOffers?[key] != nil, let offer = desk?.lowCapacity?[key],
              suppressed[key] != offer.token, offer.current(at: now) else { return nil }
        return offer
    }

    func decline(_ row: Work, wait: Bool) {
        guard let server = desk?.checkpointServer, let key = row.session, let offer = desk?.checkpointOffers?[key],
              let current = capacity(row, at: Date()), isolatedPending == nil else { return }
        sendIsolated(IsolatedRequest(operation: wait ? "wait" : "keep", server: server,
                                     session: key, offer: offer, scope: current.token, at: Date()))
    }

    func conversations(_ info: ConversationInfo? = nil, sending note: String? = nil, recover: Bool = false) {
        guard supportsContinuity, reach == .fine, let server = desk?.checkpointServer,
              isolatedPending == nil else {
            chatMessage = "Check your Mac connection and finish any pending request."
            return
        }
        chatMessage = nil
        if info == nil { conversationList = nil; dialogue = nil }
        if note == nil && !recover { dialogue = nil }
        let action = info == nil ? "conversations" : (recover ? "recover" : (note == nil ? "open" : "respond"))
        sendIsolated(IsolatedRequest(operation: action, server: server, info: info, note: note, at: Date()))
    }

    var supportsTask: Bool { desk?.taskHandoff == true }
    var supportsIsolation: Bool { desk?.isolatedReview == true }

    private func accept(_ reply: IsolatedReply) {
        let pending = isolatedPending
        let takeover = pending?.action == "takeover"
        isolatedPending = nil
        if let request = pending, ["conversations","open","recover","respond"].contains(request.action) {
            chatMessage = reply.result.problem
            if let list = reply.result.conversations { conversationList = list }
            if let chat = reply.result.chat, chat.info.id == request.ticket {
                dialogue = chat
                if let i = conversationList?.firstIndex(where: { $0.id == chat.info.id }) {
                    conversationList?[i] = chat.info
                }
            }
            return
        }
        if let request = pending, ["keep","wait"].contains(request.action), reply.result.progress == "Saved" {
            suppressed[request.session] = request.scope
            isolatedMessage = request.action == "wait" ? "Saved for later." : "Offer dismissed."
            return
        }
        if let chat = reply.result.chat { dialogue = chat }
        if reply.result.chat != nil || reply.result.finished == true, let token = pending?.window {
            suppressed[reply.session] = token
        }
        if let pending, takeover { recordTransfer(reply, for: pending) }
        if takeover || reply.result.chat != nil || reply.result.answer != nil || reply.result.applied != nil || reply.result.taskSummary != nil { recovered[reply.session] = (Date(), reply) }
        if reply.session == openSession {
            isolatedReply = reply
            isolatedMessage = reply.result.problem
        }
    }

    func canApply(_ reply: IsolatedReply) -> Bool {
        reach == .fine && !isPartial && isolatedPending == nil && checkpoint == nil &&
        isolatedReply?.id == reply.id && openSession == reply.session &&
        desk?.checkpointServer == reply.server && desk?.checkpointOffers?[reply.session] == reply.offer &&
        work.contains { $0.session == reply.session && $0.isYourTurn == true &&
            $0.state == .working && $0.question == nil && $0.place == nil && $0.isCompacting != true }
    }

    func confirmStopAndApply(_ reply: IsolatedReply) {
        guard canApply(reply), let request = IsolatedRequest(confirmingStopFor: reply, at: Date()) else {
            isolatedMessage = "The task changed. Reopen Handoff before editing."
            return
        }
        recovered[reply.session] = nil
        sendIsolated(request)
    }

    func handOver(_ reply: IsolatedReply, selected: Set<Int>, excluded: Set<Int>, conversation: Bool) {
        if let deadline = reply.result.previewExpiresAt, Date().timeIntervalSince1970 >= deadline {
            isolatedMessage = "Review expired. Review the task again."
            return
        }
        guard supportsTask, canApply(reply), var request = IsolatedRequest(takingOver: reply,
              selected: selected.sorted(), excluding: excluded.sorted(), at: Date()) else {
            isolatedMessage = "This task changed. Reopen Handoff."
            return
        }
        guard let source = work.first(where: { $0.session == request.session }) else { return }
        sourceStamp = SourceStamp(request: request.id, updated: source.updated)
        request.conversation = supportsContinuity && conversation ? true : nil
        request.window = desk?.lowCapacity?[request.session]?.token
        recovered[reply.session] = nil
        sendIsolated(request)
    }

    func stopTask() {
        guard let request = isolatedPending, request.action == "takeover" else { return }
        stoppingTask = true
        taskProgress = "Requesting a stop…"
        Task {
            do {
                try await cloud.leave(IsolatedRequest(controlFor: request, cancel: true, at: Date()).letter())
                guard isolatedPending?.id == request.id else { return }
                taskProgress = "Stop sent. Waiting for Mac confirmation. You can retry."
                stoppingTask = false
            } catch {
                guard isolatedPending?.id == request.id else { return }
                taskProgress = "Couldn’t send the stop request. Try again."
                stoppingTask = false
            }
        }
    }

    func isolated(_ row: Work, selected: [Int]? = nil, includeFile: Bool = false, projectKey: String? = nil, fileKey: String? = nil, taskMode: Bool = false, conversation: Bool = false) {
        guard let key = row.session, let server = desk?.checkpointServer,
              let offer = desk?.checkpointOffers?[key], reach == .fine,
              supportsIsolation, isolatedPending == nil, checkpoint == nil,
              server == presentedServer, offer == presentedOffer, openSession == key,
              work.contains(where: { $0.session == key && $0.state == .working &&
                  $0.question == nil && $0.place == nil && $0.isCompacting != true }) else {
            isolatedMessage = "The task or Mac changed. Reopen Handoff to check again."
            return
        }
        if let selected {
            guard let reply = isolatedReply, reply.offer == offer, reply.server == server, reply.session == key,
                  reply.result.scope != nil, let items = reply.result.excerpts, !selected.isEmpty,
                  selected.allSatisfy({ items.indices.contains($0) }),
                  selected.contains(where: { items[$0].hasPrefix("Request\n") }) else { return }
        }
        var request = IsolatedRequest(server: server, session: key, offer: offer, at: Date(),
                                      preview: selected == nil ? nil : isolatedReply, indices: selected ?? [], includeFile: includeFile, projectKey: projectKey, fileKey: fileKey, taskMode: taskMode)
        request.conversation = supportsContinuity && conversation ? true : nil
        request.window = desk?.lowCapacity?[request.session]?.token
        sendIsolated(request)
    }

    #if DEBUG && targetEnvironment(simulator)
    private var delayedChatPreview: IsolatedReply?
    private var expiredSample = false
    private var sampleChats: [UUID: SuccessorChat] = [:]
    #endif

    private func sendIsolated(_ request: IsolatedRequest) {
        stoppingTask = false
        taskProgress = nil
        isolatedPending = request
        if !["open","recover","respond","conversations"].contains(request.action) { isolatedReply = nil }
        isolatedMessage = nil
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["UNDERWAY_PAUSE_PREVIEW"] == "1" {
            if ProcessInfo.processInfo.environment["CONTINUITY_PREVIEW"] == "1",
               request.conversation == true || request.action == "respond" || request.action == "open" || request.action == "conversations" {
                var result = IsolatedResult(problem: "")
                result.problem = nil
                if request.action == "conversations" {
                    result.conversations = sampleChats.values.map { $0.info }
                } else if let id = request.ticket {
                    let reverse = request.session.hasPrefix("codex:")
                    let info = ConversationInfo(id: id, revision: UUID(), provider: reverse ? "claude" : "codex",
                        project: "Units", destination: reverse ? "Claude personal" : "Codex personal",
                        session: request.session, updated: Date().timeIntervalSince1970)
                    switch request.action {
                    case "takeover":
                        guard request.stopped == true, request.indices == [0], request.excluded == (expiredSample && ProcessInfo.processInfo.environment["EXPIRED_PREVIEW"] == "1" ? [2] : []),
                              request.window == "test", request.editDigest != nil, sampleChats[id] == nil else { return }
                        let summary = "Fixed conversion and coverage."
                        result.taskSummary = summary
                        result.finished = true
                        result.changed = ["Units.swift", "Checks.swift"]
                        result.chatRef = info
                        sampleChats[id] = SuccessorChat(info: info, messages: ["Fix grams and update tests.", summary], pending: false)
                    case "continue":
                        sampleChats[id] = SuccessorChat(info: info, messages: ["Convert kilograms to grams.", "I will use a factor of 1000."], pending: false)
                        result.chat = sampleChats[id]
                    case "open", "respond":
                        guard let saved = sampleChats[id], saved.info.session == request.session else { return }
                        if let note = request.note {
                            guard request.offer == saved.info.revision else { return }
                            sampleChats[id] = SuccessorChat(info: info,
                                messages: saved.messages + [note, "Three kilograms is 3000 grams."], pending: false)
                        }
                        result.chat = sampleChats[id]
                    default: return
                    }
                }
                if request.action == "takeover", ProcessInfo.processInfo.environment["EARLY_RECEIPT"] == "1", let prior = desk {
                    desk = nil
                    work = []
                    accept(IsolatedReply(request, result))
                    receive(prior)
                } else {
                    accept(IsolatedReply(request, result))
                }
                return
            }
            let data: String
            if request.action == "takeover" {
                guard request.excluded == [2], request.indices == [0], request.stopped == true else { return }
                data = #"{"taskSummary":"Fixed conversion and coverage.","changed":["Units.swift","Checks.swift"],"finished":true}"#
            } else if request.taskMode == true && supportsContinuity {
                data = #"{"scope":"example","source":"Claude Max","destination":"ChatGPT personal","project":"Units","branch":"main","taskFiles":["Units.swift","Checks.swift"],"excerpts":["Request\nFix grams and update tests."]}"#
            } else if request.taskMode == true {
                data = #"{"scope":"example","source":"Claude Max","destination":"ChatGPT personal","project":"Units","branch":"main","taskFiles":["Units.swift","Checks.swift","Extra.swift"],"excerpts":["Request\nFix grams and update tests."]}"#
            } else if request.action == "apply" {
                data = #"{"applied":"units.py"}"#
            } else if request.action == "continue" && request.includeFile && request.indices == [0, 1] && ProcessInfo.processInfo.environment["EDIT_PREVIEW"] == "1" {
                data = #"{"answer":"Correct the conversion.","edit":{"scope":"test","source":"Claude Max","destination":"ChatGPT personal","project":"Units","file":"units.py","before":"return n*100","after":"return n*1000"}}"#
            } else if request.action == "preview" && request.includeFile && request.projectKey == nil {
                data = #"{"scope":"test","source":"Claude Max","destination":"ChatGPT personal","projects":{"units":"Units"},"excerpts":["Request\nConvert units."]}"#
            } else {
                data = request.action == "preview" && request.includeFile ?
                #"{"scope":"test","source":"Claude Max","destination":"ChatGPT personal","project":"Units","projectKey":"units","excerpts":["Request\nConvert units.","Source file units.py\nreturn n*100"]}"# :
                request.action == "preview" ?
                #"{"scope":"test","source":"Claude Max · Sample","destination":"ChatGPT personal · Sample","excerpts":["Request\nConvert kilograms to grams.","Response\nA conversion test failed."]}"# :
                #"{"answer":"Proposed change: multiply kilograms by 1000."}"#
            }
            let preview = ProcessInfo.processInfo.environment["REVERSE_PREVIEW"] == "1" ?
                data.replacingOccurrences(of: "Claude Max", with: "Codex personal")
                    .replacingOccurrences(of: "ChatGPT personal", with: "Claude personal") : data
            if var value = try? JSONDecoder().decode(IsolatedResult.self, from: Data(preview.utf8)) {
                if request.taskMode == true && request.action == "preview" {
                    let expire = ProcessInfo.processInfo.environment["EXPIRED_PREVIEW"] == "1" && !expiredSample
                    value.previewExpiresAt = Date().timeIntervalSince1970 + (expire ? -1 : 300)
                    if ProcessInfo.processInfo.environment["EXPIRED_PREVIEW"] == "1", !expire {
                        value.taskFiles?.append("Added.swift")
                    }
                    expiredSample = true
                }
                if request.action == "preview", !request.includeFile,
                   ProcessInfo.processInfo.environment["REOPEN_CHAT_PREVIEW"] == "1" {
                    delayedChatPreview = IsolatedReply(request, value)
                } else {
                    accept(IsolatedReply(request, value))
                }
            }
            return
        }
        #endif
        if ["continue","apply","takeover"].contains(request.action) {
            if request.action == "takeover" {
                UserDefaults.standard.set(try? JSONEncoder().encode(sourceStamp), forKey: "handoff.source")
            }
            UserDefaults.standard.set(try? JSONEncoder().encode(request), forKey: "isolated.request")
        }
        Task {
            do { try await cloud.leave(request.letter()) }
            catch {
                if isolatedPending?.id == request.id {
                    if ["open","recover","respond","conversations"].contains(request.action) {
                        isolatedPending = nil
                        chatMessage = "No confirmation. Reopen the conversation before trying again."
                    } else if request.action == "takeover" {
                        taskProgress = "Delivery uncertain. Keep the original agent stopped until the Mac confirms."
                    } else {
                        isolatedPending = nil
                        isolatedMessage = "Couldn’t contact your Mac. Check the connection."
                    }
                }
            }
        }
        expire(request)
    }

    private func expire(_ request: IsolatedRequest) {
        Task {
            let limit: Double = request.action == "takeover" ? 710 : 155
            try? await Task.sleep(for: .seconds(max(0, request.issued + limit - Date().timeIntervalSince1970)))
            if isolatedPending?.id == request.id {
                isolatedPending = nil
                isolatedMessage = "The Mac hasn’t confirmed the result. Check before retrying."
                if ["open","recover","respond","conversations"].contains(request.action) { chatMessage = isolatedMessage }
            }
        }
    }

    func clearDraft() {
        if let openSession { recovered[openSession] = nil }
        presentedServer = desk?.checkpointServer
        presentedOffer = openSession.flatMap { desk?.checkpointOffers?[$0] }
        isolatedReply = nil
        isolatedMessage = nil
    }

    func presentCheckpoint(_ row: Work) {
        openSession = row.session
        #if DEBUG && targetEnvironment(simulator)
        if let reply = delayedChatPreview, reply.session == row.session {
            delayedChatPreview = nil
            Task { if isolatedPending?.id == reply.id { accept(reply) } }
        }
        #endif
        isolatedMessage = nil
        isolatedReply = row.session.flatMap { key in
            guard let (stamp, reply) = recovered[key], Date().timeIntervalSince(stamp) < 900 else { return nil }
            return reply
        }
        isolatedMessage = isolatedReply?.result.problem
        checkpointMessage = nil
        presentedOffer = row.session.flatMap { desk?.checkpointOffers?[$0] }
        presentedServer = desk?.checkpointServer
    }

    func prepare(_ row: Work) {
        guard checkpoint == nil, reach == .fine, let server = desk?.checkpointServer,
              let session = row.session, let offer = desk?.checkpointOffers?[session], row.state == .working, row.place == nil,
              work.contains(row) else {
            checkpointMessage = "Check that your Mac is online and both apps are up to date."
            return
        }
        guard server == presentedServer, offer == presentedOffer else {
            checkpointMessage = "The task changed. Close Handoff and review it again."
            return
        }
        let request = CheckpointRequest(server: server, session: session, date: Date(), offer: offer)
        checkpoint = request
        checkpointMessage = nil
        Task {
            do { try await cloud.leave(request.letter()) }
            catch {
                if checkpoint?.id == request.id {
                    checkpoint = nil
                    checkpointMessage = "Couldn’t reach the Mac."
                }
            }
        }
        Task {
            try? await Task.sleep(for: .seconds(80))
            if checkpoint?.id == request.id {
                checkpoint = nil
                checkpointMessage = "The Mac hasn’t confirmed a checkpoint. Check your connection."
            }
        }
    }


    func checkMode(_ row: Work) {
        modeResult = nil
        modeMessage = nil
        modeRequest = nil
        guard row.provider == .codex, row.place == nil, let session = row.session,
              let server = desk?.modeServer, reach == .fine else { return }
        sendMode(ModeRequest(server: server, session: session, date: Date()))
    }

    func chooseMode(_ mode: ThreadMode, for row: Work, offer: UUID) {
        guard modeRequest == nil, let result = modeResult, result.offer == offer,
              result.session == row.session, row.provider == .codex,
              result.mode != nil, result.mode != mode, result.expires > Date(),
              let server = desk?.modeServer, reach == .fine,
              work.contains(where: { $0.session == row.session && $0.id == row.id }) else {
            modeUnavailable()
            return
        }
        sendMode(ModeRequest(server: server, session: result.session, date: Date(), change: .init(offer: offer, mode: mode)))
    }

    private func sendMode(_ request: ModeRequest) {
        modeRequest = request
        modeMessage = nil
        modeResult = nil
        Task {
            do {
                try await cloud.leave(request.letter())
            } catch {
                if modeRequest?.id == request.id { modeUnavailable() }
            }
        }
        // A stalled CloudKit upload cannot lock the sheet indefinitely.
        Task {
            try? await Task.sleep(for: .seconds(request.change == nil ? 15 : 48))
            if modeRequest?.id == request.id { modeUnavailable() }
        }
    }

    private func modeUnavailable(changing: Bool = false) {
        let attempted = changing || modeRequest?.change != nil
        modeRequest = nil
        modeResult = nil
        modeMessage = attempted ? "Couldn’t verify the change. Check this conversation in ChatGPT." : nil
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
