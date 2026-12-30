import CryptoKit
import Darwin
import Foundation
import UnderwayCore

/// Only the account's running Codex server can change a loaded thread.
/// Never start a server, launch a turn, retry a write or edit a profile.
struct CodexControl: ModeControl {
    private let path: String
    init(path: String = URL.homeDirectory.appending(path: ".codex/app-server-control/app-server-control.sock").path) {
        self.path = path
    }

    func check(_ id: UUID, expected: ThreadMode?, set target: ThreadMode?, until deadline: Date) async throws -> ThreadMode {
        try await Task.detached(priority: .userInitiated) {
            let server = try LocalCodex(path)
            let thread = id.uuidString.lowercased()
            func read() throws -> (ThreadMode, Data) {
                let loaded = try server.call("thread/loaded/list", [:])
                guard (loaded["data"] as? [String])?.contains(thread) == true else { throw Refused() }
                // Attach to the existing live session without loading conversation history.
                let info = try server.call("thread/resume", ["threadId": thread, "excludeTurns": true])
                guard (info["thread"] as? [String: Any])?["id"] as? String == thread,
                      let mode = Self.mode(info) else { throw Refused() }
                let boundary: [String: Any] = ["sandbox": info["sandbox"] ?? NSNull(),
                                               "profile": info["activePermissionProfile"] ?? NSNull()]
                return (mode, try JSONSerialization.data(withJSONObject: boundary, options: [.sortedKeys]))
            }
            let (current, original) = try read()
            guard let target else { return current }
            guard current == expected, target != current, Date() < deadline else { throw Refused() }
            let update = Self.update(thread, from: current, to: target)
            _ = try server.call("thread/settings/update", update)
            let (actual, boundary) = try read()
            guard actual == target, update["permissions"] != nil || boundary == original else { throw Refused() }
            return actual
        }.value
    }

    static func update(_ thread: String, from current: ThreadMode, to target: ThreadMode) -> [String: String] {
        var values = ["threadId": thread, "approvalsReviewer": target == .review ? "auto_review" : "user"]
        // Merely changing the reviewer must preserve existing workspace restrictions.
        if current == .full || target == .full {
            values["permissions"] = target == .full ? ":danger-full-access" : ":workspace"
            values["approvalPolicy"] = target == .full ? "never" : "on-request"
        }
        return values
    }

    /// Unknown, granular, custom and read-only policies belong in Codex.
    static func mode(_ info: [String: Any]) -> ThreadMode? {
        var profile: String?
        if let raw = info["activePermissionProfile"], !(raw is NSNull) {
            guard let known = raw as? [String: Any], let id = known["id"] as? String else { return nil }
            profile = id
        }
        guard let policy = info["approvalPolicy"] as? String,
              let reviewer = info["approvalsReviewer"] as? String,
              let sandbox = info["sandbox"] as? [String: Any],
              let type = sandbox["type"] as? String else { return nil }
        if type == "dangerFullAccess", policy == "never", profile == nil || profile == ":danger-full-access" { return .full }
        guard type == "workspaceWrite", policy == "on-request", profile == nil || profile == ":workspace",
              sandbox["networkAccess"] as? Bool == false else { return nil }
        switch reviewer {
        case "user": return .ask
        case "auto_review": return .review
        default: return nil
        }
    }
}

private struct Refused: Error {}

/// A short-lived RFC 6455 connection over a local Unix socket. No TCP listener,
/// subprocess, account credentials or conversation contents are needed.
private final class LocalCodex {
    private let fd: Int32
    private var sequence = 0
    private let deadline = ContinuousClock.now + .seconds(6)
    private var buffered = Data()

