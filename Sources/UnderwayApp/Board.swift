import AppKit
import UnderwayCore
import Observation
import SwiftUI

/// What the island shows, and whether it is open.
@MainActor @Observable
final class Board {
    let feedback = FeedbackBox()
    private(set) var work: [Work] = []
    private(set) var inbox = Inbox()
    private(set) var undo: [Dismissal]?
    private var undoTimer: Task<Void, Never>?
    var recent: [Dismissal] { inbox.recent(at: Date()) }
    private(set) var isOpen = false
    /// Little Herd has stopped answering, so only what agents report is here.
    private(set) var isPartial = false
    // Presentation only. Never treat a remote request as a writable session.
    var handoff: Work?
    var displayed: [Work] {
        guard let handoff else { return work }
        var rows = work
        rows.insert(handoff, at: rows.firstIndex { $0.state != .needsYou && $0.state != .stuck } ?? rows.endIndex)
        return rows
    }
    var isEmpty: Bool { displayed.isEmpty && !isPartial && undo == nil && !(isOpen && !recent.isEmpty) }
    /// Work the island opened by itself to announce. Nil when the person opened it.
    private(set) var announced: String?

    /// The question the number keys answer. It changes only when that one is settled,
    /// so a new question can't slip under a key already on its way down.
    private(set) var keyed: String?

    /// The question picked from several. Only one is laid out in full at a time.
    private var picked: String?

    /// The most rows the open island lists.
    static let most = 7

    @ObservationIgnored private let store: Store
    @ObservationIgnored private var watcher: DispatchSourceFileSystemObject?
    @ObservationIgnored private var settle: Task<Void, Never>?
    @ObservationIgnored private var pointerInside = false
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var nextCleanup = Date.distantPast
    /// What Little Herd sees. None of it opens the island: only an agent's own question, problem or finish does.
    @ObservationIgnored private var seen: [Work] = []
    @ObservationIgnored private var retired: Set<String> = []
    @ObservationIgnored private var inactive: [String: Date] = [:]
    private(set) var prompts: [String: Date] = [:]
    @ObservationIgnored private var isHeld = false
    @ObservationIgnored private var conversations: [String: Conversation] = [:]
    /// News that came while a question was up. It gets its turn afterwards.
    @ObservationIgnored private var waiting: Set<String> = []

    /// Lets the person feel and hear the news. Tests pass their own.
    @ObservationIgnored private let tell: @MainActor (Work) -> Void

    private let simulatorFile: URL?
    init(store: Store, simulatorFile: URL? = nil, tell: @escaping @MainActor (Work) -> Void = Board.tellPerson) {
        (self.store, self.tell, self.simulatorFile) = (store, tell, simulatorFile)
    }

    static func tellPerson(_ news: Work) {
        Haptic.play(.generic)
        let said = switch news.state { case .needsYou: "needs you"; case .stuck: "is stuck"; default: "is done" }
        AccessibilityNotification.Announcement("\(news.title) \(said). \(news.subtitle(at: Date()))").post()
    }

    private var directories: [String: String] = [:]
    let checkpoints = CheckpointRequests()
    private(set) var lowCapacity: [String: CapacityOffer] = [:]
    private(set) var nextScan = Date.distantPast
    private var scanPaths: [String: String] = [:]
    private var scanRevision = 0
    private var scanning = false

    #if DEBUG
    func showSampleOffer() {
        guard let id = work.compactMap(\.session).first else { return }
        let data = #"{"token":"sample","remaining":5,"alternate":65,"validUntil":\#(Date().timeIntervalSince1970 + 180)}"#
        scanPaths = localProjects
        lowCapacity[id] = try? JSONDecoder().decode(CapacityOffer.self, from: Data(data.utf8))
    }
    #endif

    func monitorCapacity(watcherUpdated: Date?) {
        let now = Date()
        let paths = localProjects
        lowCapacity = lowCapacity.filter {
            paths[$0.key] != nil && paths[$0.key] == scanPaths[$0.key] && $0.value.current(at: now)
        }
        guard !scanning, !paths.isEmpty, IsolatedHelper.supportsContinuity,
              now >= nextScan,
              watcherUpdated.map({ (-3..<15).contains(now.timeIntervalSince($0)) }) ?? true else { return }
        scanning = true
        let revision = scanRevision
        nextScan = now + 120
        var request = IsolatedRequest(operation: "scan", server: checkpoints.server, at: now)
        request.candidates = Array(paths.keys.sorted().prefix(64))
        Task {
            defer { scanning = false }
            let result = try? await IsolatedHelper.installed.run(request, URL.homeDirectory.path)
            guard revision == scanRevision else { return }
            finishScan(result?.offers, paths: paths, now: Date())
        }
    }

