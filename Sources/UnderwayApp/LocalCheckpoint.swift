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
    private var grants: [UUID: (String, Int, Date)] = [:]
    private var cancelled: [UUID: Date] = [:]
    private(set) var running: (request: IsolatedRequest, path: String)?
    private var edits: [UUID: (session: String, offer: UUID, edit: ReviewedEdit, expires: Date)] = [:]
    private var tickets: [UUID: (session: String, offer: UUID, scope: String, count: Int, expires: Date)] = [:]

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
        guard expiry > now, offers[request.session] == request.offer,
              let directory = directories[request.session], directory.hasPrefix("/"),
              mapping[request.session]?.hasPrefix(directory + "\0") == true else {
            answer(request, nil)
            return
        }
        guard !busy else {
            answer(request, nil)
            return
        }
        offers[request.session] = UUID()
        busy = true
        defer { busy = false }
        let result = try? await coordinator.prepare(request.session, directory)
        answer(request, result)
    }
}

struct IsolatedHelper: Sendable {
    let run: @Sendable (IsolatedRequest, String) async throws -> IsolatedResult
    static let executable = URL(filePath: "/Applications/Little Herd.app/Contents/Resources/Placement/herd-isolated")
    static var supportsContinuity: Bool {
        guard FileManager.default.isExecutableFile(atPath: executable.path),
              let version = Bundle(path: "/Applications/Little Herd.app")?.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        else { return false }
        return (Int(version) ?? 0) >= 120
    }
    static let installed = IsolatedHelper { request, path in
        try await Task.detached(priority: .utility) {
            let process = Process(), output = Pipe(), input = Pipe()
            process.executableURL = executable
            process.currentDirectoryURL = URL(filePath: path, directoryHint: .isDirectory)
            process.environment = ["HOME": URL.homeDirectory.path, "PATH": "/usr/bin:/bin"]
            process.standardInput = input
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            let payload = try JSONEncoder().encode(request)
            try process.run()
            defer { if process.isRunning { process.terminate() } }
            let timeout = Task {
                try await Task.sleep(for: .seconds(request.action == "takeover" ? 700 : 115))
                if process.isRunning { process.terminate() }
            }
            defer { timeout.cancel() }
            try input.fileHandleForWriting.write(contentsOf: payload)
            try input.fileHandleForWriting.close()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0, data.count <= 256 * 1024 else { throw CocoaError(.fileReadUnknown) }
            return try JSONDecoder().decode(IsolatedResult.self, from: data)
        }.value
    }
}

