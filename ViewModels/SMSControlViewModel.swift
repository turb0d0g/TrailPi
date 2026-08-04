//
//  SMSControlViewModel.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 8/2/26.
//


import Foundation
import MessageUI

@MainActor
final class SMSControlViewModel: ObservableObject {
    @Published var phoneNumber: String
    @Published var manualPIN = ""
    @Published var hmacSecret = ""

    @Published private(set) var pendingBody = ""
    @Published private(set) var isShowingComposer = false
    @Published private(set) var lastResult =
        "No command sent yet."
    @Published private(set) var lastCommand:
        HairPiSMSCommand?

    @Published var errorMessage: String?

    let device: Device

    init(device: Device) {
        self.device = device
        self.phoneNumber =
            device.smsPhoneNumber ?? ""

        HairPiSMSLog.info(
            "SMS VM init device=\(device.name) " +
            "id=\(device.id) " +
            "phone=\(HairPiSMSLog.redactedPhone(phoneNumber))"
        )

        do {
            hmacSecret =
                try HairPiSMSKeychain.loadSecret(
                    for: device.id
                ) ?? ""

            HairPiSMSLog.info(
                "SMS VM secret loaded " +
                "\(HairPiSMSLog.secretFingerprint(hmacSecret))"
            )
        } catch {
            HairPiSMSLog.error(
                "SMS VM secret load failed error=\(error)"
            )
            errorMessage = error.localizedDescription
        }
    }

    var sanitizedPhoneNumber: String {
        let allowed = CharacterSet(
            charactersIn: "+0123456789"
        )

        let normalized = phoneNumber
            .unicodeScalars
            .filter { allowed.contains($0) }
            .map(String.init)
            .joined()

        let digits = normalized.filter(\.isNumber)

        let result: String

        if digits.count == 10 {
            result = "+1\(digits)"
        } else if digits.count == 11,
                  digits.first == "1" {
            result = "+\(digits)"
        } else {
            result = normalized.hasPrefix("+")
                ? normalized
                : "+\(digits)"
        }

        HairPiSMSLog.info(
            "SMS phone normalized " +
            "input=\(HairPiSMSLog.redactedPhone(phoneNumber)) " +
            "output=\(HairPiSMSLog.redactedPhone(result))"
        )

        return result
    }

    func saveHMACSecret() {
        HairPiSMSLog.info(
            "Save HMAC requested " +
            "secret=\(HairPiSMSLog.secretFingerprint(hmacSecret))"
        )

        do {
            try HairPiSMSKeychain.saveSecret(
                hmacSecret,
                for: device.id
            )

            lastResult =
                "HMAC secret saved in Keychain."

            HairPiSMSLog.info(
                "Save HMAC completed"
            )
        } catch {
            HairPiSMSLog.error(
                "Save HMAC failed error=\(error)"
            )
            errorMessage = error.localizedDescription
        }
    }

    func prepare(
        command: HairPiSMSCommand
    ) {
        HairPiSMSLog.info(
            "Prepare command requested " +
            "command=\(command.rawValue) " +
            "requiresHMAC=\(command.requiresHMAC)"
        )

        let recipient = sanitizedPhoneNumber

        guard !recipient.isEmpty,
              recipient != "+" else {
            HairPiSMSLog.error(
                "Prepare command rejected: missing phone"
            )
            errorMessage =
                "Configure the EC25 SIM phone number."
            return
        }

        let canSend =
            MFMessageComposeViewController.canSendText()

        HairPiSMSLog.info(
            "Device SMS capability=\(canSend)"
        )

        guard canSend else {
            errorMessage =
                "This device cannot currently send SMS."
            return
        }

        if command.requiresHMAC {
            prepareHMACCommand(command)
        } else {
            prepareManualCommand(command)
        }
    }

    func dismissComposer() {
        HairPiSMSLog.info(
            "Composer dismissal requested"
        )
        isShowingComposer = false
    }

    func handleComposerResult(
        _ result: MessageComposeResult
    ) {
        HairPiSMSLog.info(
            "Handling composer result=\(result.rawValue)"
        )

        switch result {
        case .sent:
            lastResult =
                "Command handed to the cellular messaging service."

        case .cancelled:
            lastResult =
                "Command cancelled."

        case .failed:
            lastResult =
                "Messages reported a send failure."

        @unknown default:
            lastResult =
                "Unknown Messages result \(result.rawValue)."
        }

        isShowingComposer = false

        HairPiSMSLog.info(
            "Composer result handled text=\(lastResult)"
        )
    }

    private func prepareManualCommand(
        _ command: HairPiSMSCommand
    ) {
        let pin = manualPIN.trimmingCharacters(
            in: .whitespacesAndNewlines
        )

        HairPiSMSLog.info(
            "Preparing manual command=\(command.rawValue) " +
            "pinLength=\(pin.count)"
        )

        guard pin.count >= 6,
              pin.count <= 12,
              pin.allSatisfy(\.isNumber) else {
            HairPiSMSLog.error(
                "Manual command rejected: invalid PIN"
            )
            errorMessage =
                "Enter the 6–12 digit SMS command PIN."
            return
        }

        pendingBody =
            "HP \(pin) \(command.manualText)"

        lastCommand = command
        isShowingComposer = true

        HairPiSMSLog.info(
            "Manual command prepared " +
            "command=\(command.rawValue) " +
            "bodyLength=\(pendingBody.count)"
        )
    }

    private func prepareHMACCommand(
        _ command: HairPiSMSCommand
    ) {
        let secret = hmacSecret.trimmingCharacters(
            in: .whitespacesAndNewlines
        )

        HairPiSMSLog.info(
            "Preparing HMAC command=\(command.rawValue) " +
            "secret=\(HairPiSMSLog.secretFingerprint(secret))"
        )

        guard secret.utf8.count >= 32 else {
            HairPiSMSLog.error(
                "HMAC command rejected: secret too short"
            )
            errorMessage =
                "Enter the HMAC secret generated by the Pi installer."
            return
        }

        do {
            try HairPiSMSKeychain.saveSecret(
                secret,
                for: device.id
            )
        } catch {
            HairPiSMSLog.error(
                "HMAC command rejected: " +
                "Keychain save failed error=\(error)"
            )
            errorMessage = error.localizedDescription
            return
        }

        let signed =
            HairPiSMSCommandSigner.sign(
                command: command,
                secret: secret
            )

        pendingBody = signed.messageBody
        lastCommand = command
        isShowingComposer = true

        HairPiSMSLog.info(
            "HMAC command prepared " +
            "command=\(command.rawValue) " +
            "bodyLength=\(pendingBody.count)"
        )
    }
}
