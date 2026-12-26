import AppKit

/// Three moments and no more: the island opens under the pointer, an answer lands,
/// or something needs the person. Felt on a Force Touch trackpad with a finger on it;
/// macOS plays nothing elsewhere, and follows the person's own haptics setting.
@MainActor
enum Haptic {
    static func play(_ pattern: NSHapticFeedbackManager.FeedbackPattern) {
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .drawCompleted)
    }
}
