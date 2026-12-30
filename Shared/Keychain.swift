import Foundation
import SegueKit
import Security

enum Keychain {
    enum Item: String {
        case b2, s3, web, lastFMKeys, lastFMSession
    }

    static func load<Value: Decodable>(_ item: Item) -> Value? {
        var found: CFTypeRef?
        let query = attributes(item).merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    static func save<Value: Encodable>(_ value: Value, as item: Item) throws {
        remove(item)
        let new = attributes(item).merging([
            kSecValueData: try JSONEncoder().encode(value),
            // Readable while the phone is locked, since that's when music plays.
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]) { $1 }
        let status = SecItemAdd(new as CFDictionary, nil)
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }

    static func remove(_ item: Item) {
        SecItemDelete(attributes(item) as CFDictionary)
    }

    private static func attributes(_ item: Item) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "name.ryall.segue.\(item.rawValue)", kSecAttrAccount: item.rawValue]
    }
}
