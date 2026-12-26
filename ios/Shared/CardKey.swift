import Foundation
import Security

/// Opens the card. Kept in the Keychain, where the card can read it as well as the app.
enum CardKey {
    private static var place: [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.malpern.UnderwayPhone.card", kSecAttrAccount: "card", kSecUseDataProtectionKeychain: true] }

    static var seal: Seal? {
        var found: CFTypeRef?
        guard SecItemCopyMatching(place.merging([kSecReturnData: true]) { $1 } as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return Seal(text: String(decoding: data, as: UTF8.self))
    }

    static func keep(_ key: String) {
        guard Seal(text: key) != nil, key != seal?.text else { return }
        SecItemDelete(place as CFDictionary)
        // Readable while locked, so the card can be drawn, and never copied to another device.
        SecItemAdd(place.merging([kSecValueData: Data(key.utf8), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 } as CFDictionary, nil)
    }
}
