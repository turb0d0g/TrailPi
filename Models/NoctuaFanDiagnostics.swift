//
//  NoctuaFanDiagnostics.swift
//  SSHSwiftUIDemo
//
//
//
//  NoctuaFanDiagnostics.swift
//  SSHSwiftUIDemo
//

import Foundation

struct NoctuaFanDiagnostics: Decodable, Equatable {

    // MARK: - Process information

    let user: String?
    let effectiveUID: Int?

    // MARK: - Executable and state paths

    let vcgencmdPath: String?
    let rpmHelper: String?

    let pwmHelper: String?
    let pwmHelperExists: Bool?

    let modeFile: String?
    let dutyFile: String?

    // MARK: - GPIO configuration

    let tachGPIO: Int?
    let pwmGPIO: Int?

    let rpmWindowSeconds: Double?
    let pulsesPerRev: Int?

    // MARK: - Linux device interfaces

    let pwmChips: [String]
    let gpioChips: [String]

    // MARK: - Nested diagnostics

    let rpmDiagnostics: NoctuaRPMDiagnostics?
    let pwmDiagnostics: NoctuaPWMDiagnostics?

    // MARK: - Coding keys

    enum CodingKeys: String, CodingKey {
        case user
        case effectiveUID

        case vcgencmdPath
        case rpmHelper

        case pwmHelper
        case pwmHelperExists

        case modeFile
        case dutyFile

        case tachGPIO
        case pwmGPIO

        case rpmWindowSeconds
        case pulsesPerRev

        case pwmChips
        case gpioChips

        case rpmDiagnostics
        case pwmDiagnostics
    }

    // MARK: - Decoder

