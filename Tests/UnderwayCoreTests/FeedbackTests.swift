import Foundation
import Testing
@testable import UnderwayCore

@Test @MainActor func feedbackSurvivesRestartAndDeduplicates() async throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appending(path: "queue")
    let packet = Feedback(task: "sample", session: "codex:" + UUID().uuidString, shot: UUID(),
                          mark: nil, note: "Look here", audio: nil)
    let queue = FeedbackBox()
    queue.open(url)
    #expect(queue.accept(packet))
    let restored = FeedbackBox()
    restored.open(url)
    var sends = 0
    restored.deliver = { _ in sends += 1; return .queued }
    await restored.flush()
    #expect(restored.accept(packet))
    await restored.flush()
    #expect(sends == 1)
    #expect(restored.receipts[packet.id.uuidString] == "queued")
}

@Test func feedbackBounds() {
    #expect(!FeedbackMark(x: 0, y: 0, width: 1.1, height: 0.1).valid)
    #expect(FeedbackMark(x: 1, y: 0, width: 0, height: 0).valid)
    #expect(!Feedback(task: "task", session: "claude:bad", shot: UUID(), mark: nil, note: "Hello", audio: nil).valid)
}
