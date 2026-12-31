import Foundation
import os
import Testing
@testable import UnderwayApp
@testable import UnderwayCore

/// Every test has its own folder and its own clock.
private final class Desk: Sendable {
    let folder = FileManager.default.temporaryDirectory.appending(path: "underway-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let time = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_000_000))
    var store: Store { Store(folder: folder, now: { self.now }) }
    var now: Date { time.withLock { $0 } }
    func pass(_ seconds: TimeInterval) { time.withLock { $0 += seconds } }
    func command(pause: @escaping @Sendable () async -> Void = {}) -> Command {
        Command(store: store, now: { self.now }, pause: pause)
    }
    deinit { try? FileManager.default.removeItem(at: folder) }
}

@Test func aPieceOfWorkFromStartToFinish() async throws {
    let desk = Desk()
    #expect(await desk.command().run(["start", "Pack fix", "--steps", "Build, Check,Merge"]).output == "pack-fix")
    desk.pass(372)
    #expect(await desk.command().run(["update", "pack FIX", "test-full", "--step", "check"]).status == 0)
    var work = try desk.store.find("Pack fix")
    #expect(work.step == 1 && work.subtitle(at: desk.now) == "test-full" && work.elapsed(at: desk.now) == "6:12")

    desk.pass(720)
    #expect(work.subtitle(at: desk.now) == "No update for 12 min")

    #expect(await desk.command().run(["done", "Pack fix", "Ready to try"]).status == 0)
    work = try desk.store.find("Pack fix")
    desk.pass(9000)
    #expect(work.state == .done && work.step == 3 && work.elapsed(at: desk.now) == "18 min")

    try desk.store.clear(seen: [work])
    #expect(desk.store.all().isEmpty)
}

@Test func aQuestionStaysUpUntilItIsAnswered() async throws {
    let desk = Desk()
    _ = try desk.store.start("Pack fix")
    let command = desk.command { [desk] in
        // Routine news arrives while the question is open, then the person answers.
        _ = try? desk.store.update("Pack fix", line: "still building")
        guard let open = try? desk.store.find("Pack fix"), let question = open.question else { return }
        #expect(open.state == .needsYou && open.subtitle(at: desk.now) == "Ask first?")
        #expect((try? desk.store.answer("Pack fix", question: "an older question", with: "No")) == false)
        #expect((try? desk.store.answer("Pack fix", question: question.id, with: "Yes")) == true)
    }
    #expect(await command.run(["ask", "Pack fix", "Ask first?", "--why", "It matters", "--option", "Yes: nothing lost", "--option", "No: faster: riskier", "--recommend", "Yes"]) == .init(output: "Yes", status: 0))
    let answered = try desk.store.find("Pack fix")
    #expect(answered.state == .working && answered.question?.why == "It matters" && answered.question?.recommended == "Yes")
    #expect(answered.question?.options == [.init("Yes", "nothing lost"), .init("No", "faster: riskier")])

    let ignored = desk.command { [desk] in desk.pass(5) }
    #expect(await ignored.run(["ask", "Pack fix", "Again?", "--option", "Yes: go", "--timeout", "10"]).status == Command.unanswered)
    #expect(try desk.store.find("Pack fix").state == .needsYou)

    let removed = desk.command { [desk] in try? desk.store.remove("Pack fix") }
    #expect(await removed.run(["wait", "Pack fix"]).status == 1)
}

@Test func finishedWorkThatRestartedIsNotCleared() throws {
    let desk = Desk()
    _ = try desk.store.start("Pack fix")
    let seen = try desk.store.finish("Pack fix", line: "Ready")
    desk.pass(1)
    _ = try desk.store.start("Pack fix")
    try desk.store.clear(seen: [seen])
    #expect(desk.store.all().count == 1)
}

@Test func whatNeedsYouComesFirst() throws {
    let desk = Desk()
    for title in ["Older", "Newer", "Finished", "Stuck", "Question"] { _ = try desk.store.start(title); desk.pass(1) }
    _ = try desk.store.finish("Finished", line: "ok")
    _ = try desk.store.finish("Stuck", line: "no", stuck: true)
    _ = try desk.store.ask("Question", "Which?", options: [.init("A", "go")])
    desk.pass(1)
    _ = try desk.store.start("Second question")
    _ = try desk.store.ask("Second question", "Which?", options: [.init("A", "go")])
    desk.pass(1)
    // News about the later question doesn't move it ahead.
    _ = try desk.store.update("Second question", line: "news")
    _ = try desk.store.update("Older", line: "news")
    #expect(desk.store.all().map(\.title) == ["Question", "Second question", "Stuck", "Finished", "Newer", "Older"])
}

@Test(arguments: [
    ["start", "!!!"], ["update", "Nothing here", "x"], ["update", "Real"], ["update", "Real", "x", "--step", "Paint"],
    ["ask", "Real", "Which?"], ["ask", "Real", "Which?", "--option", "A"], ["ask", "Real", "Which?", "--option", "A: x", "--option", "A: y"],
    ["ask", "Real", "Which?", "--option", "A: x", "--recommend", "B"], ["ask", "Real", "Which?", "--option", "A: x", "--picture", "/nowhere.png"], ["done", "Real"],
    ["done", "Real", "x", "--loud", "yes"], ["dance"], ["wait", "Real"], ["start", "A", "--steps"],
])
func mistakesAreRefusedAndChangeNothing(arguments: [String]) async throws {
    let desk = Desk()
    let before = try desk.store.start("Real", steps: ["Build"])
    let result = await desk.command().run(arguments)
    #expect(result.status == 1 && result.output.hasPrefix("underway: "))
    #expect(desk.store.all() == [before])
}

@Test func manyAgentsAtOnceLoseNothing() async throws {
    let desk = Desk()
    _ = try desk.store.start("Shared", steps: ["One", "Two"])
    await withTaskGroup(of: Void.self) { group in
        for index in 0..<40 {
            group.addTask { _ = try? desk.store.start("Agent \(index)") }
            group.addTask { _ = try? desk.store.update("Shared", line: "line \(index)", step: index == 7 ? "Two" : nil) }
        }
    }
    #expect(desk.store.all().count == 41)
    #expect(try desk.store.find("Shared").step == 1)
}

@MainActor @Test func otherNewsNeverReplacesAnOpenQuestion() async throws {
    let desk = Desk()
    for title in ["Asking", "Other"] { _ = try desk.store.start(title); desk.pass(1) }
    let board = Board(store: desk.store, tell: { _ in })
    board.reload()
    _ = try desk.store.ask("Asking", "Which?", options: [.init("A", "go")])
    board.reload()
    #expect(board.isOpen && board.shown.map(\.title) == ["Asking"])
    _ = try desk.store.finish("Other", line: "Ready")
    _ = try desk.store.start("Later")
    _ = try desk.store.ask("Later", "And this?", options: [.init("A", "go")])
    board.reload()
    #expect(board.isOpen && board.shown.map(\.title) == ["Asking"])
}

@Test func lateSessionRepairsTheLinkWithoutReplacingItsOwner() async throws {
    let desk = Desk()
    let command = Command(store: desk.store, session: "codex:thread", now: { desk.now })
    for verb in ["update", "ask", "stuck", "done"] {
        try desk.store.start("Task")
        let extra = verb == "ask" ? ["--option", "Yes: proceed", "--timeout", "0"] : []
        _ = await command.run([verb, "Task", "News"] + extra)
        let work = try desk.store.find("Task")
        #expect(work.phoneLink([:])?.query == "codex_thread_id=thread")
        _ = await Command(store: desk.store, session: "claude:other").run(["update", "Task", "More"])
        #expect(try desk.store.find("Task").session == "codex:thread")
    }
}

@Test func blockedAlertsExpireFromTheirLastReportOnly() throws {
    let desk = Desk()
    try desk.store.start("Task")
    desk.pass(500)
    try desk.store.finish("Task", line: "Blocked", stuck: true)
    try desk.store.start("Choice")
    try desk.store.ask("Choice", "Go?", options: [.init("Yes", "Proceed")])
    desk.pass(86399)
    #expect(desk.store.all().count == 2)
    desk.pass(1)
    #expect(desk.store.all().map(\.title) == ["Choice"])
    #expect(Card([try desk.store.find("Task")], now: desk.now) == nil)
    try desk.store.update("Task", line: "Back")
    #expect(desk.store.all().count == 2)
}

@Test func aLateDismissalCannotHideAnotherBlockOrQuestion() throws {
    let desk = Desk()
    try desk.store.start("Task")
    try desk.store.finish("Task", line: "Blocked", stuck: true)
    let first = try #require(desk.store.find("Task").block)
    let sent = try Letter.dismissal(first)
    let received = try #require(sent.dismissal)
    try desk.store.dismiss(received)
    #expect(desk.store.all().isEmpty)
    try desk.store.finish("Task", line: "Blocked", stuck: true)
    try desk.store.dismiss(received)
    #expect(desk.store.all().first?.state == .stuck)
    try desk.store.ask("Task", "Continue?", options: [.init("Yes", "Proceed")])
    try desk.store.dismiss(received)
    #expect(desk.store.all().first?.state == .needsYou)
}

@Test func aRemoteLinkSurvivesSilenceButDoesNotTransferToANewTask() throws {
    let desk = Desk()
    var task = try desk.store.start("Task", session: "claude:a")
    task.link = Work.claude("session_known")
    try desk.store.remember(task)
    #expect(try desk.store.find("Task").link == task.link)
    try desk.store.start("Task", session: "claude:b")
    try desk.store.remember(task)
    #expect(try desk.store.find("Task").link == nil)
}

@Test func aLegacyAlertAtTheTitleLimitCanBeDismissed() throws {
    let desk = Desk()
    let title = String(repeating: "a", count: 59) + " task"
    var legacy = try desk.store.start(title)
    legacy.state = .stuck
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .secondsSince1970
    try encoder.encode(legacy).write(to: desk.folder.appending(path: legacy.id + ".json"))
    let block = try #require(desk.store.all().first?.block)
    try desk.store.dismiss(block)
    #expect(desk.store.all().isEmpty)
}

@Test func remainingTimeRequiresEvidenceAndCanBeCleared() async throws {
    let desk = Desk()
    let result = await desk.command().run(["start", "Compile", "--eta-seconds", "300"])
    #expect(result.status == 0)
    guard result.status == 0 else { return }
    var work = try desk.store.find("Compile")
    #expect(work.timeLabel(at: desk.now) == "~5m left")
    #expect(work.timeLabel(at: desk.now, compact: true) == "~5m")
    desk.pass(90)
    #expect(work.timeLabel(at: desk.now) == "~4m left")
    #expect(work.timeLabel(at: desk.now + 151) == "~59s left")
    #expect(work.timeLabel(at: desk.now + 210) == "Estimating…")
    work.isYourTurn = true
    #expect(work.timeLabel(at: desk.now).isEmpty)
    #expect(await desk.command().run(["update", "Compile", "--eta-seconds", "0"]).status == 0)
    #expect(try desk.store.find("Compile").estimatedFinish == nil)
    #expect(await desk.command().run(["update", "Compile", "--eta-seconds", "-1"]).status == 1)
}

@Test func onlyConsistentRepeatsGetAnEstimate() throws {
    let desk = Desk()
    func start() throws -> Work { try desk.store.start("Release", steps: ["Build", "Test"]) }
    for duration in [300.0, 280, 320, 300] {
        #expect(try start().estimatedFinish == nil)
        desk.pass(duration)
        try desk.store.finish("Release", line: "Ready")
        try desk.store.finish("Release", line: "Ready")
    }
    #expect(try desk.store.start("Release", steps: ["Build", "Ship"]).estimatedFinish == nil)
    let predicted = try start()
    #expect(predicted.estimatedFinish == desk.now + 300)
    #expect(predicted.timeLabel(at: desk.now, spoken: true) == "About 5 minutes left")
    desk.pass(900)
    try desk.store.finish("Release", line: "Done")
    #expect(try start().estimatedFinish == nil)
}

@Test func estimatesYieldToPausesQuestionsAndActualDuration() throws {
    let desk = Desk()
    var work = try desk.store.start("Tests", remaining: 4500)
    #expect(work.timeLabel(at: desk.now) == "~1h15m")
    #expect(work.timeLabel(at: desk.now + 600).isEmpty)
    work.isCompacting = true
    #expect(work.timeLabel(at: desk.now).isEmpty)
    work = try desk.store.ask("Tests", "Proceed?", options: [.init("Yes", "Continue")])
    #expect(work.estimatedFinish == nil)
    desk.pass(120)
    let done = try desk.store.finish("Tests", line: "Ready")
    #expect(done.timeLabel(at: desk.now + 600) == "2 min")
}

@Test func timingHistoryIsLocalAndExpires() throws {
    let desk = Desk()
    for _ in 0..<4 {
        try desk.store.start("Local fixture", steps: ["Build", "Verify"])
        desk.pass(100)
        try desk.store.finish("Local fixture", line: "Ready")
    }
    let cache = try String(contentsOf: desk.folder.appending(path: ".durations"), encoding: .utf8)
    #expect(!cache.contains("Local fixture") && !cache.contains("Verify"))
    desk.pass(31 * 86400)
    let fresh = try desk.store.start("Local fixture", steps: ["Build", "Verify"])
    #expect(fresh.estimatedFinish == nil)
}

@Test func missingEstimateNeverStartsAStopwatch() throws {
    let desk = Desk()
    let work = try desk.store.start("Preview")
    #expect(work.timeLabel(at: desk.now) == "Estimating…")
    #expect(work.timeLabel(at: desk.now + 10, compact: true) == "…")
}

@Test func handoffForecastUsesOnlyConsistentSuccessfulRunsInOneDirection() throws {
    let desk = Desk()
    func request(_ provider: String = "claude") -> IsolatedRequest {
        .init(operation: "takeover", server: UUID(), session: provider + ":example", at: desk.now)
    }
    var reply = IsolatedResult(problem: "")
    reply.problem = nil
    for i in 0..<5 {
        let start = desk.now
        let operation = request()
        desk.pass(120)
        reply.finished = i != 0
        desk.store.recordHandoff(operation, result: reply, started: start)
        if i < 4 { #expect(desk.store.handoffDurations() == nil) }
    }
    let forecasts = desk.store.handoffDurations()
    let task = request().timedWork(forecasts)
    #expect(task.timeLabel(at: desk.now) == "~2m left")
    #expect(task.timeLabel(at: desk.now + 60) == "~1m left")
    #expect(request("codex").timedWork(forecasts).estimatedFinish == nil)
    #expect(IsolatedRequest.statusLine("Waiting for Codex · Step 1 · 30s") == "Waiting for Codex · Step 1")
    #expect(IsolatedRequest.statusLine("Applying changes · 1 of 2") == "Applying changes · 1 of 2")
    let card = try #require(Card([task], now: desk.now))
    #expect(card.estimatedFinish == desk.now + 120)
    #expect(card == Card([task], now: desk.now + 30))
    let expired = try #require(Card([task], now: desk.now + 120))
    #expect(expired.estimatedFinish == nil && expired.estimating == true)
    let seal = Seal()
    let box = try seal.close(card)
    #expect(try seal.open(Card.self, from: box) == card)
    desk.pass(2_592_001)
    #expect(desk.store.handoffDurations() == nil)
}

@Test func timingTracksDeliveredResultsAnswersAndRecovery() async throws {
    let d = Desk()
    let c = d.command()
    _ = await c.run(["start","Sample"])
    d.pass(9)
    _ = await c.run(["update","Sample","Built"])
    #expect(await c.run(["timings"]).output.contains("No samples"))
    d.pass(3)
    #expect(await c.run(["visible","Sample"]).status == 0)
    d.pass(3)
    _ = await c.run(["visible","Sample"])
    let q = try d.store.ask("Sample", "Choose", options: [.init("Yes", "Proceed")])
    d.pass(5)
    _ = await c.run(["update","Sample","Waiting"])
    d.pass(2)
    let id = try #require(q.question?.id)
    _ = try d.store.answer("Sample", question: id, with: "Yes")
    _ = try d.store.answer("Sample", question: id, with: "Yes")
    _ = await c.run(["stuck","Sample","Offline"])
    d.pass(29)
    _ = await c.run(["update","Sample","Back"])
    _ = await c.run(["done","Sample","Ready"])
    let report = await c.run(["timings"]).output
    for value in [12,7,29] { #expect(report.contains("\(value) sec · 1 sample")) }
    d.pass(8 * 86400)
    #expect(await c.run(["timings"]).output.contains("No samples"))
}

@Test func aMissingSessionIsNotARecovery() throws {
    let d = Desk()
    var paused = try d.store.start("Sample", steps: [], agent: nil, line: "")
    paused.isYourTurn = true
    paused.pauseReason = "usage"
    try d.store.rememberPauses([paused])
    try d.store.rememberPauses([])
    try d.store.rememberPauses([paused])
    d.pass(13)
    var active = paused
    active.isYourTurn = nil
    active.updated = d.now
    try d.store.rememberPauses([], observed: [active])
    try d.store.rememberPauses([], observed: [active])
    let rows = try d.store.taskTimings().rows
    #expect(rows.last?.value == "13 sec · 1 sample")
}

@Test func askingForHelpDoesNotEndAnInterruptionOrPublishLocalTimes() throws {
    let d = Desk()
    try d.store.start("Sample")
    try d.store.visible("Sample")
    try d.store.finish("Sample", line: "Offline", stuck: true)
    let work = try d.store.find("Sample")
    let desk = UnderwayCore.Desk(key: "", work: [work], isHidden: false)
    let wire = String(decoding: try JSONEncoder().encode(desk), as: UTF8.self)
    #expect(!wire.contains("blockedSince"))
    #expect(!wire.contains("firstVisible"))
    d.pass(14)
    let q = try d.store.ask("Sample", "Retry?", options: [.init("Yes", "Retry")])
    #expect(try d.store.taskTimings().rows.last?.count == 0)
    d.pass(12)
    let id = try #require(q.question?.id)
    _ = try d.store.answer("Sample", question: id, with: "Yes")
    #expect(try d.store.taskTimings().rows.last?.median == 26)
}

@Test func screenshotsAreSnapshotsAndStayWithOneRun() async throws {
    let d = Desk()
    let c = d.command()
    try d.store.start("Demo")
    let image = d.folder.appending(path: "private-name.png")
    let data = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
    try data.write(to: image)
    let args = ["result","Demo","--picture",image.path,"--caption","After"]
    d.pass(12)
    #expect(await c.run(args).status == 0)
    d.pass(4)
    #expect(await c.run(args).status == 0)
    let attached = try d.store.find("Demo")
    #expect(attached.gallery.count == 1)
    let file = d.store.imageFile(try #require(attached.gallery.first))
    try Data("invalid".utf8).write(to: image)
    #expect(await c.run(args).status != 0)
    try FileManager.default.removeItem(at: image)
    #expect(await c.run(args).status != 0)
    #expect(try Data(contentsOf: file).count > 0)
    try d.store.finish("Demo", line: "Ready")
    let work = try d.store.find("Demo")
    let json = String(decoding: try JSONEncoder().encode(work), as: UTF8.self)
    #expect(!json.contains("private-name"))
    #expect(json.contains("After"))
    #expect(try d.store.taskTimings().rows.first?.value == "12 sec · 1 sample")
    try d.store.start("Demo")
    #expect(!FileManager.default.fileExists(atPath: file.path))
    let next = try d.store.find("Demo")
    #expect(!String(decoding: try JSONEncoder().encode(next), as: UTF8.self).contains("After"))
}

@Test(arguments: [true, false])
func hiddenReportsLoseExpiredScreenshots(retired: Bool) throws {
    let d = Desk()
    let row = try d.store.start("Demo", session: "one")
    let image = d.folder.appending(path: "preview.png")
    let data = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
    try data.write(to: image)
    var other = d.store
    other.reportingSession = "two"
    #expect(throws: Store.Problem.self) { try other.attach(row.title, picture: image, caption: nil) }
    if !retired { try d.store.finish(row.title, line: "Paused", stuck: true) }
    try d.store.attach(row.title, picture: image, caption: "Details")
    let attached = try d.store.find(row.title)
    let file = d.store.imageFile(try #require(attached.gallery.first))
    if retired { try d.store.retire(attached) }
    d.pass(86399)
    try d.store.pruneCompleted()
    #expect(FileManager.default.fileExists(atPath: file.path))
    d.pass(1)
    try d.store.pruneCompleted()
    #expect(try d.store.find(row.title).gallery.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: file.path))
}

@MainActor @Test func simulatorBelongsToOneActiveTaskAndDoesNotAnnounce() throws {
    let d = Desk()
    let session = "codex:" + UUID().uuidString
    let row = try d.store.start("Layout", session: session)
    try d.store.start("Other", session: session)
    let ledger = d.folder.appending(path: ".assignments")
    let board = Board(store: d.store, simulatorFile: ledger, tell: { _ in Issue.record("Unexpected alert") })
    board.reload()
    let card = Card(board.work, now: d.now)
    let entry: [String: Any] = ["owner": SimulatorAssignment.owner(session), "host": "air",
        "underway": row.id, "runtime": "iOS-27.3@24C64", "device": "iPhone 18 Pro",
        "udid": UUID().uuidString, "attached": d.now.timeIntervalSince1970]
    try JSONSerialization.data(withJSONObject: ["token": entry]).write(to: ledger)
    board.reload()
    #expect(board.work.first { $0.id == row.id }?.simulator == "Air · iPhone 18 Pro · iOS 27.3")
    #expect(board.work.first { $0.id == "other" }?.simulator == nil)
    #expect(Card(board.work, now: d.now) == card)
    #expect(try d.store.find("Layout").simulator == nil)
    let sent = try JSONEncoder().encode(board.work)
    #expect(!String(decoding: sent, as: UTF8.self).contains(SimulatorAssignment.owner(session)))
    try Data("{}".utf8).write(to: ledger)
    board.reload()
    #expect(board.work.allSatisfy { $0.simulator == nil })
    try JSONSerialization.data(withJSONObject: ["token": entry]).write(to: ledger)
    d.pass(5)
    try d.store.start("Layout", session: session)
    board.reload()
    #expect(board.work.allSatisfy { $0.simulator == nil })
}
