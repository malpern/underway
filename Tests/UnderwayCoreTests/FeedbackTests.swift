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

@testable import UnderwayApp
import AppKit

@Test @MainActor func feedbackFollowsOnlyTheOriginalScreenshot() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    var store = Store(folder: folder)
    let owner = "claude:" + UUID().uuidString
    store.reportingSession = owner
    store.origin = "air"
    let task = try store.start("Sample", session: owner)
    let source = folder.appending(path: "sample.png")
    let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 200, pixelsHigh: 100,
        bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0))
    bitmap.bitmapData?.initialize(repeating: 0, count: bitmap.bytesPerRow * 100)
    try bitmap.representation(using: .png, properties: [:])?.write(to: source)
    try store.attach(task.id, picture: source, caption: nil)
    let shot = try #require(try store.find(task.id).gallery.first)
    let before = try Data(contentsOf: store.imageFile(shot))
    func submit(_ session: String) async -> FeedbackState {
        let packet = Feedback(task: task.id, session: session, shot: shot.id,
            mark: .init(x: 0.25, y: 0.25, width: 0.5, height: 0.5), note: "", audio: Data([1,2]))
        return await FeedbackDelivery.send(packet, store: store) { envelope in
            #expect(envelope.host == "air")
            #expect(envelope.packet.session == owner)
            let image = NSBitmapImageRep(data: envelope.image)
            #expect((image?.colorAt(x: 50, y: 50)?.redComponent ?? 0) > 0.6)
            #expect((image?.colorAt(x: 100, y: 50)?.redComponent ?? 1) < 0.1)
            return .queued
        }
    }
    #expect(await submit("claude:" + UUID().uuidString) == .stale)
    #expect(await submit(owner) == .queued)
    #expect(try Data(contentsOf: store.imageFile(shot)) == before)
    try store.start(task.title, session: owner)
    #expect(await submit(owner) == .stale)
    try store.start("Unlinked")
    try store.attach("Unlinked", picture: source, caption: nil)
    store.reportingSession = "codex:" + UUID().uuidString
    let claimed = try store.update("Unlinked", line: "Working")
    #expect(claimed.gallery.first?.origin == nil)
}

@Test @MainActor func offlineFeedbackRetriesUntilReceipt() async {
    let queue = FeedbackBox()
    let packet = Feedback(task: "sample", session: "codex:" + UUID().uuidString,
                          shot: UUID(), mark: nil, note: "Again", audio: nil)
    var count = 0
    queue.deliver = { _ in count += 1; return count == 1 ? .pending : .uploaded }
    #expect(queue.accept(packet))
    await queue.flush()
    #expect(queue.receipts.isEmpty)
    await queue.flush()
    queue.acknowledge([packet.id.uuidString: "queued"])
    await queue.flush()
    #expect(queue.status(packet.shot) == FeedbackState.queued.label)
    #expect(count == 2)
}