    init(_ path: String) throws {
        var address = sockaddr_un()
        let bytes = Array(path.utf8CString)
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { throw Refused() }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes.map { UInt8(bitPattern: $0) }) }
        let socketFD = socket(AF_UNIX, SOCK_STREAM, 0)
        guard socketFD >= 0 else { throw Refused() }
        fd = socketFD
        var yes: Int32 = 1
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, 4) == 0,
              setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0,
              setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0,
              withUnsafePointer(to: &address, { ptr in
                  ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                      Darwin.connect(socketFD, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                  }
              }) == 0 else { throw Refused() }
        var uid: uid_t = 0, gid: gid_t = 0
        guard getpeereid(fd, &uid, &gid) == 0, uid == geteuid() else { throw Refused() }
        let key = Self.random(16).base64EncodedString()
        let request = ["GET / HTTP/1.1", "Host: localhost", "Upgrade: websocket", "Connection: Upgrade",
                       "Sec-WebSocket-Version: 13", "Sec-WebSocket-Key: \(key)", "", ""].joined(separator: "\r\n")
        try write(Data(request.utf8))
        var header = Data()
        while header.count < 8192 {
            header.append(try take(1))
            if header.suffix(4) == Data("\r\n\r\n".utf8) { break }
        }
        let lines = String(decoding: header, as: UTF8.self).components(separatedBy: "\r\n")
        let accept = Data(Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))).base64EncodedString()
        guard lines.first?.hasPrefix("HTTP/1.1 101 ") == true, lines.contains(where: {
            $0.lowercased().hasPrefix("sec-websocket-accept:") && $0.hasSuffix(" " + accept)
        }) else { throw Refused() }
        _ = try call("initialize", ["clientInfo": ["name": "underway", "version": "1"], "capabilities": ["experimentalApi": true]])
        try send(1, Data(#"{"method":"initialized"}"#.utf8))
    }

    deinit { close(fd) }

    private static func random(_ count: Int) -> Data { Data((0..<count).map { _ in UInt8.random(in: .min ... .max) }) }

    private func write(_ data: Data) throws {
        try data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                guard ContinuousClock.now < deadline else { throw Refused() }
                let count = Darwin.write(fd, raw.baseAddress!.advanced(by: offset), raw.count - offset)
                guard count > 0 else { throw Refused() }
                offset += count
            }
        }
    }

    private func take(_ length: Int) throws -> Data {
        while buffered.count < length {
            guard ContinuousClock.now < deadline else { throw Refused() }
            var bytes = [UInt8](repeating: 0, count: 8192)
            let count = Darwin.read(fd, &bytes, bytes.count)
            guard count > 0 else { throw Refused() }
            buffered.append(contentsOf: bytes.prefix(count))
        }
        defer { buffered.removeFirst(length) }
        return Data(buffered.prefix(length))
    }

    private func send(_ opcode: UInt8, _ data: Data) throws {
        guard data.count < 65536 else { throw Refused() }
        var frame = Data([128 | opcode])
        if data.count < 126 { frame.append(128 | UInt8(data.count)) }
        else { frame.append(contentsOf: [254, UInt8(data.count >> 8), UInt8(data.count & 255)]) }
        let mask = Self.random(4)
        frame.append(mask)
        for (i, byte) in data.enumerated() { frame.append(byte ^ mask[i % 4]) }
        try write(frame)
    }

    func call(_ method: String, _ params: [String: Any]) throws -> [String: Any] {
        sequence += 1
        try send(1, JSONSerialization.data(withJSONObject: ["method": method, "id": sequence, "params": params]))
        while ContinuousClock.now < deadline {
            let header = try take(2)
            guard header[1] < 128 else { throw Refused() }
            let size = Int(header[1])
            let length = size < 126 ? UInt64(size) : try take(size == 126 ? 2 : 8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
            guard length <= 2_097_152 else { throw Refused() }
            let data = try take(Int(length))
            if header[0] == 137 && length <= 125 { try send(10, data); continue }
            guard header[0] == 129, let message = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Refused() }
            guard message["method"] == nil, message["id"] as? Int == sequence else { continue }
            guard let result = message["result"] as? [String: Any] else { throw Refused() }
            return result
        }
        throw Refused()
    }
}
