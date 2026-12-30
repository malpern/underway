import AppKit

// Read-only installation diagnostic. No arguments or requests are forwarded.
if Array(CommandLine.arguments.dropFirst()) == ["--check-handoff"] {
    let helper = Process()
    helper.executableURL = IsolatedHelper.executable
    helper.arguments = ["--check-caller"]
    helper.environment = ["HOME": URL.homeDirectory.path, "PATH": "/usr/bin:/bin"]
    helper.currentDirectoryURL = URL.homeDirectory
    helper.standardInput = FileHandle.nullDevice
    do {
        try helper.run()
        helper.waitUntilExit()
        exit(helper.terminationStatus)
    } catch { exit(1) }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
