import Foundation

/// The two Codex hooks are observers. Never copy the transcript, summary or prompt.
private struct CompactEvent: Decodable {
    let hook_event_name: String
    let session_id: UUID
    let turn_id: String?
    let agent_id: String?
}

private struct CompactMarker: Codable {
    let turn: String?
    let began: Date
}

extension Store {
    private func marker(_ id: UUID) -> URL {
        folder.appending(path: ".compacting-" + id.uuidString)
    }

    public func compaction(_ data: Data) throws {
        let event = try JSONDecoder().decode(CompactEvent.self, from: data)
        guard event.agent_id == nil else { return }
        let url = marker(event.session_id)
        switch event.hook_event_name {
        case "PreCompact":
            try locked {
                let marker = CompactMarker(turn: event.turn_id, began: now())
                try JSONEncoder().encode(marker).write(to: url, options: .atomic)
            }
        case "PostCompact":
            try locked {
                guard let current = try? JSONDecoder().decode(CompactMarker.self, from: Data(contentsOf: url)),
                      event.turn_id == nil || current.turn == nil || current.turn == event.turn_id else { return }
                try FileManager.default.removeItem(at: url)
            }
        default: return
        }
    }

    /// A crash or interruption can leave the end event undelivered.
    public func compacting(_ work: Work, prompt: Date?) -> Bool {
        guard work.state == .working, let session = work.session, session.hasPrefix("codex:"),
              let id = UUID(uuidString: String(session.dropFirst(6))),
              let data = try? Data(contentsOf: marker(id)),
              let marker = try? JSONDecoder().decode(CompactMarker.self, from: data),
              marker.began >= (prompt ?? .distantPast) else { return false }
        return (0..<600).contains(now().timeIntervalSince(marker.began))
    }
}
