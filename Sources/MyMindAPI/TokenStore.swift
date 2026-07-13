import Foundation
import Security

/// Somewhere to keep the Surreal JWT. Abstracted so reducers and middleware can be
/// tested against an in-memory store without touching the Keychain.
public protocol TokenStore: Sendable {
    func token() -> String?
    func store(_ token: String) throws
    func clear() throws
}

public enum TokenStoreError: Error, Equatable {
    case keychain(OSStatus)
}

/// The real one: a generic password item in the Keychain.
///
/// `kSecAttrAccessibleAfterFirstUnlock` — the token must survive a cold launch so
/// the session restores without a re-login, but it is never readable while the
/// device is locked.
public struct KeychainTokenStore: TokenStore {
    private let service: String
    private let account: String

    public init(service: String = "com.mymind.api", account: String = "surreal-jwt") {
        self.service = service
        self.account = account
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    public func token() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data
        else { return nil }

        return String(data: data, encoding: .utf8)
    }

    public func store(_ token: String) throws {
        let data = Data(token.utf8)

        // Upsert: update in place if present, otherwise add.
        let updated = SecItemUpdate(
            baseQuery as CFDictionary,
            [kSecValueData as String: data] as CFDictionary
        )
        if updated == errSecSuccess { return }

        guard updated == errSecItemNotFound else { throw TokenStoreError.keychain(updated) }

        var insert = baseQuery
        insert[kSecValueData as String] = data
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock

        let added = SecItemAdd(insert as CFDictionary, nil)
        guard added == errSecSuccess else { throw TokenStoreError.keychain(added) }
    }

    public func clear() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw TokenStoreError.keychain(status)
        }
    }
}

/// Test double. Also the store a signed-out app can hold without ceremony.
public final class InMemoryTokenStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?

    public init(token: String? = nil) { self.value = token }

    public func token() -> String? {
        lock.withLock { value }
    }

    public func store(_ token: String) throws {
        lock.withLock { value = token }
    }

    public func clear() throws {
        lock.withLock { value = nil }
    }
}
