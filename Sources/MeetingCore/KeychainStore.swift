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
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: account,
            kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail,
        ]
    }

    public static func load(scope: String) async throws -> String {
        // The file copy survives rebuilds; the keychain item is bound to the build's cdhash.
        if let saved = CredentialFile.load(scope: scope) { return saved }
        let key = try await loadFromKeychain(scope: scope)
        // Move a key that this build can still read into the durable file.
        if !key.isEmpty { try? CredentialFile.store(key, scope: scope) }
        return key
    }

    public static func store(_ key: String, scope: String) async throws {
        try CredentialFile.store(key, scope: scope)
        // Best effort only: a rebuilt app cannot update an item created by the previous build.
        try? await storeInKeychain(key, scope: scope)
    }

    static func loadFromKeychain(scope: String) async throws -> String {
        try await Task.detached {
            guard disableUserInteraction() else { throw AccessError.unavailable }
            let candidates =
                [
                    ("pro.ivol.meetingassist.api.silent", scope),
                    ("pro.ivol.meetingassist.api", scope),
                ]
                + (scope == "https://api.openai.com"
                    ? [("pro.ivol.meetingassist.openai", "api-key")] : [])
            for (service, account) in candidates {
                var request = query(service: service, account: account)
                request[kSecReturnData as String] = true
                request[kSecMatchLimit as String] = kSecMatchLimitOne
                var result: CFTypeRef?
                let status = SecItemCopyMatching(request as CFDictionary, &result)
                if status == errSecItemNotFound { continue }
                guard status == errSecSuccess, let data = result as? Data,
                    let key = String(data: data, encoding: .utf8)
                else { throw AccessError.unavailable }
                return key
            }
            return ""
        }.value
    }

    static func storeInKeychain(_ key: String, scope: String) async throws {
        try await Task.detached {
            guard disableUserInteraction() else { throw AccessError.unavailable }
            let request = query(service: "pro.ivol.meetingassist.api.silent", account: scope)
            let data = Data(key.utf8)
            let updated = SecItemUpdate(
                request as CFDictionary, [kSecValueData as String: data] as CFDictionary)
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

/// API keys per server in a file readable only by the current user.
/// Self-signed rebuilds get a new keychain partition, so the keychain alone loses keys silently.
public enum CredentialFile {
    public static var url: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[
            0]
        return base.appendingPathComponent("MeetingAssist", isDirectory: true)
            .appendingPathComponent("credentials.json")
    }()

    private static let lock = NSLock()

    /// nil when this server has no saved entry; an empty string is an explicitly cleared key.
    public static func load(scope: String, at file: URL = url) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return read(file)[scope]
    }

    public static func store(_ key: String, scope: String, at file: URL = url) throws {
        lock.lock()
        defer { lock.unlock() }
        var values = read(file)
        values[scope] = key
        let manager = FileManager.default
        let folder = file.deletingLastPathComponent()
        try manager.createDirectory(
            at: folder, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        let data = try JSONEncoder().encode(values)
        try data.write(to: file, options: [.atomic])
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    private static func read(_ file: URL) -> [String: String] {
        guard let data = try? Data(contentsOf: file),
            let values = try? JSONDecoder().decode([String: String].self, from: data)
        else { return [:] }
        return values
    }
}
