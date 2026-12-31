import Foundation
import Testing
@testable import UnderwayApp
@testable import UnderwayCore

private let start = Date(timeIntervalSince1970: 1_800_000_000)

private func session(_ id: String, _ state: String, quiet: TimeInterval = 0, at now: Date = start, activity: String? = nil) -> [String: Any] {
    var session: [String: Any] = ["id": id, "short": "x", "provider": String(id.prefix { $0 != ":" }), "state": state, "title": "Task \(id)",
                                  "updatedAt": now.addingTimeInterval(-quiet).ISO8601Format()]
    session["activity"] = activity
    return session
}

private func answer(mini: [[String: Any]] = [], air: [[String: Any]] = [], airState: String = "live") throws -> Data {
    func machine(_ name: String, _ isWatcher: Bool, _ state: String, _ sessions: [[String: Any]]) -> [String: Any] {
        ["id": name, "name": name, "shortName": name, "isWatcher": isWatcher, "state": state, "volumes": [], "sessions": sessions]
    }
    return try JSONSerialization.data(withJSONObject: ["version": 1, "watcher": "Mini", "machines": [machine("Mini", true, "live", mini), machine("air", false, airState, air)]])
}

@Test func everyRunningAgentOnEveryMachineIsShown() throws {
    var watch = HerdWatch()
    try watch.hear(answer(mini: [session("claude:1", "active", activity: "Running tests"), session("claude:2", "completed"), session("claude:3", "stalled")],
                          air: [session("codex:4", "active", activity: "Reading files")]), now: start)
    #expect(watch.work.map(\.id) == ["codex:4", "claude:1"])
    #expect(watch.work.map { $0.subtitle(at: start) } == ["Air · Reading files", "Running tests"])
    #expect(watch.work.map(\.isRunning) == [true, true])
    // Asleep or out of reach: what it last said is no longer known to be true.
    try watch.hear(answer(air: [session("codex:4", "active")], airState: "stale"), now: start + 5)
    #expect(watch.work.isEmpty)
}

@Test func anAgentThatStopsIsYourTurnForAnHour() throws {
    var watch = HerdWatch()
    try watch.hear(answer(air: [session("codex:4", "waiting", quiet: 60)]), now: start)
    let work = try #require(watch.work.first)
    #expect(!work.isRunning && !work.isSilent(at: start + 3000) && work.subtitle(at: start) == "Air · Your turn" && work.elapsed(at: start) == "1 min")
    try watch.hear(answer(air: [session("codex:4", "waiting", quiet: 3601)]), now: start)
    #expect(watch.work.isEmpty)
}

@Test func aTurnIsTimedFromWhenItBegan() throws {
    var watch = HerdWatch()
    try watch.hear(answer(mini: [session("claude:1", "waiting", quiet: 600)]), now: start)
    try watch.hear(answer(mini: [session("claude:1", "active", at: start + 5)]), now: start + 5)
    try watch.hear(answer(mini: [session("claude:1", "active", at: start + 90)]), now: start + 90)
    #expect(watch.work.first?.started == start + 5)
}

@Test func silenceFromLittleHerdIsSaidNotShownAsNothingRunning() throws {
    // It is in use, so silence matters even when it hasn't answered yet.
    var watch = HerdWatch()
    watch.miss(now: start)
    #expect(!watch.isLost)
    watch.miss(now: start + 60)
    #expect(watch.isLost)

    try watch.hear(answer(mini: [session("claude:1", "active")]), now: start + 100)
    #expect(!watch.isLost)
    // Counted from the first miss, so a Mac that slept doesn't wake up to a warning.
    watch.miss(now: start + 5000)
    #expect(!watch.isLost && watch.work.count == 1)
    watch.miss(now: start + 5060)
    #expect(watch.isLost && watch.work.isEmpty)
    #expect((try? watch.hear(Data("not found".utf8), now: start + 5065)) == nil)
    #expect(watch.isLost)
}

@Test func aShortSilenceDoesNotRestartAClock() throws {
    var watch = HerdWatch()
    let busy = [session("codex:4", "active")]
    try watch.hear(answer(air: busy), now: start)
    try watch.hear(answer(airState: "offline"), now: start + 300)
    #expect(watch.work.isEmpty)
    try watch.hear(answer(air: [session("codex:4", "active", at: start + 500)]), now: start + 500)
    #expect(watch.work.first?.started == start)
    // After a long one nobody knows whether it is still the same turn.
    try watch.hear(answer(air: [session("codex:4", "active", at: start + 5000)]), now: start + 5000)
    #expect(watch.work.first?.started == start + 5000)
}

@MainActor @Test func aConversationKeptInTwoFilesIsOneRow() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "underway-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let board = Board(store: Store(folder: folder), tell: { _ in })
    var watch = HerdWatch()
    for _ in 1...2 {
        try watch.hear(answer(mini: [session("claude:1", "waiting", quiet: 60, at: Date()), session("claude:1", "active", at: Date())]), now: Date())
        board.see(watch)
    }
    #expect(board.work.map(\.isRunning) == [true])
}

