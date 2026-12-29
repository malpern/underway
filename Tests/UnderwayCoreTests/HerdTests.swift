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
        == ["claude:asked-last", "claude:asked-first", "claude:just-stopped", "claude:quiet", "outcome", "claude:waited-long"])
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