    init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )

        user = container.decodeLossyStringIfPresent(
            .user
        )

        effectiveUID = container.decodeLossyIntIfPresent(
            .effectiveUID
        )

        vcgencmdPath = container.decodeLossyStringIfPresent(
            .vcgencmdPath
        )

        rpmHelper = container.decodeLossyStringIfPresent(
            .rpmHelper
        )

        pwmHelper = container.decodeLossyStringIfPresent(
            .pwmHelper
        )

        pwmHelperExists = container.decodeLossyBoolIfPresent(
            .pwmHelperExists
        )

        modeFile = container.decodeLossyStringIfPresent(
            .modeFile
        )

        dutyFile = container.decodeLossyStringIfPresent(
            .dutyFile
        )

        tachGPIO = container.decodeLossyIntIfPresent(
            .tachGPIO
        )

        pwmGPIO = container.decodeLossyIntIfPresent(
            .pwmGPIO
        )

        rpmWindowSeconds = container.decodeLossyDoubleIfPresent(
            .rpmWindowSeconds
        )

        pulsesPerRev = container.decodeLossyIntIfPresent(
            .pulsesPerRev
        )

        pwmChips = Self.decodeStringArray(
            container: container,
            key: .pwmChips
        )

        gpioChips = Self.decodeStringArray(
            container: container,
            key: .gpioChips
        )

        rpmDiagnostics = Self.decodeRPMDiagnostics(
            container: container
        )

        pwmDiagnostics = Self.decodePWMDiagnostics(
            container: container
        )

        let uidText: String

        if let effectiveUID {
            uidText = String(effectiveUID)
        } else {
            uidText = "nil"
        }

        let tachText: String

        if let effectiveTachGPIO {
            tachText = String(effectiveTachGPIO)
        } else {
            tachText = "nil"
        }

        let pwmText: String

        if let effectivePWMGPIO {
            pwmText = String(effectivePWMGPIO)
        } else {
            pwmText = "nil"
        }

        let pulseText: String

        if let pulsesPerRev {
            pulseText = String(pulsesPerRev)
        } else {
            pulseText = "nil"
        }

        print(
            """
            [NoctuaFanDiagnostics] ✅ decoded \
            user=\(user ?? "nil") \
            effectiveUID=\(uidText) \
            vcgencmdPath=\(vcgencmdPath ?? "nil") \
            rpmHelper=\(rpmHelper ?? "nil") \
            tachGPIO=\(tachText) \
            pwmGPIO=\(pwmText) \
            pulsesPerRev=\(pulseText) \
            pwmChips=\(pwmChips.joined(separator: ",")) \
            gpioChips=\(gpioChips.joined(separator: ",")) \
            rpmDiagnosticsPresent=\(rpmDiagnostics != nil) \
            pwmDiagnosticsPresent=\(pwmDiagnostics != nil)
            """
        )
    }

    // MARK: - Effective values

    var effectivePWMGPIO: Int? {
        if let pwmGPIO {
            return pwmGPIO
        }

        return pwmDiagnostics?.pwmGPIO
    }

    var effectiveTachGPIO: Int? {
        if let tachGPIO {
            return tachGPIO
        }

        return rpmDiagnostics?.tachGPIO
    }

    // MARK: - Synthesized inputs

    var synthesizedFanInputs: NoctuaFanInputs? {
        let resolvedPWMGPIO = effectivePWMGPIO
        let resolvedTachGPIO = effectiveTachGPIO

        guard resolvedPWMGPIO != nil ||
              resolvedTachGPIO != nil ||
              pulsesPerRev != nil else {
            return nil
        }

        return NoctuaFanInputs(
            pwmGPIO: resolvedPWMGPIO,
            tachGPIO: resolvedTachGPIO,
            pulsesPerRev: pulsesPerRev,
            pullup: nil,
            fanModel: "Noctua 5V PWM"
        )
    }

    // MARK: - Chip state

    var hasPWMChips: Bool {
        !pwmChips.isEmpty
    }

    var hasGPIOChips: Bool {
        !gpioChips.isEmpty
    }

    var hasAnyChipDiagnostics: Bool {
        hasPWMChips || hasGPIOChips
    }

    // MARK: - String summary used by FanDiagnosticsPanel

    var debugSummary: String {
        var lines: [String] = []

        lines.append("User: \(user ?? "unknown")")

        if let effectiveUID {
            lines.append("Effective UID: \(effectiveUID)")
        } else {
            lines.append("Effective UID: unavailable")
        }

        lines.append(
            "vcgencmd: \(vcgencmdPath ?? "unavailable")"
        )

        lines.append(
            "RPM Helper: \(rpmHelper ?? "unavailable")"
        )

        lines.append(
            "PWM Helper: \(pwmHelper ?? "unavailable")"
        )

        if let pwmHelperExists {
            lines.append(
                "PWM Helper Exists: \(pwmHelperExists ? "yes" : "no")"
            )
        }

        if let modeFile {
            lines.append("Mode File: \(modeFile)")
        }

        if let dutyFile {
            lines.append("Duty File: \(dutyFile)")
        }

        if let effectiveTachGPIO {
            lines.append("Tach GPIO: BCM \(effectiveTachGPIO)")
        } else {
            lines.append("Tach GPIO: unavailable")
        }

        if let effectivePWMGPIO {
            lines.append("PWM GPIO: BCM \(effectivePWMGPIO)")
        } else {
            lines.append("PWM GPIO: unavailable")
        }

        if let rpmWindowSeconds {
            lines.append(
                String(
                    format: "RPM Window: %.2f seconds",
                    rpmWindowSeconds
                )
            )
        } else {
            lines.append("RPM Window: unavailable")
        }

        if let pulsesPerRev {
            lines.append("Pulses / Revolution: \(pulsesPerRev)")
        } else {
            lines.append("Pulses / Revolution: unavailable")
        }

        lines.append("")
        lines.append("PWM Chips:")

        if pwmChips.isEmpty {
            lines.append("  none detected")
        } else {
            for chip in pwmChips {
                lines.append("  \(chip)")
            }
        }

        lines.append("")
        lines.append("GPIO Chips:")

        if gpioChips.isEmpty {
            lines.append("  none detected")
        } else {
            for chip in gpioChips {
                lines.append("  \(chip)")
            }
        }

        lines.append("")
        lines.append(
            "RPM Diagnostics: \(rpmDiagnostics == nil ? "unavailable" : "present")"
        )

        lines.append(
            "PWM Diagnostics: \(pwmDiagnostics == nil ? "unavailable" : "present")"
        )

        return lines.joined(separator: "\n")
    }

    // MARK: - Fault-tolerant array decoding

    private static func decodeStringArray(
        container: KeyedDecodingContainer<CodingKeys>,
        key: CodingKeys
    ) -> [String] {
        do {
            if let values = try container.decodeIfPresent(
                [String].self,
                forKey: key
            ) {
                return values
                    .map {
                        $0.trimmingCharacters(
                            in: .whitespacesAndNewlines
                        )
                    }
                    .filter { !$0.isEmpty }
            }
        } catch {
            print(
                """
                [NoctuaFanDiagnostics] ⚠️ \
                \(key.stringValue) array decode failed \
                error=\(String(reflecting: error))
                """
            )
        }

        if let singleValue =
            container.decodeLossyStringIfPresent(key) {

            let trimmed = singleValue.trimmingCharacters(
                in: .whitespacesAndNewlines
            )

            if !trimmed.isEmpty {
                return [trimmed]
            }
        }

        return []
    }

    // MARK: - Fault-tolerant nested decoding

    private static func decodeRPMDiagnostics(
        container: KeyedDecodingContainer<CodingKeys>
    ) -> NoctuaRPMDiagnostics? {
        guard container.contains(.rpmDiagnostics) else {
            return nil
        }

        do {
            let value: NoctuaRPMDiagnostics? =
                try container.decodeIfPresent(
                    NoctuaRPMDiagnostics.self,
                    forKey: .rpmDiagnostics
                )

            return value
        } catch {
            print(
                """
                [NoctuaFanDiagnostics] ⚠️ \
                rpmDiagnostics decode failed \
                error=\(String(reflecting: error))
                """
            )

            return nil
        }
    }

    private static func decodePWMDiagnostics(
        container: KeyedDecodingContainer<CodingKeys>
    ) -> NoctuaPWMDiagnostics? {
        guard container.contains(.pwmDiagnostics) else {
            return nil
        }

        do {
            let value: NoctuaPWMDiagnostics? =
                try container.decodeIfPresent(
                    NoctuaPWMDiagnostics.self,
                    forKey: .pwmDiagnostics
                )

            return value
        } catch {
            print(
                """
                [NoctuaFanDiagnostics] ⚠️ \
                pwmDiagnostics decode failed \
                error=\(String(reflecting: error))
                """
            )

            return nil
        }
    }
}
