import Foundation

/// Local opt-in. No paths, session identifiers or prompts from the phone.
/// Keep samples out of the normal board, desktop controls and Live Activity.
public struct HandoffRehearsal: Decodable {
    let run: UUID
    let started: TimeInterval

    func rows(at now: Date, base: URL) -> [(Work, String)] {
        let date = Date(timeIntervalSince1970: started)
        guard (0..<86400).contains(now.timeIntervalSince(date)) else { return [] }
        let key = run.uuidString.lowercased()
        let pairs: [(String, String)] = [("Claude", "Codex"), ("Codex", "Claude")]
        return pairs.map { source, destination in
            let id = source.lowercased() + ":demo-" + key
            var task = Work(id: id, title: "Demo · \(source) → \(destination)", agent: source,
                            steps: [], step: 0, line: "", state: .working, question: nil,
                            started: date, updated: date)
            task.session = id
            task.isYourTurn = true
            return (task, base.appending(path: key).appending(path: "Demo to " + destination).path)
        }
    }

    public static func labeled(_ sample: Work, offer: CapacityOffer?) -> Work {
        var row = sample
        if row.id.hasPrefix("codex:demo-"), offer?.extraUsage == true {
            row.title += " · Paid extra usage"
        }
        return row
    }

    public static func local() -> [(Work, String)] {
        let base = URL.homeDirectory.appending(path: "Library/Application Support/Handoff Rehearsal")
        let url = base.appending(path: "current.json")
        guard url.resolvingSymlinksInPath().path == url.path,
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, (values.fileSize ?? 256) < 256,
              let sample = try? JSONDecoder().decode(Self.self, from: Data(contentsOf: url)) else { return [] }
        return sample.rows(at: Date(), base: base)
    }
}
