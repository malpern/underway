import Foundation
import Testing
@testable import UnderwayCore

private func work(_ session: String?, on place: String? = nil) -> Work {
    var work = Work(id: "w", title: "W", agent: nil, steps: [], step: 0, line: "", state: .working, question: nil, started: .now, updated: .now, session: session)
    work.place = place
    return work
}

@Test func theClaudeAppsNotesNameTheConversation() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "underway-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: folder) }
    let deep = folder.appending(path: "account/org", directoryHint: .isDirectory), file = deep.appending(path: "local_a1.json")
    try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
    try Data(#"{"sessionId":"local_a1","cliSessionId":"c1","bridgeSessionIds":["cse_01Old","cse_01New"],"title":"T"}"#.utf8).write(to: file)
    try Data("[]".utf8).write(to: deep.appending(path: "local_index.json"))
    let notes = Conversations(folder: folder)
    #expect(await notes.all() == ["claude:c1": Conversation(app: "local_a1", remote: "cse_01New")])
    // Continued elsewhere, the same note tells of another conversation.
    try Data(#"{"sessionId":"local_a1","cliSessionId":"c2"}"#.utf8).write(to: file)
    try FileManager.default.setAttributes([.modificationDate: Date() + 5], ofItemAtPath: file.path)
    #expect(await notes.all() == ["claude:c2": Conversation(app: "local_a1")])
}

@Test func aTaskOpensWhereItsConversationIs() {
    let known = ["claude:c1": Conversation(app: "local_a1", remote: "cse_01New")]
    #expect(work("claude:c1").door(known) == Door(url: URL(string: "claude://code/continue?session=local_a1")!, app: "Claude"))
    #expect(work("claude:c1").phoneLink(known)?.absoluteString == "https://claude.ai/code/session_01New")
    #expect(work("codex:t-1").door([:]) == Door(url: URL(string: "codex://threads/t-1")!, app: "ChatGPT"))
    #expect(work("codex:t-1", on: "Air").phoneLink([:])?.absoluteString == "https://chatgpt.com/codex/open-app?codex_thread_id=t-1")
    #expect(work("codex:t-1", on: "Air").door([:])?.app == "Little Herd")
    #expect(work("claude:unknown").door(known)?.app == "Little Herd")
    #expect(work("claude:unknown").phoneLink(known) == nil)
    #expect(work(nil).door(known) == nil)
    #expect(work("codex:t&x=1").phoneLink([:]) == nil)
}

@Test func aTapOnTheCardLeadsToTheConversationUnlessItAsks() throws {
    var one = work("codex:t-1")
    one.link = one.phoneLink([:])
    let tap = try #require(Card([one], now: .now)?.tap)
    #expect(Card.link(from: tap) == one.link)
    one.state = .needsYou
    // A permission prompt is answered in the conversation, a question of the agent's own in Underway.
    #expect(Card([one], now: .now)?.tap != nil)
    one.question = .init(id: "q", text: "Which?", why: nil, options: [.init("A", "go")], recommended: nil)
    #expect(try #require(Card([one], now: .now)).tap == nil)
    #expect(Card.link(from: URL(string: "underway://open?link=https://example.com/code/")!) == nil)
}

@Test func aClaudeTaskOnAnotherMachineOpensOnThePhone() throws {
    let answer = #"{"machines":[{"shortName":"air","isWatcher":false,"state":"live","sessions":[{"id":"claude:c9","provider":"claude","state":"active","title":"T","updatedAt":"2026-12-27T20:00:00Z","remoteID":"session_01Air"}]}]}"#
    var watch = HerdWatch()
    try watch.hear(Data(answer.utf8), now: .now)
    // Whether only Little Herd sees it, or its agent reports it too, finished or not.
    for own in [[], [work("claude:c9")], [{ var done = work("claude:c9"); done.state = .done; return done }()]] {
        #expect(Work.together(own, watch.work, now: .now).allSatisfy { $0.link?.absoluteString == "https://claude.ai/code/session_01Air" })
    }
    #expect(Work.claude("session_01/../x") == nil)
}

@Test func onlyTheRegisteredParentWithTheSameStartTimeIdentifiesClaude() {
    let id = UUID().uuidString
    let data = Data("""
    {"pid":42,"sessionId":"\(id)","procStart":"Thu Jan  1 00:00:00 1970"}
    """.utf8)
    func resolve(_ time: Double) -> String? {
        ClaudeParent.session(from: 43, parent: { ($0 - 1, Date(timeIntervalSince1970: time)) },
                             registration: { $0 == 42 ? data : nil })
    }
    #expect(resolve(0) == "claude:\(id)")
    #expect(resolve(1) == nil)
}
