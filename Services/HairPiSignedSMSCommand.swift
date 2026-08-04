//
//  HairPiSignedSMSCommand.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 8/2/26.
//


import CryptoKit
import Foundation

struct HairPiSignedSMSCommand {
    let timestamp: Int64
    let nonce: String
    let command: HairPiSMSCommand
    let signature: String

    var canonicalPayload: String {
        "HP1|\(timestamp)|\(nonce)|\(command.rawValue)"
    }

    var messageBody: String {
        "\(canonicalPayload)|\(signature)"
    }
}

enum HairPiSMSCommandSigner {
    static func sign(
        command: HairPiSMSCommand,
        secret: String,
        date: Date = Date()
    ) -> HairPiSignedSMSCommand {
        let timestamp = Int64(
            date.timeIntervalSince1970
        )

        let nonce = String(
            UUID()
                .uuidString
                .replacingOccurrences(of: "-", with: "")
                .lowercased()
                .prefix(16)
        )

        let canonical = [
            "HP1",
            String(timestamp),
            nonce,
            command.rawValue
        ]
        .joined(separator: "|")

        HairPiSMSLog.info(
            "Signing command=\(command.rawValue) " +
            "timestamp=\(timestamp) nonce=\(nonce) " +
            "secret=\(HairPiSMSLog.secretFingerprint(secret))"
        )

        let key = SymmetricKey(
            data: Data(secret.utf8)
        )

        let authenticationCode =
            HMAC<SHA256>.authenticationCode(
                for: Data(canonical.utf8),
                using: key
            )

        let fullSignature = authenticationCode
            .map { String(format: "%02x", $0) }
            .joined()

        let signature = String(
            fullSignature.prefix(32)
        )

        HairPiSMSLog.info(
            "Signed command generated command=\(command.rawValue) " +
            "signature=\(signature.prefix(6))…\(signature.suffix(6))"
        )

        return HairPiSignedSMSCommand(
            timestamp: timestamp,
            nonce: nonce,
            command: command,
            signature: signature
        )
    }
}