    func finishScan(_ offers: [String: CapacityOffer]?, paths: [String: String], now: Date) {
        let current = localProjects
        // An empty success revokes the offers. A failed read can only
        // retain a matching, unexpired offer until its original deadline.
        if offers == nil { nextScan = now + 15 }
        let previous = lowCapacity.filter { scanPaths[$0.key] == paths[$0.key] }
        scanPaths = paths
        lowCapacity = (offers ?? previous).filter {
            current[$0.key] != nil && current[$0.key] == paths[$0.key] && $0.value.current(at: now)
        }
    }

    func clearOffer(_ request: IsolatedRequest) {
        if let token = request.window ?? request.scope, !token.isEmpty,
           token == lowCapacity[request.session]?.token {
            lowCapacity[request.session] = nil
            if scanning {
                scanRevision += 1
                nextScan = .distantPast
            }
        }
    }
    private(set) var samples: [Work] = []
    func resultFile(_ shot: Work.Screenshot) -> URL { store.imageFile(shot) }
    var phoneWork: [Work] {
        work + inbox.visible(samples, prompts: [:]).map { sample in
            HandoffRehearsal.labeled(sample, offer: lowCapacity[sample.id])
        }
    }

    var localProjects: [String: String] {
        guard !isPartial else { return [:] }
        let eligible = Set(phoneWork.filter { $0.state == .working && $0.place == nil && $0.isCompacting != true &&
            $0.question == nil && $0.provider != nil }.compactMap(\.session))
        return directories.filter { eligible.contains($0.key) }
    }

    func prepareCheckpoint(_ session: String) {
        guard localProjects[session] != nil, let offer = checkpoints.offers[session] else { return }
        let alert = NSAlert()
        alert.messageText = "Prepare a local handoff?"
        alert.informativeText = "Save the branch, commit and names of changed files on this Mac. Switching providers is unavailable until the accounts and editing permissions can be verified."
        alert.addButton(withTitle: "Prepare checkpoint")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task {
            let request = CheckpointRequest(server: checkpoints.server, session: session, date: Date(), offer: offer)
            guard var letter = try? request.letter() else { return }
            letter.left = request.date
            await checkpoints.handle(letter, directories: localProjects)
            let result = NSAlert()
            if let summary = checkpoints.replies.first(where: { $0.request == request.id })?.summary {
                result.messageText = "Partial checkpoint saved on this Mac"
                result.informativeText = "Included \(summary.changes) changed paths. Excluded \(summary.excluded). Nothing was shared."
                result.addButton(withTitle: "Done")
                result.addButton(withTitle: "Show checkpoints")
                if result.runModal() == .alertSecondButtonReturn {
                    NSWorkspace.shared.open(URL.homeDirectory.appending(path: ".local/state/little-herd-jobs/handoffs/checkpoints"))
                }
            } else {
                result.messageText = "Couldn’t confirm a checkpoint"
                result.informativeText = "Check that Little Herd is up to date and the project is registered on this Mac."
                result.runModal()
            }
        }
    }

    var localCodex: Set<String> {
        guard !isPartial else { return [] }
        let visible = Set(work.compactMap(\.session))
        return Set(seen.filter { $0.provider == .codex && $0.place == nil && visible.contains($0.id) }.map(\.id))
    }

    var lead: Work? { displayed.first }
    var shown: [Work] { announced.map { id in work.filter { $0.id == id } } ?? displayed }

    /// The work whose question is laid out in full: the one picked, else the one waiting longest.
    private var expandedQuestion: Work? {
        // Requests sort ahead of grouped completions. Only a question in the
        // rendered slice can show numbered choices or receive a number key.
        let open = shown.prefix(Self.most).filter { $0.state == .needsYou && $0.question != nil }
        return open.first { $0.id == picked } ?? open.first
    }

    var asking: String? { expandedQuestion?.id }

    func watch() {
        try? FileManager.default.createDirectory(at: store.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let descriptor = Darwin.open(store.folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.reload() } }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        watcher = source
        reload()
    }

