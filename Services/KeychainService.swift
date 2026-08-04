//  KeychainService.swift
//  SSHSwiftUIDemo
//
//  Generic-password Keychain wrapper used for SSH credentials and X-Pi-Secret.
//  iOS 16+
//

import Foundation
import Security

enum KeychainService {

    // MARK: - Generic password API

    /// Looks up a UTF-8 password for an account. Returns nil when no item exists.
    static func password(account: String) throws -> String? {
        print("[KeychainService] password account=\(account)")

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)

        switch status {
        case errSecSuccess:
            guard let data = item as? Data,
                  let value = String(data: data, encoding: .utf8) else {
                throw KeychainServiceError.invalidUTF8(account: account)
            }
            return value

        case errSecItemNotFound:
            return nil

        default:
            throw KeychainServiceError.osStatus(operation: "read", account: account, status: status)
        }
    }

    /// Backward-compatible nonoptional load.
    static func loadPassword(account: String) throws -> String {
        print("[KeychainService] loadPassword account=\(account)")
        guard let value = try password(account: account) else {
            throw KeychainServiceError.itemNotFound(account: account)
        }
        return value
    }

    /// Saves or updates a UTF-8 password for an account.
    static func savePassword(account: String, password: String) throws {
        print("[KeychainService] savePassword account=\(account) length=\(password.utf8.count)")

        guard let passwordData = password.data(using: .utf8) else {
            throw KeychainServiceError.invalidUTF8(account: account)
        }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: account
        ]

        let attributes: [String: Any] = [
            kSecValueData as String: passwordData
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        switch updateStatus {
        case errSecSuccess:
            print("[KeychainService] updated account=\(account)")
            return

        case errSecItemNotFound:
            var addQuery = query
            addQuery[kSecValueData as String] = passwordData
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw KeychainServiceError.osStatus(operation: "add", account: account, status: addStatus)
            }
            print("[KeychainService] added account=\(account)")

        default:
            throw KeychainServiceError.osStatus(operation: "update", account: account, status: updateStatus)
        }
    }

    /// Deletes an account when present.
    static func delete(account: String) throws {
        print("[KeychainService] delete account=\(account)")

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrAccount as String: account
        ]

        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainServiceError.osStatus(operation: "delete", account: account, status: status)
        }
    }

    // MARK: - X-Pi-Secret API

    static func piSecretAccount(forHost host: String) -> String {
        "x-pi-secret@\(normalizedHost(host))"
    }

    static func piSecret(forHost host: String) throws -> String? {
        let account = piSecretAccount(forHost: host)
        guard let raw = try password(account: account) else {
            print("[KeychainService] piSecret missing account=\(account)")
            return nil
        }

        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else {
            print("[KeychainService] piSecret empty account=\(account)")
            return nil
        }

        print("[KeychainService] piSecret found account=\(account) length=\(value.utf8.count)")
        return value
    }

    static func savePiSecret(_ secret: String, forHost host: String) throws {
        let value = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else {
            throw KeychainServiceError.emptySecret(host: normalizedHost(host))
        }
        try savePassword(account: piSecretAccount(forHost: host), password: value)
    }

    static func deletePiSecret(forHost host: String) throws {
        try delete(account: piSecretAccount(forHost: host))
    }

    private static func normalizedHost(_ host: String) -> String {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let url = URL(string: trimmed), let parsedHost = url.host {
            return parsedHost.lowercased()
        }
        return trimmed
    }
}

enum KeychainServiceError: LocalizedError {
    case itemNotFound(account: String)
    case invalidUTF8(account: String)
    case emptySecret(host: String)
    case osStatus(operation: String, account: String, status: OSStatus)

    var errorDescription: String? {
        switch self {
        case .itemNotFound(let account):
            return "No Keychain item exists for account \(account)."
        case .invalidUTF8(let account):
            return "The Keychain value for \(account) is not valid UTF-8."
        case .emptySecret(let host):
            return "The X-Pi-Secret for \(host) cannot be empty."
        case .osStatus(let operation, let account, let status):
            let message = SecCopyErrorMessageString(status, nil) as String? ?? "Unknown Security framework error"
            return "Keychain \(operation) failed for \(account): \(message) (\(status))."
        }
    }
}
