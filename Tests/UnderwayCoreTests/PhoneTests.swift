import Foundation
import Testing
@testable import UnderwayApp
@testable import UnderwayCore

private func work(_ title: String, _ state: Work.State = .working, line: String = "", at time: Date) -> Work {
    Work(id: Store.slug(title), title: title, agent: nil, steps: ["One", "Two"], step: 0, line: line, state: state,
         question: state == .needsYou ? .init(id: "q", text: "Which?", why: nil, options: [.init("A", "go"), .init("B", "stay")], recommended: "A") : nil,
         started: time, updated: time)
}
private let start = Date(timeIntervalSince1970: 1_000_000)
private func paired() -> PhoneCard { var phone = PhoneCard(); phone.startToken = "s"; return phone }

@Test func onlyTheOtherSideWithTheKeyCanRead() throws {
    let seal = Seal(), card = try #require(Card([work("Secret plan", at: start)], now: start))
    let box = try seal.close(card)
    #expect(try #require(Seal(text: seal.text)).open(Card.self, from: box) == card)
    #expect(throws: (any Error).self) { try Seal().open(Card.self, from: box) }
}

@Test func theBiggestCardFitsWhatAppleAllows() throws {
    let long = String(repeating: "é🙂", count: 400)
    var one = work(long, .needsYou, at: start)
    one.steps = Array(repeating: long, count: 30)
    one.question = .init(id: UUID().uuidString, text: long, why: long, options: (0..<3).map { .init("\($0)" + String(repeating: "🙂", count: 58), long) }, recommended: nil)
    let box = try Seal().close(try #require(Card([one], now: start)))
    #expect(box.base64EncodedString().utf8.count < 3700)
}

@Test func aCardStartsOnceAndOrdinaryNewsIsPaced() {
    var phone = paired()
    guard case .start = phone.next([work("A", at: start)], now: start) else { Issue.record("no start"); return }
    // Until the phone says where to send changes, there is nothing to send, and never a second card.
    #expect(phone.next([work("A", line: "x", at: start)], now: start + 60) == nil)
    phone.cardToken = "c"
    #expect(phone.next([work("A", line: "x", at: start)], now: start + 61) != nil)
    #expect(phone.next([work("A", line: "y", at: start)], now: start + 62) == nil)
    guard case .update(let asked, soon: true) = phone.next([work("A", .needsYou, at: start)], now: start + 63) else { Issue.record("a question waited"); return }
    #expect(asked.options == ["A", "B"] && asked.recommended == "A")
    #expect(phone.next([work("A", .needsYou, at: start)], now: start + 90) == nil)
}

@Test func itLeavesAfterTheWorkDoes() {
    var phone = paired()
    _ = phone.next([work("A", at: start)], now: start); phone.cardToken = "c"
    let done = [work("A", .done, at: start)]
    guard case .update = phone.next(done, now: start + 10) else { Issue.record("no finish"); return }
    #expect(phone.next(done, now: start + 600) == nil)
    #expect(phone.next(done, now: start + 911) == .end)
    phone.forget()
    // Finished work alone doesn't bring it back.
    #expect(phone.next(done, now: start + 1000) == nil)
}

@Test func swipedAwayItStaysAwayUntilTomorrow() throws {
    var calendar = Calendar(identifier: .gregorian); calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
    var phone = paired()
    _ = phone.next([work("A", at: start)], now: start); phone.cardToken = "c"
    phone.hide(true, now: start, calendar: calendar)
    let tomorrow = try #require(phone.hiddenUntil)
    #expect(calendar.component(.hour, from: tomorrow) == 4 && phone.cardToken == nil)
    #expect(phone.next([work("A", .needsYou, at: start)], now: start + 60) == nil)
    #expect(phone.next([work("A", at: tomorrow)], now: tomorrow) != nil)
    var back = PhoneCard(); back.startToken = "s"; back.hide(true, now: start, calendar: calendar); back.hide(false, now: start + 60)
    #expect(back.next([work("A", at: start)], now: start + 61) != nil)
}

@Test func theMacLooksOftenWhileThePersonMayBeWaiting() {
    var phone = paired()
    #expect(phone.patience(isAsking: false, now: start) == 300)
    #expect(phone.patience(isAsking: true, now: start) < 15)
    phone.hide(true, now: start)
    #expect(phone.patience(isAsking: false, now: start + 1) < 15)
    phone.hide(false, now: start + 2)
    #expect(phone.patience(isAsking: false, now: start + 3) == 300)
}

@Test func onlyThePersonTakingItAwayHidesIt() {
    var phone = paired()
    _ = phone.next([work("A", at: start)], now: start); phone.cardToken = "c"
    phone.vanished("an older card", now: start)
    #expect(!phone.isHidden(at: start + 1))
    // The Mac ended it, so it leaving the screen says nothing about the person.
    #expect(phone.next([work("A", .done, at: start)], now: start + 1) != nil)
    #expect(phone.next([work("A", .done, at: start)], now: start + 2000) == .end)
    phone.vanished("c", now: start + 2000)
    #expect(!phone.isHidden(at: start + 2001))

    phone = paired()
    _ = phone.next([work("A", at: start)], now: start); phone.cardToken = "c"
    phone.vanished("c", now: start)
    #expect(phone.isHidden(at: start + 1))
}

@Test func aFinishIsShownBrieflyThenTheWorkStillRunning() {
    let done = work("Done", .done, at: start), busy = work("Busy", at: start)
    var phone = paired()
    guard case .start(let first) = phone.next([done, busy], now: start + 10) else { Issue.record("running work didn't start a card"); return }
    #expect(first.title == "Done" && first.others == 1)
    phone.cardToken = "c"
    guard case .update(let later, _) = phone.next([done, busy], now: start + 400) else { Issue.record("the finish stayed"); return }
    #expect(later.title == "Busy" && later.others == 0)
    #expect(phone.next([done, busy], now: start + 1500) != .end)
}

@Test func aFreshlyInstalledAppGetsACardAtOnce() {
    let busy = work("Busy", at: start)
    var phone = paired()
    _ = phone.next([busy], now: start)
    phone.cardToken = "c"
    // The same app with its card still up keeps it, even when Apple hands out a new token.
    phone.meet("rotated", isTrial: false, hasCard: true)
    #expect(phone.next([busy], now: start + 60) == nil)
    phone.meet("reinstalled", isTrial: false, hasCard: false)
    guard case .start = phone.next([busy], now: start + 120) else { Issue.record("no card for the new app"); return }
    #expect(phone.startToken == "reinstalled")
}

@Test func aCardLostToAnUpdateOfTheAppIsStartedAgain() {
    let busy = work("Busy", at: start)
    var phone = paired()
    _ = phone.next([busy], now: start)
    // On its way: the phone can't have told of it yet.
    phone.meet("s", isTrial: false, hasCard: false)
    #expect(phone.next([busy], now: start + 1) == nil)
    phone.cardToken = "c"
    phone.meet("s", isTrial: false, hasCard: false)
    guard case .start = phone.next([busy], now: start + 60) else { Issue.record("no card after the update"); return }
}

/// What iOS really does: a card arrives, and the app isn't woken to say where it is.
@Test func aCardOnAChannelIsKeptUpToDateThoughThePhoneSaysNothing() throws {
    let channel = PhoneCard.Channel(id: "line", isTrial: false), busy = work("Busy", at: start)
    func started() -> PhoneCard { var phone = paired(); _ = phone.next([busy], now: start); phone.channel = channel; return phone }
    var phone = started()
    guard case .update = phone.next([work("Busy", line: "news", at: start)], now: start + 60) else { Issue.record("the card stood still"); return }
    // An older word from the phone, from before this card, doesn't bring a second one.
    phone.meet("s", isTrial: false, hasCard: false)
    #expect(phone.next([busy], now: start + 120) != .start(try #require(Card([busy], now: start + 120))))
    // Dropped by an update of the app, it is started again, and its line is closed.
    phone.cardToken = "line"
    phone.meet("s", isTrial: false, hasCard: false)
    #expect(phone.channel == nil && phone.spent == [channel])
    guard case .start = phone.next([busy], now: start + 180) else { Issue.record("no card after the update"); return }
    // Swiped away before the phone ever told of it.
    phone = started()
    phone.vanished("line", now: start)
    #expect(phone.isHidden(at: start + 1))
}

/// The phone never told of the card, lost it to an update of the app, and then said it had none.
@Test func aCardThePhoneNeverToldOfIsStartedAgainWhenItSaysItHasNone() {
    let busy = work("Busy", at: start)
    var phone = paired()
    _ = phone.next([busy], now: start)
    phone.meet("s", isTrial: false, hasCard: false, said: start + 2)
    #expect(phone.started != nil)
    phone.meet("s", isTrial: false, hasCard: false, said: start + 600)
    guard case .start = phone.next([busy], now: start + 601) else { Issue.record("still waiting for a card that is gone"); return }
}

/// With several agents busy, the card went from one to the next every few seconds.
@Test func workKeepsTheCardForAWhileUnlessSomethingShouldBeKnownAtOnce() {
    func lead(_ push: PhoneCard.Push?) -> String? { if case .update(let card, _) = push { card.title } else { nil } }
    let first = work("First", at: start), second = work("Second", at: start)
    var waiting = second, finished = second
    waiting.isYourTurn = true
    finished.state = .done
    var phone = paired()
    _ = phone.next([first, second], now: start)
    phone.cardToken = "c"
    #expect(lead(phone.next([waiting, first], now: start + 20)) != "Second")
    #expect(lead(phone.next([second, first], now: start + 90)) != "Second")
    var other = phone
    #expect(lead(other.next([finished, first], now: start + 90)) == "Second")
    #expect(lead(phone.next([second, first], now: start + 121)) == "Second")
}

/// A chatty agent used up what Apple allows a channel, and then a question would have waited.
@Test func ordinaryNewsLeavesRoomForAQuestion() {
    var phone = paired(), sent = 0
    _ = phone.next([work("A", at: start)], now: start)
    phone.channel = .init(id: "c", isTrial: false)
    for second in stride(from: 20.0, through: 3600, by: 20) {
        var busy = work("A", at: start + second)
        busy.line = "Step \(second)"
        if phone.next([busy], now: start + second) != nil { sent += 1 }
    }
    #expect((50...65).contains(sent))
    guard case .update(_, soon: true) = phone.next([work("A", .needsYou, at: start)], now: start + 3601) else { Issue.record("a question waited"); return }
    // Refused by Apple, it is soon back to ordinary news, not a quarter of an hour later.
    phone.failed(.update(Card([work("A", at: start)], now: start)!, soon: false))
    _ = phone.next([work("A", at: start + 3700)], now: start + 3700)
    var later = work("A", at: start + 3900)
    later.line = "Later"
    #expect(phone.next([later], now: start + 3900) != nil)
}

@Test func whatWasSavedBeforeChannelsIsStillRead() throws {
    let old = Data(#"{"startToken":"s","cardToken":"c","isTrial":false,"isEnding":false}"#.utf8)
    #expect(try JSONDecoder().decode(PhoneCard.self, from: old).cardToken == "c")
}

@Test func workThatDiedDoesNotHoldTheCard() {
    #expect(Card([work("A", at: start)], now: start + 8000) == nil)
    #expect(Card([work("A", .needsYou, at: start)], now: start + 80000) != nil)
}

private actor FakeMail: Mailbox {
    var waiting: [Letter] = [], left: [String: Letter] = [:], removed: [String] = []
    func drop(_ name: String, _ value: some Encodable & Sendable) throws { waiting.append(Letter(name, try JSONEncoder().encode(value))) }
    func news() -> [Letter] { defer { waiting = [] }; return waiting }
    func leave(_ letter: Letter) { left[letter.name] = letter }
    func remove(_ names: [String]) { removed += names }
}

@MainActor @Test func anAnswerFromThePhoneCountsOnceAndOnlyIfItWasOffered() async throws {
    let home = FileManager.default.temporaryDirectory.appending(path: "underway-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: home) }
    let store = Store(folder: home.appending(path: "work", directoryHint: .isDirectory)), mail = FakeMail()
    _ = try store.start("A")
    let question = try #require(store.ask("A", "Which?", options: [.init("Go", "it goes"), .init("Stay", "it stays")]).question?.id)
    let board = Board(store: store, tell: { _ in })
    board.reload()
    // No push keys, so nothing can be sent.
    let link = PhoneLink(.init(team: "T", topic: "t"), board: board, store: store, mail: mail)
    let saved = home.appending(path: "phone.json").path
    #expect(try FileManager.default.attributesOfItem(atPath: saved)[.posixPermissions] as? Int == 0o600)

    try await mail.drop(Letter.answer("1"), Answer(work: "A", question: question, option: "Delete everything"))
    try await mail.drop(Letter.answer("2"), Answer(work: "A", question: "another", option: "Go"))
    await link.look()
    #expect(try store.find("A").state == .needsYou)
    #expect(await mail.left[Letter.desk]?.read(Desk.self)?.work.first?.question?.id == question)

    try await mail.drop(Letter.answer(question), Answer(work: "A", question: question, option: "Stay"))
    try await mail.drop(Letter.answer(question), Answer(work: "A", question: question, option: "Go"))
    await link.look()
    #expect(try store.find("A").question?.answer == "Stay")
    #expect(await mail.removed.contains(Letter.answer(question)))
    #expect(await mail.left[Letter.desk]?.read(Desk.self)?.work.first?.state == .working)

    var handset = Handset(); (handset.isHidden, handset.chosen) = (true, Date())
    try await mail.drop(Letter.handset, handset)
    await link.look()
    #expect(await mail.left[Letter.desk]?.read(Desk.self)?.isHidden == true)
}

/// It took the old card's address for the new one's, and Apple's word that the old one was gone for the person's.
@MainActor @Test func aRestartedMacStillKnowsWhichCardItTookDown() async throws {
    struct Saved: Codable { var seal: String; var phone: PhoneCard; var ended: String? }
    let home = FileManager.default.temporaryDirectory.appending(path: "underway-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: home) }
    let store = Store(folder: home.appending(path: "work", directoryHint: .isDirectory)), mail = FakeMail(), file = home.appending(path: "phone.json")
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    var phone = paired(); _ = phone.next([work("A", at: start)], now: start)
    try JSONEncoder().encode(Saved(seal: Seal().text, phone: phone, ended: "old")).write(to: file)
    let link = PhoneLink(.init(team: "T", topic: "t"), board: Board(store: store, tell: { _ in }), store: store, mail: mail)
    var handset = Handset(); (handset.startToken, handset.cardToken) = ("s", "old")
    try await mail.drop(Letter.handset, handset)
    await link.look()
    #expect(try JSONDecoder().decode(Saved.self, from: Data(contentsOf: file)).phone.cardToken == nil)
}

/// Slow with the first letter, so a second sent beside it would overtake it.
private actor SlowMail: Mailbox {
    var last: Handset?, fails = 0, count = 0
    init(fails: Int = 0) { self.fails = fails }
    func news() -> [Letter] { [] }
    func remove(_ names: [String]) {}
    func leave(_ letter: Letter) async throws {
        count += 1
        if count == 1 { try await Task.sleep(for: .milliseconds(80)) }
        if fails > 0 { fails -= 1; throw CocoaError(.fileWriteUnknown) }
        last = letter.read(Handset.self)
    }
}

@Test func theNewestWordFromThePhoneWins() async throws {
    let mail = SlowMail(), outbox = Outbox(mail, waits: [0])
    var old = Handset(); old.startToken = "s"; old.cardToken = "gone"
    var new = old; new.cardToken = nil
    async let first = outbox.leave(old)
    while await mail.count == 0 { await Task.yield() }
    let second = await outbox.leave(new)
    #expect(await first && second)
    #expect(await mail.last == new)
    #expect(await outbox.leave(new))
    #expect(await mail.count == 2)
}

@Test func aFailedWordFromThePhoneIsTriedAgain() async {
    let mail = SlowMail(fails: 1), outbox = Outbox(mail, waits: [0])
    var handset = Handset(); handset.startToken = "s"
    #expect(await !outbox.leave(handset))
    #expect(await outbox.leave(handset))
    #expect(await mail.last == handset)
}

@MainActor @Test func aFailedDismissalRetriesWithoutHoldingUpOthers() async throws {
    let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    let store = Store(folder: home.appending(path: "work"), now: { start })
    let mail = FakeMail()
    let board = Board(store: store, tell: { _ in })
    let link = PhoneLink(.init(team: "T", topic: "t"), board: board, store: store, mail: mail)
    for name in ["a", "b"] {
        try store.start(name)
        try store.finish(name, line: "Blocked", stuck: true)
        try await mail.drop("dismiss-" + name, try #require(store.find(name).block))
    }
    let file = store.folder.appending(path: "a.json")
    let original = try Data(contentsOf: file)
    try Data("incomplete".utf8).write(to: file)
    await link.look()
    #expect(await mail.removed == ["dismiss-b"])
    try original.write(to: file)
    await link.look()
    #expect(await mail.removed == ["dismiss-b", "dismiss-a"])
    #expect(store.all().isEmpty)
}

@Test func dismissingTheLeadReplacesOrEndsItsCardImmediately() {
    var phone = paired()
    let one = work("First", at: start), two = work("Second", at: start)
    _ = phone.next([one, two], now: start)
    phone.cardToken = "test"
    guard case .update(let card, _) = phone.next([two], now: start + 1, inboxChanged: true) else {
        Issue.record("Dismissed lead remained"); return
    }
    #expect(card.id == two.id)
    guard case .end = phone.next([], now: start + 2, inboxChanged: true) else {
        Issue.record("Empty card remained"); return
    }
}

@MainActor @Test func phoneDismissAndRestoreRoundTripThroughTheMac() async throws {
    let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    let store = Store(folder: home.appending(path: "work"), now: {
        Date(timeIntervalSinceReferenceDate: 820000000.0000001)
    })
    let row = try store.start("Check")
    let mail = FakeMail(), board = Board(store: store, tell: { _ in })
    board.reload()
    let link = PhoneLink(.init(team: "T", topic: "t"), board: board, store: store, mail: mail)
    let change = try #require(Dismissal(row, at: Date()))
    try await mail.drop("inbox-test", change)
    await link.look()
    let hidden = try #require(await mail.left[Letter.desk]?.read(Desk.self))
    #expect(hidden.work.isEmpty)
    #expect(hidden.inbox?.recent(at: Date()) == [change])
    #expect(await mail.removed == ["inbox-test"])
    try store.update("Check", line: "Still going")
    board.reload()
    #expect(board.work.isEmpty)
    try await mail.drop("inbox-restore", change.undo)
    await link.look()
    let back = try #require(await mail.left[Letter.desk]?.read(Desk.self))
    #expect(back.work.map(\.line) == ["Still going"])
    #expect(back.inbox?.recent(at: Date()) == [])
    #expect(back.inbox?.acknowledges(change.undo) == true)
}

@Test func completedWorkGetsOutOfTheWayAfterTwoMinutes() throws {
    let done = work("Done", .done, at: start)
    let busy = work("Busy", at: start)
    #expect(Card([done, busy], now: start + 119)?.title == "Done")
    #expect(Card([done, busy], now: start + 120)?.title == "Busy")
    #expect(done.isVisible(at: start + 86399))
    #expect(!done.isVisible(at: start + 86400))
    #expect(work("Question", .needsYou, at: start).isVisible(at: start + 86400))
}

@Test func aBatchOnlyHidesTheExactSuccesses() throws {
    var one = work("One", .done, at: start)
    var two = work("Two", .done, at: start + 1)
    var busy = work("Still busy", at: start)
    var waiting = work("Waiting", at: start)
    waiting.isYourTurn = true
    let key = "codex:" + UUID().uuidString
    one.session = key
    two.session = key
    busy.session = key
    waiting.session = key
    let keep = [busy, waiting, work("Blocked", .stuck, at: start), work("Question", .needsYou, at: start)]
    let rows = [one, two] + keep
    #expect(!one.grouped(at: start + 119))
    #expect(one.grouped(at: start + 120))
    let batch = Dismissal.completions(rows, at: start + 200)
    #expect(batch.count == 2)
    let decoded = try #require(Letter.batch(batch).batch)
    var inbox = Inbox()
    for change in decoded { inbox.apply(change) }
    #expect(inbox.visible(rows, prompts: [:]) == keep)
    one.updated = start + 300
    two.state = .working
    #expect(inbox.visible([one, two], prompts: [:]) == [one, two])
    for change in decoded { inbox.apply(change.undo); inbox.apply(change) }
    #expect(inbox.visible(rows, prompts: [:]) == rows)
}

@MainActor @Test func phoneGroupDismissAndUndoReachTheMacTogether() async throws {
    let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    let now = Date()
    let store = Store(folder: home.appending(path: "work"), now: { now - 300 })
    for name in ["A", "B", "C"] {
        try store.start(name)
        if name != "C" { try store.finish(name, line: "Ready") }
    }
    let mail = FakeMail()
    let board = Board(store: store, tell: { _ in })
    board.reload()
    let link = PhoneLink(.init(team: "T", topic: "t"), board: board, store: store, mail: mail)
    let batch = Dismissal.completions(board.work, at: now)
    try await mail.drop(Letter.batch(batch).name, batch)
    await link.look()
    let desk = try #require(await mail.left[Letter.desk]?.read(Desk.self))
    #expect(desk.supportsGroups == true)
    #expect(desk.work.map(\.title) == ["C"])
    #expect(board.recent.count == 2)
    try await mail.drop(Letter.batch(batch).name, batch.map(\.undo))
    await link.look()
    #expect(board.recent.isEmpty)
    #expect(board.work.count == 3)
    #expect(await mail.left[Letter.desk]?.read(Desk.self)?.work.count == 3)
}

@Test func olderAppsCannotTreatACompletionAsAThreadMute() throws {
    struct Legacy: Decodable {
        let task: String
        let session: String?
    }
    var row = work("Build", .done, at: start)
    row.session = "codex:" + UUID().uuidString
    let change = try #require(Dismissal(row, at: start + 86000))
    let old = try JSONDecoder().decode(Legacy.self, from: JSONEncoder().encode(change))
    #expect(old.session == nil && old.task != row.id)
    var inbox = Inbox()
    inbox.apply(change)
    #expect(inbox.recent(at: start + 86399) == [change])
    #expect(inbox.recent(at: start + 86400).isEmpty)
}

@Test func pruningOldSuccessesPreservesReplacementsAndProblems() throws {
    let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    let old = Store(folder: home, now: { start })
    let current = Store(folder: home, now: { start + 86400 })
    for name in ["Expired", "Reused", "Problem"] {
        try old.start(name)
        try old.finish(name, line: "Report", stuck: name == "Problem")
    }
    let prior = try old.find("Reused")
    #expect(current.all().isEmpty)
    #expect(try current.find("Expired").state == .done)
    try current.start("Reused")
    try current.clear(seen: [prior])
    try current.pruneCompleted()
    #expect(throws: Store.Problem.self) { try current.find("Expired") }
    #expect(try current.find("Reused").state == .working)
    #expect(try current.find("Problem").state == .stuck)
}

@Test func permissionChangesDoNotWaitBehindOtherWatcherRequests() {
    var phone = paired()
    var row = work("Build", .needsYou, line: "Has a question for you", at: start)
    row.question = nil
    row.session = "codex:" + UUID().uuidString
    _ = phone.next([row], now: start)
    phone.cardToken = "c"
    row.line = "Needs permission in Codex"
    guard case .update(_, soon: true) = phone.next([row], now: start + 1) else {
        Issue.record("Approval waited behind an ordinary question")
        return
    }
    row.line = "Has a question for you"
    guard case .update(_, soon: true) = phone.next([row], now: start + 2) else {
        Issue.record("Approval badge lingered")
        return
    }
}

@Test func onlyConfirmedRequestsGetAnApprovalLabel() throws {
    var row = work("Build", .needsYou, line: "Needs permission in Codex", at: start)
    #expect(row.approvalDetail == nil)
    row.question = nil
    row.link = URL(string: "https://chatgpt.com/codex/tasks/example")
    for (line, detail) in [("Needs permission in Codex", "Review in Codex"),
                           ("Asks permission: Reading files", "Reading files"),
                           ("Has a plan for you to approve", "Review plan in Claude")] {
        row.line = line
        #expect(row.approvalDetail == detail)
        let card = try #require(Card([row], now: start))
        #expect(card.approvalDetail == detail)
        #expect(card.tap.flatMap(Card.link(from:)) == row.link)
        #expect(card.options.isEmpty)
        #expect(Dismissal(row, at: start) == nil)
    }
    row.line = "Has a question for you"
    #expect(row.approvalDetail == nil)
    row.line = "Needs permission in Codex"
    row.state = .working
    #expect(row.approvalDetail == nil)
}

@Test func theNextWatcherQuestionDoesNotWaitForRoutineNews() {
    var phone = paired()
    var first = work("First", .needsYou, line: "Has a question for you", at: start)
    first.question = nil
    var second = work("Second", .needsYou, line: "Has a question for you", at: start)
    second.question = nil
    _ = phone.next([first, second], now: start)
    phone.cardToken = "c"
    guard case .update(let next, soon: true) = phone.next([second], now: start + 1) else {
        Issue.record("The previous question stayed on the card")
        return
    }
    #expect(next.title == "Second")
    #expect(phone.next([second], now: start + 2) == nil)
}

@Test func awaitingAnswerIsReservedForExplicitQuestions() throws {
    var row = work("Review", .needsYou, at: start)
    #expect(row.request == .answer)
    let card = try #require(Card([row], now: start))
    #expect(card.request == .answer)
    #expect(card.options == ["A", "B"])
    #expect(card.tap == nil)
    row.state = .working
    row.question?.answer = "A"
    #expect(row.request == nil)
    row.question = nil
    row.isYourTurn = true
    row.line = "Has a question for you"
    #expect(row.request == nil)
    #expect(Card([row], now: start)?.request == nil)
    row.state = .needsYou
    row.isYourTurn = nil
    row.link = URL(string: "https://chatgpt.com/codex/tasks/example")
    #expect(row.request == .answer)
    #expect(Dismissal(row, at: start) == nil)
    let external = try #require(Card([row], now: start))
    #expect(external.request == .answer && external.options.isEmpty)
    #expect(external.tap.flatMap(Card.link(from:)) == row.link)
    row.line = "Needs permission in Codex"
    #expect(row.request == .approval)
    row.line = "Has a plan for you to approve"
    #expect(row.request == .approval)
    row.line = "Waiting"
    #expect(row.request == nil)
}

@MainActor @Test func interruptedEditDeliverySurvivesRestartWithoutAnotherWrite() async throws {
    actor Offline: Mailbox {
        func news() -> [Letter] { [] }
        func leave(_ letter: Letter) throws { throw URLError(.notConnectedToInternet) }
        func remove(_ names: [String]) {}
    }
    let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: home) }
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    let store = Store(folder: home.appending(path: "work", directoryHint: .isDirectory))
    func link(_ mail: any Mailbox) -> PhoneLink {
        PhoneLink(.init(team: "T", topic: "t"), board: Board(store: store, tell: { _ in }), store: store, mail: mail)
    }
    let request = IsolatedRequest(server: UUID(), session: "fixture", offer: UUID(), at: start)
    let result = try JSONDecoder().decode(IsolatedResult.self, from: Data(#"{"applied":"units.py"}"#.utf8))
    let reply = IsolatedReply(request, result)
    await link(Offline()).deliverEdit(reply)
    let online = FakeMail()
    await link(online).look()
    let received = await online.left[reply.name]?.read(IsolatedReply.self)
    #expect(received?.result.applied == "units.py")
    let again = FakeMail()
    await link(again).look()
    #expect(await again.left[reply.name] == nil)
}

@Test func aShortHandoffCanTakeAndReturnTheLiveActivity() throws {
    var phone = paired()
    let original = work("Build", at: start)
    _ = phone.next([original], now: start)
    phone.cardToken = "c"
    let request = IsolatedRequest(operation: "takeover", server: UUID(), session: "claude:test", at: start)
    let handoff = request.timedWork([try #require(request.timingGroup): 25])
    let showing = phone.next([handoff, original], now: start + 5)
    guard case .update(let card, _) = showing else { Issue.record("Handoff was delayed"); return }
    #expect(card.estimatedFinish == start + 25)
    #expect(phone.next([handoff, original], now: start + 6) == nil)
    guard case .update(let next, _) = phone.next([original], now: start + 20)
    else { Issue.record("Handoff was left on screen"); return }
    #expect(next.id == original.id)
}

@MainActor @Test func handoffOffersAreCheckedBeforeARequestCanExpireWithoutAPush() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = Store(folder: root.appending(path: "work"))
    let board = Board(store: store, tell: { _ in })
    let link = PhoneLink(.init(team: "T", topic: "test"), board: board, store: store, mail: FakeMail())
    #expect(link.pollInterval(at: start) == 300)
    board.checkpoints.refresh(["claude:" + UUID().uuidString: "/fixture"], prompts: [:])
    #expect(link.pollInterval(at: start) < 15)
    board.checkpoints.refresh([:], prompts: [:])
    #expect(link.pollInterval(at: start) == 300)
}

@MainActor @Test func galleryRetriesAndCleansUpWithoutChangingTheCard() async throws {
    actor Mail: Mailbox {
        var ids = Set<String>()
        var attempts = 0
        func news() -> [Letter] { [] }
        func leave(_ letter: Letter) throws {
            attempts += 1
            if attempts == 1 { throw URLError(.notConnectedToInternet) }
            if let file = letter.file, try Data(contentsOf: file) == Data([1]) { ids.insert(letter.name) }
        }
        func remove(_ names: [String]) { ids.subtract(names) }
    }
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = Store(folder: folder, now: { start })
    var row = try store.start("Preview")
    let card = Card([row], now: start)
    let shot = Work.Screenshot(id: UUID(), caption: "Not on the Lock Screen")
    row.screenshots = [shot]
    #expect(Card([row], now: start) == card)
    let file = store.imageFile(shot)
    try Data([1]).write(to: file)
    let mail = Mail()
    let delivery = GalleryDelivery()
    for _ in 0..<3 {
        delivery.sync([row], store: store, mail: mail)
        await delivery.pending?.value
    }
    #expect(await mail.attempts == 2)
    #expect(await mail.ids == [shot.key])
    let restarted = GalleryDelivery()
    restarted.observe(Letter(shot.key, file: file))
    restarted.sync([], store: store, mail: mail)
    await restarted.pending?.value
    #expect(await mail.ids.isEmpty)
}

@MainActor @Test func feedbackMailboxRetriesLocalFailureAndOnlySharesReceipt() async throws {
    let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    let store = Store(folder: home.appending(path: "work")), mail = FakeMail()
    try store.start("Demo")
    let board = Board(store: store, tell: { _ in })
    let link = PhoneLink(.init(team: "T", topic: "t"), board: board, store: store, mail: mail)
    let blocker = home.appending(path: "outbox")
    try Data().write(to: blocker)
    board.feedback.open(blocker.appending(path: "queue"))
    let packet = Feedback(task: "demo", session: "codex:" + UUID().uuidString, shot: UUID(),
                          mark: nil, note: "Private note", audio: Data(repeating: 1, count: 380000))
    var calls = 0
    board.feedback.deliver = { item in
        calls += 1
        #expect(item.audio == packet.audio)
        return .queued
    }
    try await mail.drop(packet.name, packet)
    await link.look()
    #expect(await mail.removed.isEmpty)
    try FileManager.default.removeItem(at: blocker)
    await link.look()
    await board.feedback.flush()
    #expect(await mail.removed == [packet.name])
    try await mail.drop(packet.name, packet)
    await link.look()
    let desk = try #require(await mail.left[Letter.desk]?.read(Desk.self))
    #expect(desk.feedbackReceipts == [packet.id.uuidString: "queued"])
    #expect(try JSONEncoder().encode(desk).count < 10000)
    #expect(calls == 1)
}
