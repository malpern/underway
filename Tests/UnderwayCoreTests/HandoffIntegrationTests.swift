import Foundation
import Testing
@testable import UnderwayApp
@testable import UnderwayCore

/// Opt in on a Mac with Little Herd installed. Each helper invocation sees
/// only one synthetic HOME and a new interpreter, never the user's login.
@Test(.enabled(if: ProcessInfo.processInfo.environment["TEST_HANDOFF_PAIR"] == "1"),
      arguments: ["claude", "codex"])
@MainActor func handoffPair(_ source: String) async throws {
    let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        .appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: false,
                                            attributes: [.posixPermissions: 0o700])
    defer { try? FileManager.default.removeItem(at: base) }
    try base.lastPathComponent.write(to: base.appending(path: ".test"), atomically: true, encoding: .utf8)
    let script = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "scripts/handoff-fixture.py")
    let key = source + ":demo-" + UUID().uuidString.lowercased()
    let helper = IsolatedHelper { request, _ in
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/python3")
        process.arguments = ["-IB", script.path]
        process.currentDirectoryURL = base
        process.environment = ["TEST_SAMPLE_ID": key, "HOME": base.path, "PATH": "/usr/bin:/bin", "TMPDIR": base.path,
                               "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null"]
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        defer { if process.isRunning { process.terminate() } }
        try input.fileHandleForWriting.write(contentsOf: JSONEncoder().encode(request))
        try input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)
        return try JSONDecoder().decode(IsolatedResult.self, from: data)
    }
    let paths = [key: base.path]
    var handler = CheckpointRequests()
    handler.refresh(paths, prompts: [:])
    let server = handler.server
    func send(_ request: IsolatedRequest) async throws -> IsolatedReply? {
        var letter = try request.letter()
        letter.left = Date()
        guard let result = await handler.isolated(letter, directories: paths, helper: helper) else { return nil }
        let reply = try #require(try result.letter().read(IsolatedReply.self))
        try #require(reply.matches(request))
        return reply
    }
    var scan = IsolatedRequest(operation: "scan", server: server, session: key, at: Date())
    scan.candidates = [key]
    let result = try await helper.run(scan, base.path)
    let window = try #require(result.offers?[key])
    #expect(window.remaining == 5 && window.current(at: Date()))
    let offer = try #require(handler.offers[key])
    let preview = try await send(IsolatedRequest(server: server, session: key, offer: offer, at: Date(),
                                                includeFile: true, taskMode: true))
    let reply = try #require(preview)
    var grant = try #require(IsolatedRequest(takingOver: reply, selected: [0], excluding: [], at: Date()))
    grant.conversation = true
    grant.window = window.token
    let receipt = try await send(grant)
    let info = try #require(receipt?.result.chatRef)
    #expect(receipt?.result.finished == true && receipt?.result.changed?.count == 2)
    #expect(info.provider == (source == "claude" ? "codex" : "claude"))
    let replay = try await send(grant)
    #expect(replay == nil)
    scan = IsolatedRequest(operation: "scan", server: server, session: key, at: Date())
    scan.candidates = [key]
    let refreshed = try await helper.run(scan, base.path)
    #expect(refreshed.offers?.isEmpty == true)
    // A new coordinator has no outstanding grant or live source. It must
    // reject the old approval and list the single saved conversation.
    handler = CheckpointRequests()
    let stale = try await send(grant)
    #expect(stale == nil)
    let listed = try await send(IsolatedRequest(operation: "conversations", server: handler.server, at: Date()))
    #expect(listed?.result.conversations == [info])
    let opened = try await send(IsolatedRequest(operation: "open", server: handler.server, info: info, at: Date()))
    #expect(opened?.result.chat?.messages.last == receipt?.result.taskSummary)
    let followUp = IsolatedRequest(operation: "respond", server: handler.server, info: info,
                                   note: "How about three?", at: Date())
    let response = try await send(followUp)
    #expect(response?.result.chat?.messages.last == (source == "claude" ? "3000" : "180"))
}
