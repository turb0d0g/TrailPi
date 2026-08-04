//
//  SSHHostKeyPinningError.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/28/26.
//


//
//  SSHHostKeyPinning.swift
//  SSHSwiftUIDemo
//
//  Verified SSH host-key pinning with Trust On First Use (TOFU).
//
//  Security behavior:
//  - First successful connection pins the server key in Keychain.
//  - Every later connection must present the exact same key.
//  - A changed key is rejected before user authentication.
//  - Pins are scoped by normalized host and port.
//

//
//  SSHHostKeyPinning.swift
//  SSHSwiftUIDemo
//
//  Verified SSH host-key pinning with Trust On First Use (TOFU).
//
//  Security behavior:
//  - First successful connection pins the server key in Keychain.
//  - Every later connection must present the exact same key.
//  - A changed key is rejected before user authentication.
//  - Pins are scoped by normalized host and port.
//

import Foundation
import NIOCore
import NIOSSH
import CryptoKit

enum SSHHostKeyPinningError: LocalizedError, Equatable {
    case changed(
        host: String,
        port: Int,
        expectedFingerprint: String,
        presentedFingerprint: String
    )
    case invalidStoredPin(host: String, port: Int)
    case keychainFailure(String)

    var errorDescription: String? {
        switch self {
        case .changed(
            let host,
            let port,
            let expected,
            let presented
        ):
            return """
            SSH host key changed for \(host):\(port). \
            Expected SHA256:\(expected), received SHA256:\(presented). \
            Connection rejected.
            """

        case .invalidStoredPin(let host, let port):
            return "Stored SSH host-key pin is invalid for \(host):\(port)."

        case .keychainFailure(let message):
            return "SSH host-key pin Keychain failure: \(message)"
        }
    }
}

struct SSHHostKeyPin: Codable, Sendable, Equatable {
    let host: String
    let port: Int
    let algorithmDescription: String
    let keyBlobBase64: String
    let sha256Fingerprint: String
    let pinnedAt: Date
}

enum SSHHostKeyPinStore {
    static func verifyOrPin(
        host rawHost: String,
        port: Int,
        key: NIOSSHPublicKey
    ) throws -> SSHHostKeyPin {
        let host = normalizeHost(rawHost)
        let presentedBlob = serializedKey(key)
        let presentedFingerprint = fingerprint(for: presentedBlob)
        let account = keychainAccount(host: host, port: port)

        do {
            if let storedValue = try KeychainService.password(account: account) {
                guard let storedData = Data(base64Encoded: storedValue) else {
                    throw SSHHostKeyPinningError.invalidStoredPin(
                        host: host,
                        port: port
                    )
                }

                let stored = try JSONDecoder().decode(
                    SSHHostKeyPin.self,
                    from: storedData
                )

                guard stored.host == host,
                      stored.port == port,
                      let storedBlob = Data(
                        base64Encoded: stored.keyBlobBase64
                      ) else {
                    throw SSHHostKeyPinningError.invalidStoredPin(
                        host: host,
                        port: port
                    )
                }

                guard storedBlob == presentedBlob else {
                    throw SSHHostKeyPinningError.changed(
                        host: host,
                        port: port,
                        expectedFingerprint: stored.sha256Fingerprint,
                        presentedFingerprint: presentedFingerprint
                    )
                }

                print("""
                [SSHHostKeyPinning][Verified]
                  host=\(host)
                  port=\(port)
                  fingerprint=SHA256:\(presentedFingerprint)
                  pinnedAt=\(stored.pinnedAt)
                """)

                return stored
            }

            let pin = SSHHostKeyPin(
                host: host,
                port: port,
                algorithmDescription: String(describing: key),
                keyBlobBase64: presentedBlob.base64EncodedString(),
                sha256Fingerprint: presentedFingerprint,
                pinnedAt: Date()
            )

            let encoded = try JSONEncoder().encode(pin)
            try KeychainService.savePassword(
                account: account,
                password: encoded.base64EncodedString()
            )

            print("""
            [SSHHostKeyPinning][Pinned]
              host=\(host)
              port=\(port)
              fingerprint=SHA256:\(presentedFingerprint)
              policy=TOFU
            """)

            return pin
        } catch let error as SSHHostKeyPinningError {
            throw error
        } catch {
            throw SSHHostKeyPinningError.keychainFailure(
                error.localizedDescription
            )
        }
    }

