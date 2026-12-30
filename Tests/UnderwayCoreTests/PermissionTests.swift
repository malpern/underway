import Foundation
import Testing
@testable import UnderwayApp
@testable import UnderwayCore

private actor FakeModes: ModeControl {
    var mode = ThreadMode.ask
    var writes = 0
    func check(_ id: UUID, expected: ThreadMode?, set: ThreadMode?, until: Date) throws -> ThreadMode {
        if let set {
            guard expected == mode else { throw CocoaError(.userCancelled) }
            mode = set
            writes += 1
        }
        return mode
    }
}

@MainActor @Test func aChangeNeedsOneFreshOfferForTheSameThread() async throws {
    let clock = Date(timeIntervalSince1970: 1_800_000_000)
    let control = FakeModes()
    let modes = ThreadPermissions(control: control, clock: { clock })
    let session = "codex:" + UUID().uuidString
    let other = "codex:" + UUID().uuidString
    func deliver(_ request: ModeRequest, age: TimeInterval = 0) async throws {
        var letter = try request.letter()
        letter.left = clock - age
        await modes.handle(letter, local: [session,other])
    }
    try await deliver(ModeRequest(server: modes.server, session: session, date: clock))
    let reply = try #require(modes.reply)
    #expect(reply.mode == .ask)
    func full(_ key: String, server: UUID? = nil) -> ModeRequest {
        ModeRequest(server: server ?? modes.server, session: key, date: clock, change: .init(offer: reply.offer, mode: .full))
    }
    try await deliver(full(other))
    try await deliver(full(session, server: UUID()))
    try await deliver(full(session), age: 90)
    #expect(await control.writes == 0)
    let valid = full(session)
    try await deliver(valid)
    try await deliver(valid)
    try await deliver(full(session))
    #expect(await control.writes == 1)
    #expect(modes.reply?.mode == .full)
}

@Test func restrictedModesAreNotGuessed() {
    var info: [String: Any] = ["approvalPolicy": "on-request", "approvalsReviewer": "user",
                               "sandbox": ["type": "workspaceWrite", "networkAccess": false]]
    #expect(CodexControl.mode(info) == .ask)
    info["approvalsReviewer"] = "auto_review"
    #expect(CodexControl.mode(info) == .review)
    info["activePermissionProfile"] = ["id": "company"]
    #expect(CodexControl.mode(info) == nil)
    info["activePermissionProfile"] = nil
    info["sandbox"] = ["type": "readOnly"]
    #expect(CodexControl.mode(info) == nil)
}

@Test func switchingReviewerPreservesExistingWorkspaceBoundaries() {
    let forward = CodexControl.update("sample", from: .ask, to: .review)
    #expect(forward == ["threadId":"sample", "approvalsReviewer":"auto_review"])
    let reverse = CodexControl.update("sample", from: .review, to: .ask)
    #expect(reverse == ["threadId":"sample", "approvalsReviewer":"user"])
    let invalid: [String: Any] = ["approvalPolicy": "on-request", "approvalsReviewer": "user",
                                   "sandbox": ["type": "workspaceWrite", "networkAccess": false],
                                   "activePermissionProfile": ["missing": true]]
    #expect(CodexControl.mode(invalid) == nil)
}
