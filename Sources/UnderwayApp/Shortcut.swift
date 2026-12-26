import AppKit
import Carbon.HIToolbox

/// Control-Option-U from any app. This older API is still the one that needs no permission.
@MainActor
final class Shortcut {
    private static var action: (() -> Void)?
    private var key: EventHotKeyRef?

    init(_ action: @escaping () -> Void) {
        Self.action = action
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            MainActor.assumeIsolated { Shortcut.action?() }
            return noErr
        }, 1, &pressed, nil, nil)
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_U), UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x554E4457, id: 1),
                                         GetApplicationEventTarget(), 0, &key)
        if status != noErr { NSLog("Underway: Control-Option-U is taken by another app (\(status)).") }
    }
}
