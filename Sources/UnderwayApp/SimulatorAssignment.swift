import CryptoKit
import Foundation
import UnderwayCore

/// Read only the fields needed for a task label. The phone receives just the label.
struct SimulatorAssignment: Decodable {
    let owner: String?
    let underway: String?
    let attached: TimeInterval?
    let host: String
    let device: String
    let runtime: String
    let udid: UUID?
    let releasing: Bool?

    static func owner(_ session: String) -> String {
        SHA256.hash(data: Data(session.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

extension SimulatorAssignment {
    static func labels(at file: URL?, for rows: [Work]) -> [String: String] {
        guard let file, let data = try? Data(contentsOf: file),
              let ledger = try? JSONDecoder().decode([String: Self].self, from: data) else { return [:] }
        let active = rows.filter { $0.state != .done && $0.session != nil }
        guard !active.isEmpty else { return [:] }
        let grouped = Dictionary(grouping: active) { owner($0.session ?? "") }
        var labels: [String: String] = [:]
        for entry in ledger.values.sorted(by: { ($0.attached ?? 0) < ($1.attached ?? 0) }) {
            guard let owner = entry.owner, let candidates = grouped[owner],
                  let attached = entry.attached, entry.udid != nil, entry.releasing != true,
                  let row = candidates.filter({ entry.underway == nil || entry.underway == $0.id })
                    .max(by: { $0.started < $1.started }),
                  row.started.timeIntervalSince1970 <= attached,
                  ["mini", "air"].contains(entry.host),
                  let version = entry.runtime.split(separator: "@").first else { continue }
            let host = entry.host == "mini" ? "Mini" : "Air"
            labels[row.id] = [host, entry.device, version.replacingOccurrences(of: "-", with: " ")].joined(separator: " · ")
        }
        return labels
    }
}