@Test func theLatestActivityComesFirst() throws {
    func asked(_ id: String, _ state: String, quiet: TimeInterval, ago: TimeInterval) -> [String: Any] {
        var one = session(id, state, quiet: quiet)
        one["askedAt"] = (start - ago).ISO8601Format()
        return one
    }
    var watch = HerdWatch()
    try watch.hear(answer(mini: [asked("claude:waited-long", "waiting", quiet: 1800, ago: 2000), asked("claude:just-stopped", "waiting", quiet: 20, ago: 3000),
                                 asked("claude:quiet", "active", quiet: 400, ago: 500), asked("claude:asked-first", "active", quiet: 2, ago: 2400),
                                 asked("claude:asked-last", "active", quiet: 30, ago: 60)]), now: start)
    let finished = reported(.done, session: nil, updated: start - 600)
    #expect(Work.together([finished], watch.work, now: start).map(\.id)
        == ["claude:asked-last", "claude:asked-first", "claude:just-stopped", "claude:quiet", "claude:waited-long", "outcome"])
    // A finish is news for a moment.
    #expect(Work.together([reported(.done, session: nil)], watch.work, now: start).first?.id == "outcome")
}

@Test func anAgentStoppedOnAQuestionNeedsYou() throws {
    var stopped = session("claude:1", "waiting", quiet: 7200)
    stopped["needs"] = "Asks permission: Pushing the branch"
    var busy = session("codex:4", "active")
    busy["askedAt"] = (start - 900).ISO8601Format()
    var watch = HerdWatch()
    try watch.hear(answer(mini: [stopped], air: [busy]), now: start)
    // However long ago: it can't go on without them.
    #expect(watch.work.map(\.state) == [.needsYou, .working] && watch.work[0].subtitle(at: start) == "Asks permission: Pushing the branch")
    #expect(watch.work[1].started == start - 900)

    let both = Work.together([reported(.working, session: "claude:1")], watch.work, now: start)
    #expect(both.map(\.title) == ["Outcome", "Task codex:4"] && both[0].state == .needsYou && both[0].line == "Asks permission: Pushing the branch")
    let card = try #require(Card(both, now: start))
    #expect(card.state == .needsYou && card.options.isEmpty && !card.isAllDone)
}

private func reported(_ state: Work.State, session: String?, updated: Date = start) -> Work {
    var work = Work(id: "outcome", title: "Outcome", agent: nil, steps: ["Build", "Ship"], step: 1, line: "Shipping", state: state, question: nil, started: start, updated: updated)
    work.session = session
    return work
}

private func seen(_ yours: Bool?, line: String = "Running tests", updated: Date = start) -> Work {
    var work = Work(id: "claude:1", title: "Chat", agent: "Claude", steps: [], step: 0, line: line, state: .working, question: nil, started: start, updated: updated)
    (work.session, work.isYourTurn, work.place) = ("claude:1", yours, "Air")
    return work
}

@Test func reportedWorkAndItsConversationAreOnePiece() throws {
    var both = Work.together([reported(.working, session: "claude:1")], [seen(nil)], now: start)
    #expect(both.map(\.title) == ["Outcome"] && both[0].subtitle(at: start) == "Air · Shipping" && both[0].steps.count == 2)
    // Quiet for a while, but its agent isn't.
    both = Work.together([reported(.working, session: "claude:1")], [seen(nil, updated: start + 700)], now: start + 700)
    #expect(both[0].subtitle(at: start + 700) == "Air · Running tests" && both[0].step == 1)
    both = Work.together([reported(.working, session: "claude:1")], [seen(true)], now: start)
    #expect(both.count == 1 && !both[0].isRunning)
    // A question is never made quieter, and a finish gives way only to new work.
    both = Work.together([reported(.needsYou, session: "claude:1")], [seen(true)], now: start)
    #expect(both.map(\.state) == [.needsYou] && both[0].isYourTurn == nil)
    #expect(Work.together([reported(.done, session: "claude:1")], [seen(true)], now: start).count == 1)
    #expect(Work.together([reported(.done, session: "claude:1")], [seen(nil)], now: start).count == 2)
    // Someone else's work stays apart, and what waits comes last.
    #expect(Work.together([reported(.working, session: nil)], [seen(true)], now: start).map(\.title) == ["Outcome", "Chat"])
}

@Test func theCommandKnowsItsConversation() async throws {
    #expect(Command.session(in: ["CLAUDE_CODE_SESSION_ID": "a"]) == "claude:a")
    #expect(Command.session(in: ["CODEX_THREAD_ID": "b"]) == "codex:b")
    #expect(Command.session(in: ["CLAUDE_CODE_SESSION_ID": ""]) == nil)
    let folder = FileManager.default.temporaryDirectory.appending(path: "underway-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = Store(folder: folder)
    _ = await Command(store: store, session: "claude:a").run(["start", "Outcome"])
    _ = await Command(store: store, session: nil).run(["update", "Outcome", "more"])
    #expect(try store.find("Outcome").session == "claude:a")
}

@Test func agentsWaitingForYouDoNotHoldTheCard() throws {
    let resting = try #require(Card([seen(true)], now: start))
    #expect(resting.isAllDone && resting.isYourTurn == true && resting.others == 0)
    var other = seen(nil); (other.id, other.session) = ("codex:2", "codex:2")
    let busy = try #require(Card(Work.inOrder([seen(true), other], now: start), now: start))
    #expect(!busy.isAllDone && busy.id == "codex:2" && busy.others == 0)

    var phone = PhoneCard(); phone.startToken = "s"
    #expect(phone.next([seen(true)], now: start) == nil)
    #expect(phone.next([seen(nil)], now: start) != nil); phone.cardToken = "c"
    // What an agent happens to be doing can wait longer than what it chose to say.
    #expect(phone.next([seen(nil, line: "Reading")], now: start + 30) == nil)
    #expect(phone.next([seen(nil, line: "Reading")], now: start + 61) != nil)
    #expect(phone.next([seen(true)], now: start + 62) != nil)
    #expect(phone.next([seen(true)], now: start + 1000) == .end)
}

@Test func onlyRealNewsGoesToICloudAtOnce() {
    let old = Desk(key: "k", work: [seen(nil)], isHidden: false)
    #expect(Desk(key: "k", work: [seen(nil, line: "Reading", updated: start + 9)], isHidden: false).isSmallNews(after: old))
    #expect(!Desk(key: "k", work: [seen(true)], isHidden: false).isSmallNews(after: old))
    #expect(!Desk(key: "k", work: [], isHidden: false).isSmallNews(after: old))
}

@MainActor @Test func whatLittleHerdSeesNeverOpensTheIsland() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "underway-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let board = Board(store: Store(folder: folder), tell: { Issue.record("disturbed for \($0.title)") })
    var watch = HerdWatch()
    for (index, state) in ["active", "waiting", "active", "completed"].enumerated() {
        var seen = session("claude:1", state, at: Date())
        if index == 1 { seen["needs"] = "Has a question for you" }
        try watch.hear(answer(mini: [seen]), now: Date())
        board.see(watch)
        #expect(!board.isOpen && board.work.count == (index == 3 ? 0 : 1))
    }
}

