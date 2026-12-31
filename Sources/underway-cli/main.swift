import Foundation
import UnderwayCore

let arguments = Array(CommandLine.arguments.dropFirst())
let environment = ProcessInfo.processInfo.environment

if arguments == ["compact-event"] {
    let store = Store(folder: Store.standardFolder(environment: environment))
    try? store.compaction(FileHandle.standardInput.readDataToEndOfFile())
    print("{}")
    exit(0)
}

// The island opens itself when there is something to show. A test folder never opens it.
if let verb = arguments.first, ["start", "update", "ask", "stuck", "done"].contains(verb), environment["UNDERWAY_HOME"] == nil {
    let open = Process()
    open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    open.arguments = ["-g", "-b", "com.malpern.Underway"]
    open.standardError = FileHandle.nullDevice
    try? open.run()
}

let owner = Command.session(in: environment) ?? (environment["UNDERWAY_HOME"] == nil ? ClaudeParent.current() : nil)
let result = await Command(store: Store(folder: Store.standardFolder(environment: environment)), session: owner, origin: environment["UNDERWAY_ORIGIN"] ?? "mini").run(arguments)
if !result.output.isEmpty {
    let handle = result.status == 0 ? FileHandle.standardOutput : FileHandle.standardError
    handle.write(Data((result.output + "\n").utf8))
}
exit(result.status)
