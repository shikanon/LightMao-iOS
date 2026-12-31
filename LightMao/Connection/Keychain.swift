import Foundation
import Security

struct KeychainStore: PairStore {
    let service: String

    init(service: String = "dev.lightmao.remote.v2") {
        self.service = service
    }

    private var key: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrAccount as String: "desktop",
         kSecAttrService as String: service,
         kSecAttrSynchronizable as String: false]
    }

    func load() throws -> SavedPair? {
        var query = key
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw LinkError.storage }
        guard let record = try? JSONDecoder().decode(SavedPair.self, from: data),
              (try? record.check()) != nil else {
            try clear()
            return nil
        }
        return record
    }

    func save(_ pair: SavedPair) throws {
        let fields: [String: Any] = [
            kSecValueData as String: try JSONEncoder().encode(pair),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        var status = SecItemUpdate(key as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(key.merging(fields) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw LinkError.storage }
    }

    func clear() throws {
        let status = SecItemDelete(key as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw LinkError.storage }
    }
}
