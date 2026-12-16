import Foundation

/// Settings for the person publishing Study Helper.
enum AppConfig {
    /// Accounts (sign in with email) use a free Supabase project. See accounts/README.md.
    /// Both values are meant to be public: what protects each person's data is the
    /// row-level security set up by accounts/setup.sql, not keeping these secret.
    /// Leave them blank to turn accounts off.
    static let supabaseURL = ""      // e.g. "https://abcdefghijkl.supabase.co"
    static let supabaseAnonKey = ""  // the project's "anon" / "publishable" key

    static var accountsEnabled: Bool {
        supabaseURL.hasPrefix("https://") && !supabaseAnonKey.isEmpty
    }

    /// Longest text sent to the AI in one go (keeps requests small and cheap).
    static let maxInputCharacters = 60_000
}

/// Small wrapper around the macOS Keychain for secrets (API key, sign-in token).
enum Keychain {
    private static let service = "StudyHelper"

    static func get(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let value = String(data: data, encoding: .utf8), !value.isEmpty
        else { return nil }
        return value
    }

    /// Saves `value`, or deletes the item when `value` is nil or empty.
    static func set(_ account: String, _ value: String?) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard let value, !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        // Never synced to other devices or included in unencrypted backups.
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
}

extension String {
    /// One line, no control characters, at most `limit` characters: safe for titles and names.
    func cleanedName(limit: Int = 60) -> String {
        let oneLine = components(separatedBy: .newlines).joined(separator: " ")
        let filtered = String(oneLine.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
        let trimmed = filtered.trimmingCharacters(in: .whitespaces)
        return trimmed.count > limit ? String(trimmed.prefix(limit)) + "…" : trimmed
    }

    /// Splits text into pieces of at most `size` characters, at line breaks where possible.
    func chunks(of size: Int) -> [String] {
        var parts: [String] = []
        var current = ""
        for line in components(separatedBy: "\n") {
            if !current.isEmpty && current.count + line.count + 1 > size {
                parts.append(current)
                current = ""
            }
            var rest = Substring(line)
            while rest.count > size {
                parts.append(String(rest.prefix(size)))
                rest = rest.dropFirst(size)
            }
            current += (current.isEmpty ? "" : "\n") + String(rest)
        }
        if !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { parts.append(current) }
        return parts
    }
}
