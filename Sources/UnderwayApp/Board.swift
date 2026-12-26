import AppKit
import UnderwayCore
import Observation

/// What the island shows, and whether it is open.
@MainActor @Observable
final class Board {
    private(set) var work: [Work] = []
    private(set) var isOpen = false
    /// Work the island opened by itself to announce. Nil when the person opened it.
    private(set) var announced: String?

    /// The question the number keys answer. It changes only when that one is settled,
    /// so a new question can't slip under a key already on its way down.
    private(set) var keyed: String?

    @ObservationIgnored private let store: Store
    @ObservationIgnored private var watcher: DispatchSourceFileSystemObject?
    @ObservationIgnored private var settle: Task<Void, Never>?
    @ObservationIgnored private var pointerInside = false
    @ObservationIgnored private var loaded = false

    init(store: Store) { self.store = store }

    var lead: Work? { work.first }
    var shown: [Work] { announced.map { id in work.filter { $0.id == id } } ?? work }

    func watch() {
        try? FileManager.default.createDirectory(at: store.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let descriptor = open(store.folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.reload() } }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        watcher = source
        reload()
    }

    private func reload() {
        let old = Dictionary(uniqueKeysWithValues: work.map { ($0.id, $0) })
        let fresh = store.all()
        guard fresh != work || !loaded else { return }
        // Only what the person would want to know opens the island: a question, a problem, a finish.
        let news = fresh.first { $0.state != .working && ($0.state != old[$0.id]?.state || $0.question != old[$0.id]?.question) }
        work = fresh
        if work.isEmpty { set(open: false) }
        if let announced, !work.contains(where: { $0.id == announced }) { self.announced = nil }
        if let news, loaded || news.state == .needsYou, !(isOpen && announced == nil && (pointerInside || keyed != nil)) { announce(news) }
        loaded = true
    }

    private func announce(_ news: Work) {
        Haptic.play(.generic)
        announced = news.id
        set(open: true)
        settle(after: news.state == .needsYou ? 9 : 5)
    }

    // MARK: Pointer

    func pointer(inside: Bool) {
        guard inside != pointerInside else { return }
        pointerInside = inside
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

    func openByHand() {
        guard !work.isEmpty else { return }
        if !isOpen { Haptic.play(.alignment) }
        announced = nil
        set(open: true)
    }

    // MARK: Keys

    func toggleByKey() {
        if keyed != nil { return closeByKey() }
        guard !work.isEmpty else { return About.show() }
        settle?.cancel()
        openByHand()
        keyed = nextQuestion ?? ""
    }

    func closeByKey() {
        guard keyed != nil else { return }
        keyed = nil
        if !pointerInside { settle(after: 0) }
    }

    /// Returns false for a key that means nothing here.
    func press(_ number: Int) -> Bool {
        guard let asked = work.first(where: { $0.question?.id == keyed && $0.state == .needsYou }),
              let options = asked.question?.options, options.indices.contains(number - 1) else { return false }
        answer(asked, options[number - 1].label)
        return true
    }

    private var nextQuestion: String? { work.first { $0.state == .needsYou }?.question?.id }

    private func settle(after seconds: Double) {
        settle?.cancel()
        settle = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, !self.pointerInside, self.keyed == nil, self.isOpen else { return }
            let seen = self.announced == nil ? self.work.filter { $0.state == .done } : []
            self.set(open: false)
            // Finished work leaves once it has been looked at, not before.
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            self.announced = nil
            try? self.store.clear(seen: seen)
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

    func remove(_ work: Work) { try? store.remove(work.id) }
}