    private(set) var timings: TaskTimings?
    func reload(quietRestore: Bool = false) {
        let latest = try? store.taskTimings()
        if latest != timings { timings = latest }
        if Date() >= nextCleanup {
            nextCleanup = Date() + 600
            do { try store.pruneCompleted() } catch { NSLog("Could not clear expired completions") }
        }
        if !loaded { inbox = (try? store.readInbox()) ?? Inbox() }
        let old = Dictionary(work.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let reported = store.all().filter { work in
            if let id = work.session {
                if work.state == .needsYou { return true }
                let stale = work.state == .working && (inactive[id].map { work.updated <= $0 + 1 } ?? false)
                if retired.contains(id) || stale {
                    try? store.retire(work)
                    return false
                }
            }
            guard let block = work.block, let session = work.session,
                  let prompt = prompts[session], prompt > work.updated else { return true }
            do { try store.dismiss(block); return false } catch { return true }
        }
        let originals = Dictionary(reported.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let combined = Work.together(reported, seen, now: Date())
        let labels = SimulatorAssignment.labels(at: simulatorFile, for: combined.map { originals[$0.id] ?? $0 })
        let rows = combined.map { work in
            var work = work
            work.link = work.phoneLink(conversations) ?? work.link
            if let original = originals[work.id], work.link != original.link { try? store.remember(work) }
            work.simulator = labels[work.id]
            if store.compacting(work, prompt: work.session.flatMap { prompts[$0] }) {
                work.isCompacting = true
                work.isYourTurn = nil
            }
            return work
        }
        var next = inbox
        next.reconcile(rows, prompts: prompts, now: Date())
        if next != inbox {
            do { try store.saveInbox(next); inbox = next }
            catch { NSLog("Could not save updated dismissals") }
        }
        let fresh = next.visible(rows, prompts: prompts)
        guard fresh != work || !loaded else { return }
        // Only what the person would want to know opens the island: a question, a problem, a finish.
        // An agent stopped at a permission prompt shows in amber but stays quiet: many are answered on the spot.
        let quiet = Set(seen.filter { $0.state == .needsYou }.map(\.id))
        let all = fresh.filter { $0.state != .working && ($0.question != nil || !quiet.contains($0.session ?? "")) && ($0.state != old[$0.id]?.state || $0.question != old[$0.id]?.question) }
            .filter { (loaded || $0.state == .needsYou) && !(quietRestore && $0.isSuccess) }
        work = fresh
        if isEmpty { set(open: false) }
        let reading = isOpen && (announced.map { id in work.contains { $0.id == id && $0.state == .needsYou } } ?? true)
        if let announced, !work.contains(where: { $0.id == announced }) { self.announced = nil }
        if reading {
            // Under the pointer or the keys, the list already shows it. A question stays until it has been dealt with.
            if announced != nil || !(pointerInside || keyed != nil) { waiting.formUnion(all.map(\.id).filter { $0 != announced }) }
        } else if let news = all.first {
            waiting.formUnion(all.dropFirst().map(\.id))
            announce(news)
        }
        loaded = true
    }

    @ObservationIgnored private var paused: [Work]?

    func see(_ herd: HerdWatch, _ conversations: [String: Conversation] = [:], rehearsals: [(Work, String)] = []) {
        directories = herd.localDirectories
        let trials = rehearsals.filter { directories[$0.0.id] == nil }
        let next = trials.map { $0.0 }
        if next != samples {
            samples = next
            scanRevision += 1
            nextScan = .distantPast
        }
        for (row, path) in trials { directories[row.id] = path }
        checkpoints.refresh(directories, prompts: herd.prompts)
        retired = herd.retired
        inactive = herd.inactive
        prompts = herd.prompts
        (seen, self.conversations) = (herd.work, conversations)
        let prior = paused ?? (try? store.pauses()) ?? []
        let live = Set(seen.map(\.id))
        for row in prior where !retired.contains(row.id) && !live.contains(row.id) {
            if (prompts[row.id] ?? .distantPast) <= row.updated &&
                (inactive[row.id] ?? .distantPast) <= row.updated {
                seen.append(row)
            }
        }
        let retained = seen.filter(\.isPaused).sorted { $0.id < $1.id }
        if retained != prior {
            do { try store.rememberPauses(retained, observed: herd.work); paused = retained }
            catch { NSLog("Could not remember paused work") }
        } else { paused = prior }
        if isPartial != herd.isLost { isPartial = herd.isLost }
        reload()
        if isEmpty { set(open: false) }
    }

    private func announce(_ news: Work) {
        tell(news)
        waiting.remove(news.id)
        announced = news.id
        set(open: true)
        settle(after: news.state == .needsYou ? 9 : 5)
    }

    // MARK: Pointer

    func pointer(inside: Bool) {
        guard inside != pointerInside else { return }
        pointerInside = inside
        guard !isHeld else { return }
        if inside {
            settle?.cancel()
            // A question stays put, so its answers don't move from under the pointer.
            guard !isOpen || work.contains(where: { $0.id == announced && $0.state != .needsYou }) else { return }
            // A short dwell, so crossing the menu bar doesn't open it.
            settle = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled else { return }
                self?.openByHand()
            }
        } else {
            if keyed == nil { settle(after: isOpen ? 0.35 : 0) }
        }
    }

    /// While it is being dragged it neither opens nor closes.
    func hold(_ held: Bool) {
        guard held != isHeld else { return }
        isHeld = held
        if held { settle?.cancel() } else if isOpen, !pointerInside, keyed == nil { settle(after: 0.35) }
    }

    func openByHand() {
        guard !isEmpty else { return }
        waiting = []
        picked = nil
        if !isOpen { Haptic.play(.alignment) }
        announced = nil
        set(open: true)
    }

    /// VoiceOver's own way out.
    func dismiss() {
        keyed = nil
        pointerInside = false
        settle(after: 0)
    }

    // MARK: Keys

    func toggleByKey() {
        if keyed != nil { return closeByKey() }
        if isEmpty && !recent.isEmpty { set(open: true) }
        guard !isEmpty else { return About.show() }
        settle?.cancel()
        openByHand()
        keyed = nextQuestion ?? ""
    }

    func closeByKey() {
        guard keyed != nil else { return }
        keyed = nil
        if !pointerInside { settle(after: 0) }
    }

    /// Lays out another open question in full, and points the number keys at it.
    func pick(_ work: Work) {
        picked = work.id
        if keyed != nil { keyed = work.question?.id }
    }

    /// Returns false for a key that means nothing here.
    func press(_ number: Int) -> Bool {
        guard isOpen, let keyed, let asked = expandedQuestion, asked.question?.id == keyed,
              let options = asked.question?.options, options.indices.contains(number - 1) else { return false }
        answer(asked, options[number - 1].label)
        return true
    }

    private var nextQuestion: String? { expandedQuestion?.question?.id }

    private func settle(after seconds: Double) {
        settle?.cancel()
        settle = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, !self.pointerInside, self.keyed == nil, self.isOpen else { return }
            self.set(open: false)
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            self.announced = nil
            if let next = self.work.first(where: { self.waiting.contains($0.id) && $0.state != .working }) { self.announce(next) } else { self.waiting = [] }
        }
    }

