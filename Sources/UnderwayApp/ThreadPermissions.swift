import Foundation
import UnderwayCore

/// A request cannot name an executable, a socket, a command, or a policy.
protocol ModeControl: Sendable {
    func check(_ id: UUID, expected: ThreadMode?, set: ThreadMode?, until: Date) async throws -> ThreadMode
}

@MainActor
final class ThreadPermissions {
    let server = UUID()
    private(set) var reply: ModeReply?
    private let control: any ModeControl
    private var handled: [UUID: Date] = [:]
    private let clock: @Sendable () -> Date

    init(control: any ModeControl, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.control = control
        self.clock = clock
    }

    func handle(_ letter: Letter, local: Set<String>) async {
        guard let request = letter.read(ModeRequest.self), letter.name == request.name,
              request.server == server, let left = letter.left else { return }
        let now = clock()
        handled = handled.filter { $0.value > now }
        guard handled[request.id] == nil, (-5..<45).contains(now.timeIntervalSince(left)),
              (-5..<45).contains(now.timeIntervalSince(request.date)) else { return }
        handled[request.id] = now + 60
        let old = reply
        var expected: ThreadMode?
        if let change = request.change {
            guard let old, change.offer == old.offer, old.session == request.session,
                  old.expires > now, let prior = old.mode, change.mode != prior else { return }
            expected = prior
        }
        reply = nil
        var result: ThreadMode?
        if local.contains(request.session), request.session.hasPrefix("codex:"),
           let id = UUID(uuidString: String(request.session.dropFirst(6))) {
            let deadline = min(request.date + 45, old?.expires ?? .distantFuture)
            result = try? await control.check(id, expected: expected, set: request.change?.mode,
                                              until: request.change == nil ? request.date + 45 : deadline)
            if let target = request.change?.mode, target != result { result = nil }
        }
        reply = ModeReply(request, mode: result, now: clock())
    }
}
