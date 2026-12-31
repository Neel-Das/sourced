import Foundation
import Security

/// Where sign-ins and keys are kept. A protocol so tests don't need the Keychain.
protocol CredentialStore: Sendable {
    func read(_ item: CredentialItem) -> Data?
    func write(_ data: Data, to item: CredentialItem) throws
    func delete(_ item: CredentialItem)
}

enum CredentialItem: String, CaseIterable, Sendable {
    /// Names this phone to OpenAI. Random; says nothing about its owner.
    case hostID = "chatgpt.host"
    /// Every ChatGPT account that has registered Sourced, with any live tokens.
    case chatGPT = "chatgpt.accounts"
    /// A `SavedKey`. Named for when only Claude's worked.
    case apiKey = "claude.key"
}

/// This phone's Keychain. Items never sync and never move to another phone in
/// a backup.
struct Keychain: CredentialStore {
    struct Failure: Error { let status: OSStatus }

    var service = "com.sourced.app.ai"

    func read(_ item: CredentialItem) -> Data? {
        var query = query(item)
        query[kSecReturnData] = true
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess else { return nil }
        return found as? Data
    }

    func write(_ data: Data, to item: CredentialItem) throws {
        let values: [CFString: Any] = [
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        // Update first, so a rotated token replaces the old one in one step.
        var status = SecItemUpdate(query(item) as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query(item).merging(values) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    func delete(_ item: CredentialItem) {
        SecItemDelete(query(item) as CFDictionary)
    }

    private func query(_ item: CredentialItem) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword,
         kSecAttrService: service,
         kSecAttrAccount: item.rawValue]
    }
}

extension CredentialStore {
    /// The Keychain outlives the app, so a new install could otherwise find
    /// someone's old sign-in waiting. UserDefaults doesn't, which tells the two apart.
    func clearIfFreshInstall(_ defaults: UserDefaults) {
        let flag = "ai.installed"
        guard !defaults.bool(forKey: flag) else { return }
        CredentialItem.allCases.forEach(delete)
        defaults.set(true, forKey: flag)
    }
}
