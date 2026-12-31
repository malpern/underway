import Foundation

/// The `underway` command, apart from the process around it, so tests can run it.
public struct Command: Sendable {
    public struct Result: Equatable, Sendable {
        public var output: String
        public var status: Int32
    }

    /// Nobody answered yet. The question stays up; `underway wait` picks it up again.
    public static let unanswered: Int32 = 75

    public static let help = """
    underway: show progress on work, at the top of the screen.

      underway start  "Pack fix" --steps "Build,Check,Merge,Install" [--agent Claude] [--eta-seconds 300]
      underway update "Pack fix" "test-full running" [--step Check] [--eta-seconds 120]
      underway ask    "Pack fix" "Ask before turning the pack off?" \\
                      --why "This rule needs the same key as your Caps Lock pack." \\
                      --option "Ask first: one more click, nothing changes by surprise" \\
                      --option "Just switch: faster, and the pack stops working" \\
                      [--recommend "Ask first"] [--picture /path/to/screenshot.png]
      underway wait   "Pack fix"            wait again for an answer
      underway stuck  "Pack fix" "TestFlight refused the build"
      underway done   "Pack fix" "Ready to try"
      underway remove "Pack fix"
      underway result "Pack fix" --picture screen.png [--caption "Updated layout"]
      underway visible "Pack fix"         first screenshot, preview or build shared
      underway timings [days]             medians, default 7 days, up to 30
      underway list

    Work is known by its title. Starting the same title again restarts it.
    `update` lines may be technical. `ask`, `stuck` and `done` are for the person:
    plain words about the product. Ask only what they alone can decide, and give
    them enough to decide it: why it matters, and what each choice leads to.
    `ask` waits for the answer and prints it (--timeout SECONDS, 540 by default).
    Exit status: 0 done, 1 problem, 75 no answer yet.
    """

    let store: Store
    /// The conversation the command was run from.
    let session: String?
    let pause: @Sendable () async -> Void
    let now: @Sendable () -> Date

    public init(store: Store, session: String? = nil, origin: String = "mini", now: @escaping @Sendable () -> Date = { Date() },
                pause: @escaping @Sendable () async -> Void = { try? await Task.sleep(for: .milliseconds(400)) }) {
        var store = store
        store.reportingSession = session
        store.origin = origin
        self.store = store
        self.session = session
        self.now = now
        self.pause = pause
    }

    /// Claude Code and Codex both tell the commands they run which conversation they are in.
    public static func session(in environment: [String: String]) -> String? {
        for (name, agent) in [("CLAUDE_CODE_SESSION_ID", "claude"), ("CODEX_THREAD_ID", "codex")] {
            if let id = environment[name], !id.isEmpty { return "\(agent):\(id)" }
        }
        return nil
    }

    public func run(_ arguments: [String]) async -> Result {
        do { return try await perform(arguments) } catch { return Result(output: "underway: \(error)", status: 1) }
    }

