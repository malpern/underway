import Foundation

extension Store {
    enum Metric: String, Codable, CaseIterable {
        case visible = "First visible result"
        case answer = "Waiting for you"
        case recovery = "Recovery"
    }
    private struct Sample: Codable {
        let metric: Metric
        let end: Date
        let seconds: TimeInterval
    }
    private var samplesFile: URL { folder.appending(path: ".task-times") }

    private func recent(at date: Date, days: Double) throws -> [Sample] {
        guard FileManager.default.fileExists(atPath: samplesFile.path) else { return [] }
        let samples = try JSONDecoder().decode([Sample].self, from: Data(contentsOf: samplesFile))
        return samples.filter { (0..<(days * 86400)).contains(date.timeIntervalSince($0.end)) }
    }

    // Called inside the store lock, after saving the transition. A measurement
    // failure must never cause a caller to repeat a completed action.
    func record(_ metric: Metric, from start: Date, to end: Date) {
        guard end >= start else { return }
        do {
            var samples = try recent(at: now(), days: 30)
            samples.append(Sample(metric: metric, end: end, seconds: end.timeIntervalSince(start)))
            try JSONEncoder().encode(samples).write(to: samplesFile, options: .atomic)
        } catch { NSLog("Could not save task timing") }
    }

    public func taskTimings(days: Double = 7) throws -> TaskTimings {
        let samples = try recent(at: now(), days: days)
        return TaskTimings(rows: Metric.allCases.map { metric in
            let values = samples.filter { $0.metric == metric }.map(\.seconds).sorted()
            let n = values.count
            let median = n == 0 ? nil : (values[(n - 1) / 2] + values[n / 2]) / 2
            return TaskTimings.Row(label: metric.rawValue, count: n, median: median)
        })
    }
}