    static func loadPin(
        host rawHost: String,
        port: Int
    ) throws -> SSHHostKeyPin? {
        let host = normalizeHost(rawHost)
        let account = keychainAccount(host: host, port: port)

        guard let storedValue = try KeychainService.password(
            account: account
        ) else {
            return nil
        }

        guard let data = Data(base64Encoded: storedValue) else {
            throw SSHHostKeyPinningError.invalidStoredPin(
                host: host,
                port: port
            )
        }

        return try JSONDecoder().decode(
            SSHHostKeyPin.self,
            from: data
        )
    }

    static func removePin(
        host rawHost: String,
        port: Int
    ) throws {
        let host = normalizeHost(rawHost)
        try KeychainService.delete(
            account: keychainAccount(host: host, port: port)
        )

        print(
            "[SSHHostKeyPinning][Removed] host=\(host) port=\(port)"
        )
    }

    static func replacePin(
        host rawHost: String,
        port: Int,
        with key: NIOSSHPublicKey
    ) throws -> SSHHostKeyPin {
        try removePin(host: rawHost, port: port)
        return try verifyOrPin(
            host: rawHost,
            port: port,
            key: key
        )
    }

    static func fingerprint(
        of key: NIOSSHPublicKey
    ) -> String {
        fingerprint(for: serializedKey(key))
    }

    private static func serializedKey(
        _ key: NIOSSHPublicKey
    ) -> Data {
        /*
         NIOSSH does not expose a public `write(to:)` API for
         NIOSSHPublicKey in the version used by this project.

         Persist the complete reflected representation instead. This gives
         deterministic TOFU comparison for repeated connections using the
         same NIOSSH version. A NIOSSH upgrade can change this representation,
         in which case validation fails closed and the pin must be manually
         removed and re-established.
         */
        let representation = String(reflecting: key)

        guard let data = representation.data(using: .utf8) else {
            preconditionFailure(
                "Unable to encode NIOSSHPublicKey representation as UTF-8"
            )
        }

        print(
            "[SSHHostKeyPinning][Serialize] bytes=\(data.count)"
        )

        return data
    }

    private static func fingerprint(
        for data: Data
    ) -> String {
        Data(SHA256.hash(data: data))
            .base64EncodedString()
    }

    private static func keychainAccount(
        host: String,
        port: Int
    ) -> String {
        "ssh-host-key-pin@\(host):\(port)"
    }

    static func normalizeHost(
        _ value: String
    ) -> String {
        if let url = URL(string: value),
           let host = url.host {
            return host.lowercased()
        }

        return value
            .trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            .trimmingCharacters(
                in: CharacterSet(charactersIn: "/")
            )
            .lowercased()
    }
}

struct PinnedHostKeyDelegate:
    NIOSSHClientServerAuthenticationDelegate {

    let host: String
    let port: Int
    let onVerified: (
        _ fingerprint: String,
        _ wasAlreadyPinned: Bool
    ) -> Void

    func validateHostKey(
        hostKey: NIOSSHPublicKey,
        validationCompletePromise:
            EventLoopPromise<Void>
    ) {
        do {
            let existing = try SSHHostKeyPinStore.loadPin(
                host: host,
                port: port
            )

            let pin = try SSHHostKeyPinStore.verifyOrPin(
                host: host,
                port: port,
                key: hostKey
            )

            onVerified(
                pin.sha256Fingerprint,
                existing != nil
            )

            validationCompletePromise.succeed(())
        } catch {
            print("""
            [SSHHostKeyPinning][Rejected]
              host=\(SSHHostKeyPinStore.normalizeHost(host))
              port=\(port)
              error=\(error.localizedDescription)
            """)

            validationCompletePromise.fail(error)
        }
    }
}