    private func perform(_ arguments: [String]) async throws -> Result {
        guard let verb = arguments.first, !["help", "--help", "-h"].contains(verb) else { return Result(output: Self.help, status: 0) }
        let allowed: [String: (words: ClosedRange<Int>, flags: Set<String>)] = [
            "start": (1...2, ["--steps", "--agent", "--eta-seconds"]), "update": (1...2, ["--step", "--eta-seconds"]),
            "ask": (2...2, ["--why", "--option", "--recommend", "--picture", "--timeout"]), "wait": (1...1, ["--timeout"]),
            "stuck": (2...2, []), "done": (2...2, []), "remove": (1...1, []), "list": (0...0, []),
            "result": (1...1, ["--picture", "--caption"]),
            "visible": (1...1, []), "timings": (0...1, []),
        ]
        guard let rule = allowed[verb] else { throw Store.Problem("Unknown command \"\(verb)\". Try: underway help") }

        var words: [String] = [], flags: [String: String] = [:], options: [Work.Option] = []
        var rest = arguments.dropFirst()
        while let next = rest.popFirst() {
            guard next.hasPrefix("--") else { words.append(next); continue }
            guard rule.flags.contains(next) else { throw Store.Problem("\(verb) doesn't take \(next). Try: underway help") }
            guard let value = rest.popFirst() else { throw Store.Problem("\(next) needs a value.") }
            guard next == "--option" else { flags[next] = value; continue }
            let parts = value.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            options.append(.init(parts.first ?? "", parts.count > 1 ? parts[1] : ""))
        }
        guard rule.words.contains(words.count) else { throw Store.Problem("\(verb) got \(words.count) text values. Put each in quotes. Try: underway help") }
        func list(_ flag: String) -> [String] {
            (flags[flag] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        var timeout: TimeInterval = 540
        if let text = flags["--timeout"] {
            guard let seconds = TimeInterval(text), seconds >= 0 else { throw Store.Problem("--timeout needs a number of seconds.") }
            timeout = seconds
        }

        var remaining: Int?
        if let value = flags["--eta-seconds"] {
            guard let seconds = Int(value), (0...86400).contains(seconds) else {
                throw Store.Problem("--eta-seconds needs 1 to 86400 seconds remaining, or 0 to clear.")
            }
            remaining = seconds
        }
        switch verb {
        case "result":
            guard let path = flags["--picture"] else { throw Store.Problem("Give a screenshot with --picture.") }
            try store.attach(words[0], picture: URL(filePath: path).absoluteURL, caption: flags["--caption"])
        case "visible": try store.visible(words[0])
        case "timings":
            guard let days = Double(words.first ?? "7"), days > 0, days <= 30 else {
                throw Store.Problem("Choose a positive interval up to 30 days.")
            }
            let rows = try store.taskTimings(days: days).rows.map { "  " + $0.label + "  " + $0.value }
            return Result(output: (["Underway medians (last \(days.formatted()) days)"] + rows).joined(separator: "\n"), status: 0)
        case "start":
            let work = try store.start(words[0], steps: list("--steps"), agent: flags["--agent"], line: words.count > 1 ? words[1] : "", session: session, remaining: remaining)
            return Result(output: work.id, status: 0)
        case "update":
            guard words.count > 1 || flags["--step"] != nil || remaining != nil else { throw Store.Problem("Say what is happening, or give --step.") }
            try store.update(words[0], line: words.count > 1 ? words[1] : nil, step: flags["--step"], remaining: remaining)
        case "ask":
            let asked = try store.ask(words[0], words[1], why: flags["--why"], options: options, recommended: flags["--recommend"],
                                      picture: flags["--picture"].map { URL(filePath: $0).absoluteURL })
            return try await wait(for: asked, timeout: timeout)
        case "wait":
            return try await wait(for: store.find(words[0]), timeout: timeout)
        case "stuck": try store.finish(words[0], line: words[1], stuck: true)
        case "done": try store.finish(words[0], line: words[1])
        case "remove": try store.remove(words[0])
        default:
            let time = now()
            let lines = store.all().map { "\($0.title) [\($0.state.rawValue)] \($0.steps.isEmpty ? "" : "\(min($0.step + 1, $0.steps.count)) of \($0.steps.count) ")\($0.subtitle(at: time))" }
            return Result(output: lines.isEmpty ? "Nothing running." : lines.joined(separator: "\n"), status: 0)
        }
        return Result(output: "", status: 0)
    }

    private func wait(for asked: Work, timeout: TimeInterval) async throws -> Result {
        guard let question = asked.question else { throw Store.Problem("\"\(asked.title)\" has no question open.") }
        let limit = now().addingTimeInterval(timeout)
        while true {
            guard let current = try? store.find(asked.id), current.question?.id == question.id else {
                throw Store.Problem("The question was withdrawn before anyone answered it.")
            }
            if let answer = current.question?.answer { return Result(output: answer, status: 0) }
            if now() >= limit { return Result(output: "No answer yet. The question is still up. Wait again: underway wait \"\(asked.title)\"", status: Self.unanswered) }
            await pause()
        }
    }
}
