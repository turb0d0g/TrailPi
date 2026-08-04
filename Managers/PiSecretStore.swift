//
//  PiSecretStoreError.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/18/26.
//


//
//  PiSecretStore.swift
//  SSHSwiftUIDemo
//
//  Stable UUID-based Keychain storage for the per-device HairPi CGI secret.
//  iOS 16+
//

//
//  PiSecretStore.swift
//  SSHSwiftUIDemo
//
//  Host-scoped Pi secret persistence backed by Keychain.
//  iOS 16+
//

import CryptoKit
import Foundation
import Security

extension Notification.Name {
    /// Posted after a Pi secret is saved or deleted.
    /// `object` is the normalized host string.
    static let piSecretDidChange = Notification.Name("PiSecretDidChange")
}

enum PiSecretStoreError: LocalizedError, Equatable {
    case missingHost(String)
    case emptySecret
    case secretTooShort(minimum: Int)
    case secretTooLong(maximum: Int)
    case secretContainsNewline
    case randomGenerationFailed(OSStatus)

    var errorDescription: String? {
        switch self {
        case .missingHost(let value):
            return "The Pi web endpoint has no valid host: \(value)"
        case .emptySecret:
            return "The Pi secret cannot be empty."
        case .secretTooShort(let minimum):
            return "The Pi secret must contain at least \(minimum) characters."
        case .secretTooLong(let maximum):
            return "The Pi secret cannot exceed \(maximum) characters."
        case .secretContainsNewline:
            return "The Pi secret cannot contain line breaks."
        case .randomGenerationFailed(let status):
            return "Secure random generation failed with OSStatus \(status)."
        }
    }
}

enum PiSecretStore {
    static let accountPrefix = "x-pi-secret@"
    static let minimumLength = 16
    static let maximumLength = 512

    static func normalizedHost(for baseURL: URL) throws -> String {
        guard let rawHost = baseURL.host?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !rawHost.isEmpty else {
            throw PiSecretStoreError.missingHost(baseURL.absoluteString)
        }

        return rawHost.lowercased()
    }

    static func account(for baseURL: URL) throws -> String {
        accountPrefix + (try normalizedHost(for: baseURL))
    }

    static func load(for baseURL: URL) throws -> String? {
        let account = try account(for: baseURL)
        let value = try KeychainService.password(account: account)

        print(
            "[PiSecretStore] LOAD account=\(account) " +
            "present=\(value != nil) length=\(value?.count ?? 0)"
        )

        return value
    }

    static func save(_ rawSecret: String, for baseURL: URL) throws {
        let secret = try validated(rawSecret)
        let account = try account(for: baseURL)

        try KeychainService.savePassword(account: account, password: secret)

        print(
            "[PiSecretStore] SAVE account=\(account) " +
            "length=\(secret.count) fingerprint=\(fingerprint(secret))"
        )
    }

    static func delete(for baseURL: URL) throws {
        let account = try account(for: baseURL)
        try KeychainService.delete(account: account)
        print("[PiSecretStore] DELETE account=\(account)")
    }

    static func validated(_ rawSecret: String) throws -> String {
        let secret = rawSecret.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !secret.isEmpty else {
            throw PiSecretStoreError.emptySecret
        }
        guard secret.count >= minimumLength else {
            throw PiSecretStoreError.secretTooShort(minimum: minimumLength)
        }
        guard secret.count <= maximumLength else {
            throw PiSecretStoreError.secretTooLong(maximum: maximumLength)
        }
        guard !secret.contains("\n"), !secret.contains("\r") else {
            throw PiSecretStoreError.secretContainsNewline
        }

        return secret
    }

    /// Generates a URL/header-safe 256-bit secret without punctuation that commonly
    /// causes shell quoting mistakes.
    static func generate() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = bytes.withUnsafeMutableBytes { buffer in
            guard let baseAddress = buffer.baseAddress else {
                return errSecParam
            }
            return SecRandomCopyBytes(
                kSecRandomDefault,
                buffer.count,
                baseAddress
            )
        }

        guard status == errSecSuccess else {
            throw PiSecretStoreError.randomGenerationFailed(status)
        }

        let secret = Data(bytes)
            .base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")

        print(
            "[PiSecretStore] GENERATE length=\(secret.count) " +
            "fingerprint=\(fingerprint(secret))"
        )

        return secret
    }

    static func fingerprint(_ secret: String) -> String {
        let digest = SHA256.hash(data: Data(secret.utf8))
        return digest.prefix(6).map { String(format: "%02x", $0) }.joined()
    }
}