    private func set(open: Bool) { if isOpen != open { isOpen = open } }

    // MARK: Actions

    func answer(_ work: Work, _ option: String) {
        guard let question = work.question else { return }
        Haptic.play(.levelChange)
        _ = try? store.answer(work.id, question: question.id, with: option)
        if keyed != nil {
            reload()
            // On to the next question, or out of the way once the choice has been seen to land.
            if let next = nextQuestion { keyed = next } else { keyed = nil; if !pointerInside { settle(after: 1.2) } }
        } else if !pointerInside { settle(after: 1.2) }
    }

    func door(_ work: Work) -> Door? { work.door(conversations) }

    /// The conversation comes up, and the island gets out of its way.
    func open(_ work: Work) {
        guard let door = door(work) else { return }
        if !NSWorkspace.shared.open(door.url) { NSSound.beep() }
        dismiss()
    }

    func apply(_ changes: [Dismissal]) throws {
        var next = inbox
        for change in changes { next.apply(change) }
        guard next != inbox else { return }
        try store.saveInbox(next)
        inbox = next
        if let undo, undo.allSatisfy({ !recent.contains($0) }) { self.undo = nil }
        reload(quietRestore: changes.contains(where: \.restored))
    }

    func hideThread(_ row: Work) {
        guard let change = Dismissal(row, at: Date()) else { return }
        hide([change])
    }

    func clearPaused(_ rows: [Work]) {
        hide(Dismissal.pauses(rows, at: Date()))
    }

    func clearCompleted(_ rows: [Work]) {
        hide(Dismissal.completions(rows, at: Date()))
    }

    private func hide(_ changes: [Dismissal]) {
        guard !changes.isEmpty else { return }
        do {
            try apply(changes)
            let applied = changes.filter { recent.contains($0) }
            guard !applied.isEmpty else { return }
            undo = applied
            undoTimer?.cancel()
            undoTimer = Task { [weak self] in
                try? await Task.sleep(for: .seconds(6))
                if !Task.isCancelled { self?.undo = nil }
            }
        } catch { NSSound.beep() }
    }

    func restore(_ change: Dismissal) {
        restore([change])
    }

    func restore(_ changes: [Dismissal]) {
        do { try apply(changes.map(\.undo)) } catch { NSSound.beep() }
    }

}
