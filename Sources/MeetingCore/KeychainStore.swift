import Foundation
import Security

public enum KeychainStore {
    public enum AccessError: LocalizedError {
        case unavailable
        public var errorDescription: String? {
            "Сохранённый API-ключ сейчас недоступен без системного пароля. Вставьте API-ключ в настройках подключения. Приложение не будет открывать окно Связки ключей; распознавание продолжает работать."
        }
    }

    /// Legacy macOS keychains need the process-wide switch as well as the query flag.
    /// Never restore it to true: all credential operations in this app must stay silent.
    @discardableResult
    public static func disableUserInteraction() -> Bool {
        guard SecKeychainSetUserInteractionAllowed(false) == errSecSuccess else { return false }
        var allowed: DarwinBoolean = true
        return SecKeychainGetUserInteractionAllowed(&allowed) == errSecSuccess && !allowed.boolValue
    }

    public static func query(service: String, account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service, kSecAttrAccount as String: account,
         kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail]
    }

    public static func load(scope: String) async throws -> String {
        try await Task.detached {
            guard disableUserInteraction() else { throw AccessError.unavailable }
            let candidates = [("pro.ivol.meetingassist.api.silent", scope),
                              ("pro.ivol.meetingassist.api", scope)] +
                (scope == "https://api.openai.com" ? [("pro.ivol.meetingassist.openai", "api-key")] : [])
            for (service, account) in candidates {
                var request = query(service: service, account: account)
                request[kSecReturnData as String] = true
                request[kSecMatchLimit as String] = kSecMatchLimitOne
                var result: CFTypeRef?
                let status = SecItemCopyMatching(request as CFDictionary, &result)
                if status == errSecItemNotFound { continue }
                guard status == errSecSuccess, let data = result as? Data,
                      let key = String(data: data, encoding: .utf8) else { throw AccessError.unavailable }
                return key
            }
            return ""
        }.value
    }

    public static func store(_ key: String, scope: String) async throws {
        try await Task.detached {
            guard disableUserInteraction() else { throw AccessError.unavailable }
            let request = query(service: "pro.ivol.meetingassist.api.silent", account: scope)
            let data = Data(key.utf8)
            let updated = SecItemUpdate(request as CFDictionary, [kSecValueData as String: data] as CFDictionary)
            if updated == errSecSuccess { return }
            guard updated == errSecItemNotFound else { throw AccessError.unavailable }
            var added = request
            // An empty value explicitly disables the key and prevents legacy fallback.
            added[kSecValueData as String] = data
            let status = SecItemAdd(added as CFDictionary, nil)
            guard status == errSecSuccess else { throw AccessError.unavailable }
        }.value
    }
}
