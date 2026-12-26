import Foundation
import Security

/// The Mac this phone is connected to, and how to talk to it.
struct Mac: Codable, Sendable {
    var address: URL
    var key: String

    enum Trouble: Error { case notConnected, unreachable, refused }

    /// From the code on the Mac's screen.
    init?(code: URL) {
        guard code.scheme == "underway", code.host() == "pair",
              let parts = URLComponents(url: code, resolvingAgainstBaseURL: false)?.queryItems,
              let address = parts.first(where: { $0.name == "to" })?.value.flatMap(URL.init(string:)), address.scheme == "https",
              let key = parts.first(where: { $0.name == "key" })?.value, Seal(text: key) != nil else { return nil }
        (self.address, self.key) = (address, key)
    }

    var seal: Seal { Seal(text: key) ?? Seal() }

    @discardableResult
    func say(_ kind: Note.Kind) async throws -> Reply {
        var request = URLRequest(url: address, timeoutInterval: 12)
        request.httpMethod = "POST"
        request.httpBody = try seal.close(Note(kind), .toMac)
        guard let (data, response) = try? await URLSession.shared.data(for: request) else { throw Trouble.unreachable }
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return try seal.open(Reply.self, from: data, .toPhone)
        case 403: throw Trouble.refused
        default: throw Trouble.unreachable
        }
    }

    // MARK: Kept in the Keychain, where the card can read it too

    private static var place: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.malpern.UnderwayPhone.mac", kSecAttrAccount: "mac", kSecUseDataProtectionKeychain: true]
    }

    static var paired: Mac? {
        var found: CFTypeRef?
        guard SecItemCopyMatching(place.merging([kSecReturnData: true]) { $1 } as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return try? JSONDecoder().decode(Mac.self, from: data)
    }

    func keep() throws {
        SecItemDelete(Self.place as CFDictionary)
        // Readable while locked, so the card can be drawn, and never copied to another device.
        let item = Self.place.merging([kSecValueData: try JSONEncoder().encode(self), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 }
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw Trouble.notConnected }
    }
}
