import Foundation

/// Opens the card. Kept in a folder the app and the card share: on a real phone the card can't reach the Keychain
/// (errSecNotAvailable), though in the simulator it can.
enum CardKey {
    private static var file: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.malpern.UnderwayPhone")?.appending(path: "card-key")
    }

    static var seal: Seal? { file.flatMap { try? String(contentsOf: $0, encoding: .utf8) }.flatMap(Seal.init(text:)) }

    static func keep(_ key: String) {
        guard Seal(text: key) != nil, key != seal?.text, var file else { return }
        // Readable while locked, so the card can be drawn, and never copied to another device.
        try? Data(key.utf8).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? file.setResourceValues(values)
    }
}