extension CheckpointRequests {
    func isolated(_ letter: Letter, directories: [String: String],
                  helper: IsolatedHelper = .installed) async -> IsolatedReply? {
        let now = clock()
        handled = handled.filter { $0.value > now }
        let previous = tickets
        tickets = tickets.filter { $0.value.expires > now }
        edits = edits.filter { $0.value.expires > now && offers[$0.value.session] == $0.value.offer }
        guard let request = letter.read(IsolatedRequest.self), request.name == letter.name,
              request.server == server, let left = letter.left,
              (-5..<(request.action == "cancel" ? 710.0 : 45.0)).contains(now.timeIntervalSince(left)),
              (-5..<(request.action == "cancel" ? 710.0 : 45.0)).contains(now.timeIntervalSince1970 - request.issued),
              handled[request.id] == nil else { return nil }
        handled[request.id] = now + 90
        grants = grants.filter { $0.value.2 > now }
        cancelled = cancelled.filter { $0.value > now }
        if request.action == "cancel", let id = request.ticket {
            cancelled[id] = now + 90
            if let running, running.request.id == id, running.request.session == request.session,
               running.request.offer == request.offer {
                let stop = IsolatedRequest(controlFor: running.request, cancel: true, at: now)
                _ = try? await helper.run(stop, running.path)
            }
            return nil
        }
        func refused(_ text: String) -> IsolatedReply { IsolatedReply(request, .init(problem: text)) }
        if ["conversations", "open", "recover", "respond"].contains(request.action) {
            guard !busy, !request.includeFile, request.indices.isEmpty, request.stopped == nil,
                  request.action == "conversations" || request.ticket != nil,
                  request.action != "respond" || (1...1800).contains(request.note?.utf8.count ?? 0)
            else { return refused("Another request is running or the conversation changed.") }
            busy = true
            defer { busy = false }
            do {
                let result = try await helper.run(request, URL.homeDirectory.path)
                return IsolatedReply(request, result)
            } catch { return refused("The Mac could not verify the conversation. Reopen it before sending again.") }
        }
        let key = request.session
        guard expiry > now, offers[key] == request.offer, let path = directories[key],
              path.hasPrefix("/"), mapping[key]?.hasPrefix(path + "\0") == true else {
            return refused("The Mac or task changed. Review again.")
        }
        guard !busy else { return refused("Another handoff is in progress.") }
        if request.action != "apply" && request.action != "takeover" && (request.stopped != nil || request.editDigest != nil) { return nil }
        switch request.action {
        case "keep", "wait":
            guard request.scope != nil else { return nil }
        case "preview":
            guard request.ticket == nil, request.indices.isEmpty, request.scope == nil else { return nil }
        case "takeover":
            if let id = request.ticket, let earlier = previous[id], earlier.expires <= now,
               earlier.session == key, earlier.offer == request.offer {
                return refused("The five-minute review expired. Review the task again.")
            }
            guard cancelled[request.id] == nil, request.taskMode == true, request.stopped == true,
                  request.includeFile, request.fileKey == nil, let id = request.ticket,
                  let grant = tickets[id], grant.session == key, grant.offer == request.offer,
                  grant.scope == request.scope, let access = grants[id], access.0 == request.editDigest,
                  let excluded = request.excluded, excluded.count < access.1,
                  excluded == Array(Set(excluded)).sorted(), excluded.allSatisfy({ 0..<access.1 ~= $0 }),
                  !request.indices.isEmpty, request.indices == Array(Set(request.indices)).sorted(),
                  request.indices.allSatisfy({ 0..<grant.count ~= $0 }) else {
                return refused("Task authorization expired, stopped or changed. Review again.")
            }
            grants[id] = nil
            tickets = tickets.filter { $0.value.session != key }
            edits = edits.filter { $0.value.session != key }
            offers[key] = UUID()
            running = (request, path)
        case "continue":
            guard request.taskMode == nil, let id = request.ticket, grants[id] == nil, let grant = tickets[id], grant.session == key,
                  grant.offer == request.offer, grant.scope == request.scope,
                  !request.indices.isEmpty, request.indices == Array(Set(request.indices)).sorted(),
                  request.indices.allSatisfy({ 0..<(grant.count) ~= $0 }) else {
                return refused("This preview expired. Review again.")
            }
            tickets = tickets.filter { $0.value.session != key }
            edits = edits.filter { $0.value.session != key }
        case "apply":
            guard request.stopped == true, request.includeFile, request.indices.isEmpty,
                  let id = request.ticket, let grant = edits[id], grant.session == key,
                  grant.offer == request.offer, grant.edit.scope == request.scope,
                  grant.edit.digest == request.editDigest else {
                return refused("This change expired or no longer matches. Review current work.")
            }
            edits = edits.filter { $0.value.session != key }
            tickets = tickets.filter { $0.value.session != key }
            offers[key] = UUID()
        default: return nil
        }
        busy = true
        defer { busy = false; running = nil }
        do {
            var result = try await helper.run(request, path)
            if request.action == "preview", let scope = result.scope, let excerpts = result.excerpts {
                guard expiry > clock(), offers[key] == request.offer, !excerpts.isEmpty else {
                    return refused("The task changed. Request a fresh preview.")
                }
                let deadline = clock() + 300
                result.previewExpiresAt = deadline.timeIntervalSince1970
                tickets[request.id] = (key, request.offer, scope, excerpts.count, deadline)
                if request.taskMode == true, let token = result.taskDigest, let files = result.taskFiles {
                    grants[request.id] = (token, files.count, deadline)
                }
            }
            if request.action == "continue", request.includeFile, let edit = result.edit,
               result.answer != nil, offers[key] == request.offer, expiry > clock() {
                edits[request.id] = (key, request.offer, edit, clock() + 300)
            }
            return IsolatedReply(request, result)
        } catch {
            return refused("The Mac couldn’t confirm the handoff. Check Little Herd before retrying.")
        }
    }
}
