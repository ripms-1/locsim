import Foundation
import Security
import CryptoKit
import LocsimCore

struct PairingVault {
    private let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "app.locsim.v2.pairing", kSecAttrAccount as String: "this-iphone"]
    func load() throws -> Data? {
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw failure(status) }
        return value as? Data
    }
    func save(_ data: Data) throws {
        try PairingRecord.validate(data)
        let record = try PropertyListSerialization.propertyList(from: data, format: nil) as! [String: Any]
        let key = try Curve25519.Signing.PrivateKey(rawRepresentation: record["private_key"] as! Data)
        guard key.publicKey.rawRepresentation == record["public_key"] as? Data else { throw LocsimError.invalidPairing }
        let attributes: [String: Any] = [kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var entry = query; attributes.forEach { entry[$0.key] = $0.value }
            let added = SecItemAdd(entry as CFDictionary, nil)
            guard added == errSecSuccess else { throw failure(added) }
        } else if status != errSecSuccess { throw failure(status) }
    }
    private func failure(_ status: OSStatus) -> Error {
        NSError(domain: NSOSStatusErrorDomain, code: Int(status), userInfo: [NSLocalizedDescriptionKey: "Cannot access pairing credentials. Unlock your iPhone and try again."])
    }
}
