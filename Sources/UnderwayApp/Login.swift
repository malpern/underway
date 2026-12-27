import os
import ServiceManagement

/// Whether the app opens when the person logs in. Off until they choose it.
@MainActor
enum Login {
    private static let log = Logger(subsystem: "com.malpern.Underway", category: "login")
    static var isOn: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ wanted: Bool) {
        do {
            if wanted { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch { log.error("Open at Login couldn't be changed: \(error, privacy: .public)") }
        log.notice("Open at Login is \(isOn ? "on" : "off", privacy: .public)")
        // Turned off in System Settings, it can only be turned on again there.
        if wanted, SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }
}