@MainActor @Test func onlyANewPromptInTheSameConversationClearsAnAlert() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = Store(folder: folder, now: { start })
    try store.start("Test", session: "claude:1")
    try store.finish("Test", line: "Blocked", stuck: true)
    let board = Board(store: store, tell: { _ in })
    var watch = HerdWatch()
    var other = session("claude:2", "active")
    other["askedAt"] = (start + 5).ISO8601Format()
    var original = session("claude:1", "active", at: start + 10)
    try watch.hear(answer(mini: [other, original]), now: start + 10)
    board.see(watch)
    #expect(board.work.first?.state == .stuck)
    original["askedAt"] = (start + 5).ISO8601Format()
    try watch.hear(answer(mini: [original]), now: start + 10)
    board.see(watch)
    #expect(board.work.map(\.id) == ["claude:1"])
    board.see(HerdWatch())
    #expect(board.work.isEmpty)
}

@MainActor @Test func oldReportsCannotReviveRetiredOrStalledAgents() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = Store(folder: folder, now: { start })
    let board = Board(store: store, tell: { _ in })
    for id in ["helper", "archived", "stalled", "other"] {
        try store.start(id, session: "codex:" + id)
    }
    var watch = HerdWatch()
    let data = Data("""
    {"machines":[{"shortName":"Test","isWatcher":true,"state":"live",
    "retiredSessions":["codex:helper","codex:archived"],"sessions":[
    {"id":"codex:stalled","provider":"codex","state":"stalled","title":"Task","updatedAt":"2027-01-15T08:00:00Z"}]}]}
    """.utf8)
    try watch.hear(data, now: start)
    board.see(watch)
    #expect(board.work.map(\.title) == ["other"])
    try watch.hear(answer(), now: start + 10)
    board.see(watch)
    #expect(board.work.map(\.title) == ["other"])
    let before = try store.find("helper")
    #expect(try !store.answer("helper", question: "outdated", with: "Yes"))
    #expect(try store.find("helper") == before)
    #expect(store.all().map(\.title) == ["other"])
    try store.ask("archived", "Still needed?", options: [.init("Yes", "Continue")])
    try watch.hear(data, now: start + 11)
    board.see(watch)
    #expect(board.work.first { $0.id == "archived" }?.state == .needsYou)
    try store.ask("stalled", "Continue?", options: [.init("Go", "Start")])
    board.reload()
    #expect(board.work.first?.state == .needsYou)
    var waiting = session("codex:other", "waiting")
    waiting["needs"] = "Needs permission in Codex"
    try watch.hear(answer(mini: [waiting]), now: start)
    board.see(watch)
    #expect(board.work.first { $0.id == "other" }?.state == .needsYou)
}

@Test func dismissUntilPromptOrDecision() throws {
    var watch = HerdWatch()
    let key = "codex:a"
    try watch.hear(answer(mini: [session(key, "active")]), now: start)
    var row = try #require(watch.work.first)
    let hide = try #require(Dismissal(row, at: start))
    var inbox = Inbox()
    inbox.apply(hide)
    row.updated = start + 6
    row.line = "Next step"
    #expect(inbox.visible([row], prompts: [:]).isEmpty)
    row.state = .done
    #expect(inbox.visible([row], prompts: [:]).isEmpty)
    #expect(inbox.visible([row], prompts: [key: start + 1]) == [row])
    row.state = .needsYou
    #expect(Dismissal(row, at: start) == nil)
    #expect(inbox.visible([row], prompts: [:]) == [row])
    row.state = .stuck
    #expect(inbox.visible([row], prompts: [:]) == [row])
    #expect(inbox.recent(at: start + 86399) == [hide])
    #expect(inbox.recent(at: start + 86400).isEmpty)
    inbox.apply(hide.undo)
    inbox.apply(hide)
    #expect(inbox.recent(at: start).isEmpty)
}

