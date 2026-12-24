import Foundation
import Security

struct KeychainStore: SessionStorage {
    private let service = "no.openblue.p45.session"
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service, kSecAttrAccount as String: "myhyundai-eu"]
    }

    func load() throws -> AccountSession? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw CarError.message(tr("Could not read credentials from Keychain (\(status)).", "Kunne ikke lese innloggingen fra Nøkkelring (\(status))."))
        }
        return try JSONDecoder().decode(AccountSession.self, from: data)
    }

    func save(_ session: AccountSession) throws {
        let data = try JSONEncoder().encode(session)
        let update = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw CarError.message(tr("Could not save credentials (\(update)).", "Kunne ikke lagre innloggingen (\(update)).")) }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw CarError.message(tr("Could not save credentials (\(status)).", "Kunne ikke lagre innloggingen (\(status)).")) }
    }

    func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CarError.message(tr("Could not delete credentials (\(status)).", "Kunne ikke slette innloggingen (\(status))."))
        }
    }
}
