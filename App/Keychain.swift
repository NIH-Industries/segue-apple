import Foundation
import SegueKit
import Security

enum Keychain {
    private static let item: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "name.ryall.segue.b2",
        kSecAttrAccount: "b2",
    ]

    static func load() -> B2Credentials? {
        var found: CFTypeRef?
        let query = item.merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return try? JSONDecoder().decode(B2Credentials.self, from: data)
    }

    static func save(_ credentials: B2Credentials) throws {
        SecItemDelete(item as CFDictionary)
        let attributes = item.merging([
            kSecValueData: try JSONEncoder().encode(credentials),
            // Readable while the phone is locked, since that's when music plays.
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]) { $1 }
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}
