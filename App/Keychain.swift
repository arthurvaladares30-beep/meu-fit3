// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
import Fit3Kit
import Foundation
import Security

/// Logins e códigos ficam só nas Chaves deste iPhone. Acessíveis com a tela bloqueada, porque a pulseira
/// funciona com o celular no bolso.
enum Keychain {
    static let spotify = Secret<SpotifyTokens>(service: "meufit3.spotify", name: "O login do Spotify")
    static let cloud = Secret<CloudKeys>(service: "meufit3.claude", name: "O acesso à nuvem do Claude")
}

struct Secret<Value: Codable> {
    let service: String
    let name: String

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: "login"]
    }

    func load() -> Value? {
        var request = query
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    @MainActor
    func save(_ value: Value?) {
        guard let value, let data = try? JSONEncoder().encode(value) else {
            SecItemDelete(query as CFDictionary)
            return
        }
        let values: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(values) { $1 } as CFDictionary, nil)
        }
        if status != errSecSuccess { Logbook.shared.add("\(name) não foi guardado (\(status))") }
    }
}
