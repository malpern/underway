import Foundation
import UnderwayCore

/// Only a local watcher can supply the directory. Nothing in a letter is a
/// path, prompt, provider argument or piece of executable text.
struct LocalCheckpoint: Sendable {
    let prepare: @Sendable (String, String) async throws -> CheckpointSummary

    static let installed = LocalCheckpoint { session, directory in
        try await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = URL(filePath: "/Applications/Little Herd.app/Contents/Resources/Placement/herd-handoff")
            process.arguments = ["handoff", "checkpoint", session, "--registered"]
            process.environment = ["HOME": URL.homeDirectory.path, "PATH": "/usr/bin:/bin"]
            process.currentDirectoryURL = URL(filePath: directory, directoryHint: .isDirectory)
            process.standardInput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            let pipe = Pipe()
            process.standardOutput = pipe
            try process.run()
            let timeout = Task {
                try await Task.sleep(for: .seconds(30))
                if process.isRunning { process.terminate() }
            }
            defer { timeout.cancel() }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0, data.count < 4096 else { throw CocoaError(.fileReadUnknown) }
            return try JSONDecoder().decode(CheckpointSummary.self, from: data)
        }.value
    }
}

@MainActor
final class CheckpointRequests {
    let server = UUID()
    private(set) var replies: [CheckpointReply] = []
    private(set) var offers: [String: UUID] = [:]
    private var mapping: [String: String] = [:]
    private var expiry = Date.distantPast
    private var completed: [UUID: (CheckpointSummary, Date)] = [:]

    func refresh(_ directories: [String: String], prompts: [String: Date]) {
        let previous = mapping
        mapping = directories.mapValues { $0 }
        for (session, path) in directories {
            mapping[session] = path + "\0" + String(prompts[session]?.timeIntervalSince1970 ?? 0)
        }
        offers = offers.filter { mapping[$0.key] != nil && previous[$0.key] == mapping[$0.key] && expiry > clock() }
        for session in mapping.keys where offers[session] == nil { offers[session] = UUID() }
        expiry = clock() + 15
    }

    private func answer(_ request: CheckpointRequest, _ result: CheckpointSummary?) {
        replies.append(CheckpointReply(request, summary: result))
        if replies.count > 16 { replies.removeFirst() }
    }

    private var handled: [UUID: Date] = [:]
    private let coordinator: LocalCheckpoint
    private let clock: @Sendable () -> Date
    private var busy = false

    init(coordinator: LocalCheckpoint = .installed, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.coordinator = coordinator
        self.clock = clock
    }

    func handle(_ letter: Letter, directories: [String: String]) async {
        let now = clock()
        handled = handled.filter { $0.value > now }
        guard let request = letter.read(CheckpointRequest.self), request.name == letter.name,
              request.server == server, let left = letter.left,
              (-5..<45).contains(now.timeIntervalSince(left)),
              (-5..<45).contains(now.timeIntervalSince(request.date)),
              handled[request.id] == nil else { return }
        handled[request.id] = now + 90
        completed = completed.filter { $0.value.1 > now }
        guard expiry > now, offers[request.session] == request.offer,
              let directory = directories[request.session], directory.hasPrefix("/"),
              mapping[request.session]?.hasPrefix(directory + "\0") == true else {
            answer(request, nil)
            return
        }
        if let prior = completed[request.offer] {
            answer(request, prior.0)
            return
        }
        guard !busy else {
            answer(request, nil)
            return
        }
        busy = true
        defer { busy = false }
        let result = try? await coordinator.prepare(request.session, directory)
        if let result { completed[request.offer] = (result, now + 90) }
        answer(request, result)
    }
}