@Test func dismissalsDoNotTransferToNewReports() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = Store(folder: folder, now: { start })
    let first = try store.start("Sample")
    let hide = try #require(Dismissal(first, at: start))
    #expect(hide.hides(try store.update("Sample", line: "More"), prompts: [:]))
    let stuck = try store.finish("Sample", line: "Blocked", stuck: true)
    let alert = try #require(Dismissal(stuck, at: start))
    #expect(alert.hides(stuck, prompts: [:]))
    #expect(!alert.hides(try store.finish("Sample", line: "Again", stuck: true), prompts: [:]))
    var next = first
    next.started = start + 1
    #expect(!hide.hides(next, prompts: [:]))
}

@MainActor @Test func dismissedThreadSurvivesReloadAndRestoresLatestProgress() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = Store(folder: folder)
    let board = Board(store: store, tell: { _ in })
    let sample = try store.start("Sample", session: "codex:sample")
    board.reload()
    let change = try #require(Dismissal(sample, at: Date()))
    let letter = try Letter.change(change)
    try board.apply([try #require(letter.change)])
    #expect(board.work.isEmpty)
    let updated = try store.update("Sample", line: "Changed")
    let restarted = Board(store: store, tell: { _ in })
    restarted.reload()
    #expect(restarted.work.isEmpty)
    try restarted.apply([change.undo, change])
    #expect(restarted.work.map(\.line) == [updated.line])
    #expect(restarted.work.first?.link == updated.phoneLink([:]))
    #expect(restarted.recent.isEmpty)
    try restarted.apply([try #require(Dismissal(updated, at: Date()))])
    try store.ask("Sample", "Ready?", options: [.init("Yes", "Start")])
    restarted.reload()
    #expect(restarted.work.first?.state == .needsYou)
}

@MainActor @Test func compactionIsTemporaryAndCannotCoverQuestions() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = Store(folder: folder, now: { start })
    let id = UUID().uuidString.lowercased()
    let row = try store.start("Scan", line: "Scanning", session: "codex:" + id)
    let board = Board(store: store, tell: { _ in })
    func event(_ name: String, turn: String = "one") throws {
        try store.compaction(JSONEncoder().encode(["session_id": id, "turn_id": turn, "hook_event_name": name, "compact_summary": "private"]))
        board.reload()
    }
    try event("PreCompact")
    #expect(board.lead?.subtitle(at: start) == "Compacting…")
    #expect(Card(board.work, now: start)?.line == "Compacting…")
    try event("PostCompact", turn: "old")
    #expect(board.lead?.isCompacting == true)
    #expect(!store.compacting(row, prompt: start + 1))
    #expect(!Store(folder: folder, now: { start + 601 }).compacting(row, prompt: nil))
    try event("PostCompact")
    #expect(board.lead?.line == "Scanning")
    #expect(board.lead?.isCompacting == nil)
    try store.ask("Scan", "Which?", options: [.init("One","Start")])
    try event("PreCompact")
    #expect(board.lead?.subtitle(at: start) == "Which?")
}

@Test func permissionUnderADismissedBlockIsStillVisible() throws {
    let key = "codex:permission"
    var watch = HerdWatch()
    var waiting = session(key, "waiting")
    waiting["needs"] = "Needs permission"
    try watch.hear(answer(mini: [waiting]), now: start)
    var block = try #require(watch.work.first)
    block.id = "sample"
    block.state = .stuck
    var inbox = Inbox()
    inbox.apply(try #require(Dismissal(block, at: start)))
    let combined = Work.together([block], watch.work, now: start)
    #expect(inbox.visible(combined, prompts: [:]) == watch.work)
}

@Test func latestSwipeWinsRegardlessOfDeliveryOrder() throws {
    var watch = HerdWatch()
    try watch.hear(answer(mini: [session("codex:one", "active")]), now: start)
    let row = try #require(watch.work.first)
    let old = try #require(Dismissal(row, at: start))
    let new = try #require(Dismissal(row, at: start + 2))
    var inbox = Inbox()
    for change in [new, old.undo, old] { inbox.apply(change) }
    #expect(inbox.recent(at: start + 3) == [new])
    #expect(inbox.acknowledges(old))
    #expect(!inbox.acknowledges(new.undo))
    inbox.apply(new.undo)
    #expect(inbox.visible([row], prompts: [:]) == [row])
}

@Test func aNewerTurnStaysVisibleBesideAnOldFinish() {
    let finish = reported(.done, session: "claude:1")
    let turn = seen(true, updated: start + 60)
    var linked = finish
    linked.place = turn.place
    #expect(Work.together([finish], [turn], now: start + 120) == [turn, linked])
}

@Test func aNewPermissionNeverReopensAnAnsweredQuestion() throws {
    let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    let store = Store(folder: home, now: { start })
    let key = "codex:" + UUID().uuidString
    try store.start("Build", session: key)
    let asked = try store.ask("Build", "Which?", options: [.init("First", "Continue")])
    let question = try #require(asked.question)
    var request = session(key, "waiting")
    request["needs"] = "Needs permission in Codex"
    var watch = HerdWatch()
    try watch.hear(answer(mini: [request]), now: start)
    #expect(Work.together(store.all(), watch.work, now: start).first?.question == question)
    try store.answer("Build", question: question.id, with: "First")
    let displayed = Work.together(store.all(), watch.work, now: start)
    let card = try #require(Card(displayed, now: start))
    #expect(displayed.first?.question == nil)
    #expect(card.options.isEmpty && card.question == nil && card.line == "Needs permission in Codex")
    #expect(try store.find("Build").question?.answer == "First")
}

@Test func reportedQuestionsClearAsSoonAsWorkResumes() throws {
    for provider in ["claude", "codex"] {
        let id = provider + ":" + UUID().uuidString
        var entry = session(id, "waiting")
        entry["needs"] = "Has a question for you"
        var watch = HerdWatch()
        try watch.hear(answer(mini: [entry]), now: start)
        let own = reported(.working, session: id)
        let pending = Work.together([own], watch.work, now: start)
        #expect(pending.first?.request == .answer)
        entry["state"] = "active"
        try watch.hear(answer(mini: [entry]), now: start + 1)
        let active = Work.together([own], watch.work, now: start + 1)
        #expect(active.first?.isRunning == true && active.first?.request == nil)
    }
}

@MainActor @Test func aQuestionBeyondTheVisibleRowsCannotTakeANumberKey() throws {
    let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    let store = Store(folder: home, now: { start })
    try store.start("Build")
    try store.ask("Build", "Which?", options: [.init("Now", "Start")])
    let requests = (0..<Board.most).map { i in
        var row = session("codex:" + String(i), "waiting", quiet: 300)
        row["needs"] = "Has a question for you"
        return row
    }
    var watch = HerdWatch()
    try watch.hear(answer(mini: requests), now: start)
    let board = Board(store: store, tell: { _ in })
    board.see(watch)
    try #require(board.isOpen)
    board.toggleByKey()
    #expect(board.work.count == Board.most + 1)
    #expect(board.asking == nil)
    #expect(board.keyed == "")
    #expect(!board.press(1))
    #expect(try store.find("Build").question?.answer == nil)
    board.closeByKey()
}

@Test func onlyAnExplicitPauseSurvivesTheTurnTimeout() throws {
    var watch = HerdWatch()
    var row = session("codex:x", "waiting")
    row["pauseReason"] = "usage"
    try watch.hear(answer(mini: [row]), now: start + 90000)
    let paused = try #require(watch.work.first)
    #expect(paused.subtitle(at: start).contains("Usage limit reached"))
    #expect(paused.isVisible(at: start + 90000))
    let change = try #require(Dismissal(paused, at: start + 200))
    #expect(change.hides(paused, prompts: [:]))
    for state in ["active", "waiting"] {
        var fresh = session("codex:x", state, at: start + 201)
        if state == "waiting" { fresh["needs"] = "permission-prompt" }
        try watch.hear(answer(mini: [fresh]), now: start + 201)
        let work = try #require(watch.work.first)
        #expect(!change.hides(work, prompts: [:]))
        #expect(Card([paused, work], now: start + 201)?.line != paused.subtitle(at: start))
    }
}

@Test func groupedPauseHasItsOwnUndoAndNeverDismissesADecision() throws {
    var watch = HerdWatch()
    var row = session("claude:x", "waiting")
    row["pauseReason"] = "context"
    try watch.hear(answer(mini: [row]), now: start)
    let paused = try #require(watch.work.first)
    #expect(!paused.groupedPause(at: start + 119))
    #expect(paused.groupedPause(at: start + 120))
    #expect(!paused.isSuccess)
    var compacting = paused
    compacting.isCompacting = true
    #expect(!compacting.isPaused)
    var inbox = Inbox()
    let change = try #require(Dismissal.pauses([paused], at: start + 120).first)
    inbox.apply(change)
    #expect(inbox.visible([paused], prompts: [:]).isEmpty)
    #expect(inbox.visible([paused], prompts: [paused.id: start + 1]) == [paused])
    row["needs"] = "permission-prompt"
    try watch.hear(answer(mini: [row]), now: start + 120)
    #expect(watch.work.first?.state == .needsYou)
    #expect(inbox.visible(watch.work, prompts: [:]) == watch.work)
    inbox.apply(change.undo)
    inbox.apply(change)
    #expect(inbox.visible([paused], prompts: [:]) == [paused])
}

@Test @MainActor func aPauseOutlivesRotationAndRestartUntilWorkResumes() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = Store(folder: root, now: { start })
    var watch = HerdWatch()
    var row = session("claude:x", "waiting")
    row["pauseReason"] = "usage"
    try watch.hear(answer(mini: [row]), now: start)
    Board(store: store, tell: { _ in }).see(watch)
    let board = Board(store: store, tell: { _ in })
    try watch.hear(answer(), now: start + 90000)
    board.see(watch)
    #expect(board.work.first?.isPaused == true)
    try watch.hear(answer(mini: [session("claude:x", "active", at: start + 90001)]), now: start + 90001)
    board.see(watch)
    #expect(board.work.first?.isRunning == true)
    #expect(try store.pauses().isEmpty)
}

@Test @MainActor func checkpointRequestUsesOnlyTheLocalProjectOnce() async throws {
    actor Calls {
        var count = 0
        func prepare(_ session: String, _ directory: String) throws -> CheckpointSummary {
            #expect(session == "codex:x")
            #expect(directory == "/fixture")
            count += 1
            return try JSONDecoder().decode(CheckpointSummary.self, from: Data(#"{"changes":2,"excluded":1,"shared":false}"#.utf8))
        }
    }
    let calls = Calls()
    let adapter = LocalCheckpoint { try await calls.prepare($0, $1) }
    let handler = CheckpointRequests(coordinator: adapter, clock: { start })
    handler.refresh(["codex:x": "/fixture"], prompts: [:])
    let offer = try #require(handler.offers["codex:x"])
    let request = CheckpointRequest(server: handler.server, session: "codex:x", date: start, offer: offer)
    var letter = try request.letter()
    let directories = ["codex:x": "/fixture"]
    letter.left = start - 45
    await handler.handle(letter, directories: directories)
    #expect(handler.replies.isEmpty)
    letter.left = start
    await handler.handle(letter, directories: directories)
    await handler.handle(letter, directories: directories)
    #expect(handler.replies.first?.summary?.changes == 2)
    let restarted = CheckpointRequests(coordinator: adapter, clock: { start })
    await restarted.handle(letter, directories: directories)
    #expect(restarted.replies.isEmpty)
    let repeated = CheckpointRequest(server: handler.server, session: "codex:x", date: start, offer: offer)
    var retry = try repeated.letter()
    retry.left = start
    await handler.handle(retry, directories: directories)
    #expect(handler.replies.last?.summary == nil)
    #expect(handler.offers["codex:x"] != offer)
    handler.refresh(directories, prompts: ["codex:x": start])
    let stale = CheckpointRequest(server: handler.server, session: "codex:x", date: start, offer: offer)
    var late = try stale.letter()
    late.left = start
    await handler.handle(late, directories: directories)
    #expect(handler.replies.last?.summary == nil)
    #expect(await calls.count == 1)
}

@Test func pausedMailCannotBeMistakenForCompletedMail() throws {
    var watch = HerdWatch()
    var row = session("claude:x", "waiting")
    row["pauseReason"] = "usage"
    try watch.hear(answer(mini: [row]), now: start)
    let changes = Dismissal.pauses(watch.work, at: start + 130)
    let letter = try Letter.batch(changes)
    #expect(letter.name.hasPrefix("paused-"))
    #expect(letter.batch == changes)
    #expect(Letter("completed-old", letter.body).batch == nil)
    #expect(try Letter.batch(changes.map(\.undo)).batch == changes.map(\.undo))
}

@Test @MainActor func isolatedContinuationRequiresOneLiveMatchingPreview() async throws {
    actor Stub {
        var counts = [String: Int]()
        func call(_ request: IsolatedRequest, _ path: String) throws -> IsolatedResult {
            #expect(path == "/fixture")
            counts[request.action, default: 0] += 1
            let body = request.action == "preview" ?
                #"{"scope":"snapshot","excerpts":["Request\nConvert","Response\nPending"]}"# :
                #"{"answer":"Proposed change"}"#
            return try JSONDecoder().decode(IsolatedResult.self, from: Data(body.utf8))
        }
    }
    let fake = Stub(), sid = "codex:" + UUID().uuidString
    let helper = IsolatedHelper { try await fake.call($0, $1) }
    let paths = [sid: "/fixture"]
    let handler = CheckpointRequests(clock: { start })
    handler.refresh(paths, prompts: [:])
    let offer = try #require(handler.offers[sid])
    func receive(_ request: IsolatedRequest, at date: Date = start) async throws -> IsolatedReply? {
        var letter = try request.letter()
        letter.left = date
        return await handler.isolated(letter, directories: paths, helper: helper)
    }
    let request = IsolatedRequest(server: handler.server, session: sid, offer: offer, at: start)
    let first = try await receive(request)
    let reply = try #require(first)
    #expect(reply.matches(request))
    func approve(_ selected: [Int]) -> IsolatedRequest {
        IsolatedRequest(server: handler.server, session: sid, offer: offer, at: start,
                        preview: reply, indices: selected)
    }
    let expired = try await receive(approve([0]), at: start - 46)
    #expect(expired == nil)
    for invalid in [[1, 0], [], [0, 2], [1, 1]] as [[Int]] {
        let bad = try await receive(approve(invalid))
        #expect(bad?.result.answer == nil)
    }
    let action = approve([0])
    let accepted = try await receive(action)
    #expect(accepted?.result.answer == "Proposed change")
    let duplicate = try await receive(action)
    #expect(duplicate == nil)
    let replay = try await receive(approve([0]))
    #expect(replay?.result.answer == nil)
    let calls = await fake.counts
    #expect(calls == ["preview": 1, "continue": 1])
}

@Test @MainActor func onlyTheExactConfirmedDraftCanWriteOnce() async throws {
    actor Broker {
        var writes = 0
        func run(_ request: IsolatedRequest) throws -> IsolatedResult {
            let data: String
            switch request.action {
            case "preview": data = #"{"scope":"preview","excerpts":["Request\nFix","Source file units.py\nold"]}"#
            case "continue":
                data = #"{"answer":"Fix","edit":{"file":"units.py","before":"old","after":"new","project":"Units","source":"a","destination":"b","scope":"edit"}}"#
            default:
                writes += 1
                data = #"{"applied":"units.py"}"#
            }
            return try JSONDecoder().decode(IsolatedResult.self, from: Data(data.utf8))
        }
    }
    let broker = Broker()
    let helper = IsolatedHelper { request, _ in try await broker.run(request) }
    let handler = CheckpointRequests(clock: { start })
    let key = "claude:" + UUID().uuidString, paths = [key: "/fixture"]
    handler.refresh(paths, prompts: [:])
    let offer = try #require(handler.offers[key])
    func send(_ request: IsolatedRequest) async throws -> IsolatedReply? {
        var letter = try request.letter()
        letter.left = start
        return await handler.isolated(letter, directories: paths, helper: helper)
    }
    let preview = try await send(IsolatedRequest(server: handler.server, session: key, offer: offer, at: start, includeFile: true))
    let draft = try await send(IsolatedRequest(server: handler.server, session: key, offer: offer, at: start,
                                                preview: preview, indices: [0, 1], includeFile: true))
    let reply = try #require(draft)
    func grant() throws -> IsolatedRequest {
        try #require(IsolatedRequest(confirmingStopFor: reply, at: start))
    }
    let decoder = JSONDecoder()
    for (field, value) in ["stopped": false as Any, "scope": "other", "editDigest": "other"] {
        let data = try JSONEncoder().encode(grant())
        var body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        body[field] = value
        let forged = try decoder.decode(IsolatedRequest.self, from: JSONSerialization.data(withJSONObject: body))
        let bad = try await send(forged)
        #expect(bad?.result.applied == nil)
    }
    #expect(await broker.writes == 0)
    let confirmation = try grant()
    let applied = try await send(confirmation)
    #expect(applied?.result.applied == "units.py")
    let duplicate = try await send(confirmation)
    let replay = try await send(grant())
    #expect(duplicate == nil && replay?.result.applied == nil)
    #expect(await broker.writes == 1)
}

@Test @MainActor func taskConsentCoversMultipleFilesOnce() async throws {
    actor Broker {
        var writes = 0
        func run(_ request: IsolatedRequest) throws -> IsolatedResult {
            let data: String
            switch request.action {
            case "preview": data = #"{"source":"a","destination":"b","branch":"main","project":"Units","scope":"task","taskFiles":["a.py","b.py","c.py"],"excerpts":["Request\nFix"]}"#
            default:
                writes += 1
                data = #"{"changed":["a.py","b.py"],"finished":true,"taskSummary":"Done"}"#
            }
            return try JSONDecoder().decode(IsolatedResult.self, from: Data(data.utf8))
        }
    }
    let broker = Broker()
    let helper = IsolatedHelper { request, _ in try await broker.run(request) }
    let handler = CheckpointRequests(clock: { start })
    let key = "claude:" + UUID().uuidString, paths = [key: "/fixture"]
    handler.refresh(paths, prompts: [:])
    let offer = try #require(handler.offers[key])
    func send(_ request: IsolatedRequest) async throws -> IsolatedReply? {
        var letter = try request.letter()
        letter.left = start
        return await handler.isolated(letter, directories: paths, helper: helper)
    }
    let preview = try await send(IsolatedRequest(server: handler.server, session: key, offer: offer, at: start, includeFile: true, taskMode: true))
    let metadata = try JSONSerialization.jsonObject(with: JSONEncoder().encode(preview?.result)) as? [String: Any]
    #expect(metadata?["previewExpiresAt"] as? Double == start.timeIntervalSince1970 + 300)
    let reply = try #require(preview)
    #expect(IsolatedRequest(takingOver: reply, selected: [], excluding: [], at: start) == nil)
    #expect(IsolatedRequest(takingOver: reply, selected: [0], excluding: [0, 1, 2], at: start) == nil)
    func grant() throws -> IsolatedRequest {
        try #require(IsolatedRequest(takingOver: reply, selected: [0], excluding: [2], at: start))
    }
    let decoder = JSONDecoder()
    for (field, value) in ["stopped": false as Any, "scope": "other", "editDigest": "other"] {
        let data = try JSONEncoder().encode(grant())
        var body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        body[field] = value
        let forged = try decoder.decode(IsolatedRequest.self, from: JSONSerialization.data(withJSONObject: body))
        let bad = try await send(forged)
        #expect(bad?.result.changed == nil)
    }
    #expect(await broker.writes == 0)
    let stopped = try grant()
    let cancel = IsolatedRequest(controlFor: stopped, cancel: true, at: start)
    _ = try await send(cancel)
    let late = try await send(stopped)
    #expect(late?.result.changed == nil)
    #expect(await broker.writes == 0)
    let confirmation = try grant()
    let applied = try await send(confirmation)
    #expect(applied?.result.changed == ["a.py", "b.py"])
    let duplicate = try await send(confirmation)
    let replay = try await send(grant())
    #expect(duplicate == nil && replay?.result.changed == nil)
    #expect(await broker.writes == 1)
}

@Test func lowCapacityIsFreshAndNeverAssumesAnUnknownReset() throws {
    let now = Date(timeIntervalSince1970: 10_000)
    let data = #"{"token":"window","remaining":5,"alternate":72,"validUntil":10210}"#
    let offer = try JSONDecoder().decode(CapacityOffer.self, from: Data(data.utf8))
    #expect(offer.reset == nil && offer.current(at: now))
    #expect(!offer.current(at: now + 210))
    #expect(!offer.current(at: now - 60))
}

@Test @MainActor func repliesNeedTheCurrentMacButNotTheOldRow() async throws {
    actor Log {
        var count = 0
        func sent() { count += 1 }
    }
    let log = Log()
    let helper = IsolatedHelper { _,_ in
        await log.sent()
        return IsolatedResult(problem: "synthetic result")
    }
    let handler = CheckpointRequests(clock: { start })
    let data = #"{"id":"\#(UUID())","revision":"\#(UUID())","provider":"codex","session":"claude:example","project":"Units","destination":"Personal","updated":123}"#
    let info = try JSONDecoder().decode(ConversationInfo.self, from: Data(data.utf8))
    func send(_ server: UUID, age: TimeInterval = 0) async throws {
        let request = IsolatedRequest(operation: "respond", server: server, info: info, note: "Next?", at: start - age)
        var letter = try request.letter()
        letter.left = start
        _ = await handler.isolated(letter, directories: [:], helper: helper)
        _ = await handler.isolated(letter, directories: [:], helper: helper)
    }
    try await send(UUID())
    try await send(handler.server, age: 46)
    #expect(await log.count == 0)
    try await send(handler.server)
    #expect(await log.count == 1)
}

@Test func rehearsalUsesOnlyItsTwoPrivateFoldersAndExpires() throws {
    let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let key = UUID()
    let sample = HandoffRehearsal(run: key, started: start.timeIntervalSince1970)
    let pairs = sample.rows(at: start, base: base)
    #expect(pairs.map { $0.0.session } == ["claude:demo-", "codex:demo-"].map { $0 + key.uuidString.lowercased() })
    #expect(pairs.allSatisfy { !$0.0.isRunning && $0.0.isYourTurn == true && $0.0.provider != nil })
    #expect(pairs.map { $0.1 } == ["Codex","Claude"].map { base.path + "/" + key.uuidString.lowercased() + "/Demo to " + $0 })
    #expect(sample.rows(at: start - 1, base: base).isEmpty)
    #expect(sample.rows(at: start + 86400, base: base).isEmpty)
}

@MainActor @Test func samplesArePhoneOnlyAndDisappearOnStop() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let board = Board(store: Store(folder: folder), tell: { _ in })
    var watch = HerdWatch()
    try watch.hear(answer(mini: []), now: Date())
    let trial = HandoffRehearsal(run: UUID(), started: start.timeIntervalSince1970)
    board.see(watch, rehearsals: trial.rows(at: start, base: folder))
    #expect(board.work.isEmpty)
    #expect(board.phoneWork.count == 2)
    #expect(board.localProjects.count == 2)
    board.see(watch)
    #expect(board.phoneWork.isEmpty)
    #expect(board.localProjects.isEmpty)
}

@Test func onlyTheClaudeDestinationCanShowPaidHeadroom() throws {
    let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let trial = HandoffRehearsal(run: UUID(), started: start.timeIntervalSince1970)
    let data = #"{"remaining":5,"alternate":80,"extraUsage":true,"validUntil":1800000100,"token":"demo"}"#
    var offer = try JSONDecoder().decode(CapacityOffer.self, from: Data(data.utf8))
    let rows = trial.rows(at: start, base: base).map { $0.0 }
    let paid = rows.map { HandoffRehearsal.labeled($0, offer: offer).title }
    #expect(paid == ["Demo · Claude → Codex", "Demo · Codex → Claude · Paid extra usage"])
    offer.extraUsage = nil
    #expect(rows.allSatisfy { HandoffRehearsal.labeled($0, offer: offer) == $0 })
}

@MainActor @Test func missedRefreshKeepsOnlyUnexpiredOffersForTheSameProject() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let board = Board(store: Store(folder: folder), tell: { _ in })
    var watch = HerdWatch()
    try watch.hear(answer(mini: []), now: start)
    let trial = HandoffRehearsal(run: UUID(), started: start.timeIntervalSince1970)
    let rows = trial.rows(at: start, base: folder)
    board.see(watch, rehearsals: rows)
    let paths = board.localProjects
    let id = rows[0].0.id
    let data = #"{"remaining":5,"alternate":60,"validUntil":1800000210,"token":"sample"}"#
    let offer = try JSONDecoder().decode(CapacityOffer.self, from: Data(data.utf8))
    let news = [id: offer]
    board.finishScan(news, paths: paths, now: start)
    #expect(board.lowCapacity == news)
    board.finishScan(nil, paths: paths, now: start + 120)
    #expect(board.lowCapacity == news)
    #expect(board.nextScan == start + 135)
    board.finishScan(nil, paths: paths, now: start + 210)
    #expect(board.lowCapacity.isEmpty)
    board.finishScan(news, paths: paths, now: start)
    board.finishScan([:], paths: paths, now: start + 120)
    #expect(board.lowCapacity.isEmpty)
    board.finishScan(news, paths: paths, now: start)
    board.see(watch, rehearsals: trial.rows(at: start, base: folder.appending(path: "other")))
    board.finishScan(nil, paths: paths, now: start + 120)
    #expect(board.lowCapacity.isEmpty)
}

@Test func scanClockUsesOnlyTheLocalWatcher() throws {
    var watch = HerdWatch()
    let data = #"{"machines":[{"shortName":"Other","state":"live","isWatcher":false,"sessions":[],"lastUpdated":"2026-01-02T00:00:00Z"},{"shortName":"Local","state":"live","isWatcher":true,"sessions":[],"lastUpdated":"2026-01-01T00:00:00Z"}]}"#
    try watch.hear(Data(data.utf8), now: start)
    #expect(watch.watcherUpdated?.ISO8601Format() == "2026-01-01T00:00:00Z")
    try watch.hear(answer(), now: start)
    #expect(watch.watcherUpdated == nil)
}

@Test func galleryStaysOpenDuringPermissionButNeverFollowsAReplacement() throws {
    let id = "codex:" + UUID().uuidString
    var own = reported(.working, session: id)
    own.started = start - 90
    own.screenshots = [.init(id: UUID(), caption: "Before")]
    var entry = session(id, "waiting")
    entry["needs"] = "Needs permission in Codex"
    var watch = HerdWatch()
    try watch.hear(answer(mini: [entry]), now: start)
    let pending = Work.together([own], watch.work, now: start)
    #expect(own.currentGallery(in: pending) == own.gallery)
    var replacement = own
    replacement.screenshots = [.init(id: UUID(), caption: "Different task")]
    #expect(own.currentGallery(in: [replacement]).isEmpty)
}
