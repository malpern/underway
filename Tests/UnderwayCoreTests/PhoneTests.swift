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
    let box = try seal.close(card, .card)
    #expect(try #require(Seal(text: seal.text)).open(Card.self, from: box, .card) == card)
    #expect(throws: (any Error).self) { try Seal().open(Card.self, from: box, .card) }
    #expect(throws: (any Error).self) { try seal.open(Card.self, from: box, .toMac) }
}

@Test func theBiggestCardFitsWhatAppleAllows() throws {
    let long = String(repeating: "é🙂", count: 400)
    var one = work(long, .needsYou, at: start)
    one.steps = Array(repeating: long, count: 30)
    one.question = .init(id: UUID().uuidString, text: long, why: long, options: (0..<3).map { .init("\($0)" + String(repeating: "🙂", count: 58), long) }, recommended: nil)
    let box = try Seal().close(try #require(Card([one], now: start)), .card)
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

@Test func workThatDiedDoesNotHoldTheCard() {
    #expect(Card([work("A", at: start)], now: start + 8000) == nil)
    #expect(Card([work("A", .needsYou, at: start)], now: start + 80000) != nil)
}

@MainActor @Test func onlyAPairedPhoneIsHeard() throws {
    let home = FileManager.default.temporaryDirectory.appending(path: "underway-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: home) }
    let store = Store(folder: home.appending(path: "work", directoryHint: .isDirectory))
    _ = try store.start("A")
    let asked = try store.ask("A", "Which?", options: [.init("Go", "it goes"), .init("Stay", "it stays")])
    let question = try #require(asked.question?.id)
    let setup = home.appending(path: "setup.json")
    // Any free port, and no push keys, so nothing can be sent.
    try Data(#"{"address":"https://mac.test","port":0,"team":"T","topic":"t"}"#.utf8).write(to: setup)
    let link = try #require(PhoneLink(board: Board(store: store, tell: { _ in }), store: store, environment: ["UNDERWAY_PHONE": setup.path]))
    func say(_ kind: Note.Kind, _ seal: Seal, at time: Date = Date()) throws -> Reply? {
        try link.hear(seal.close(Note(kind, time: time), .toMac)).map { try seal.open(Reply.self, from: $0, .toPhone) }
    }
    #expect(try say(.fetch, Seal()) == nil && !link.isPaired)

    let url = try #require(link.makeOffer()), code = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
    let key = try #require(code.first { $0.name == "key" }?.value)
    let phone = try #require(Seal(text: key))
    #expect(try say(.fetch, phone, at: Date() - 3600) == nil && !link.isPaired)
    #expect(try say(.fetch, phone)?.work.map(\.title) == ["A"] && link.isPaired && link.offer == nil)
    let saved = home.appending(path: "phone.json").path
    #expect(try FileManager.default.attributesOfItem(atPath: saved)[.posixPermissions] as? Int == 0o600)

    #expect(try say(.answer(work: "A", question: question, option: "Delete everything"), phone)?.accepted == false)
    #expect(try store.find("A").state == .needsYou)
    #expect(try say(.answer(work: "A", question: question, option: "Stay"), phone)?.accepted == true)
    #expect(try store.find("A").question?.answer == "Stay")
    #expect(try say(.answer(work: "A", question: question, option: "Go"), phone)?.accepted == false)
}

@Test func aRequestIsReadOnlyWhenAllOfItHasCome() {
    let request = "POST / HTTP/1.1\r\nHost: x\r\ncontent-LENGTH: 5\r\n\r\nhel"
    #expect(PhoneLink.body(of: Data(request.utf8)) == nil)
    #expect(PhoneLink.body(of: Data((request + "lo").utf8)) == Data("hello".utf8))
    #expect(PhoneLink.body(of: Data("POST / HTTP/1.1\r\nContent-Length: -4\r\n\r\nhey".utf8)) == nil)
}
