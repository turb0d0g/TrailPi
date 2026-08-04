//
//  NoctuaFanStatus.swift
//  SSHSwiftUIDemo
//

//
//  NoctuaFanStatus.swift
//  SSHSwiftUIDemo
//

import Foundation

struct NoctuaFanStatus: Decodable, Equatable {

    // MARK: - Primary telemetry

    let ok: Bool
    let rpm: Int

    let temperatureC: Double?

    let coreV: Double?
    let coreVoltage: Double?

    let undervoltNow: Bool
    let undervoltHistory: Bool

    let throttledRaw: String?
    let throttledHex: String?

    let mode: NoctuaMode

    let manualDuty: Int?
    let duty: Int?
    let dutyPercent: Int?

    let timestamp: String?
    let source: String?

    let errors: [String]

    // MARK: - Extended diagnostics

    /// Extended diagnostics returned by `fan_status.cgi`.
    ///
    /// Diagnostics decoding is isolated from the primary telemetry path.
    /// A malformed nested diagnostic field will produce `nil` diagnostics
    /// without causing the complete fan-status response to fail.
    let diagnostics: NoctuaFanDiagnostics?

    // MARK: - Coding keys

    enum CodingKeys: String, CodingKey {
        case ok
        case rpm

        case temperatureC

        case coreV
        case coreVoltage

        case undervoltNow
        case undervoltHistory

        case throttledRaw
        case throttledHex

        case mode

        case manualDuty
        case duty
        case dutyPercent

        case timestamp
        case source

        case errors
        case diagnostics
    }

    // MARK: - Decoder

    init(from decoder: Decoder) throws {
        let container = try decoder.container(
            keyedBy: CodingKeys.self
        )

        ok = container.decodeLossyBool(
            .ok,
            default: false
        )

        rpm = container.decodeLossyInt(
            .rpm,
            default: 0
        )

        temperatureC = container.decodeLossyDoubleIfPresent(
            .temperatureC
        )

        coreV = container.decodeLossyDoubleIfPresent(
            .coreV
        )

        coreVoltage = container.decodeLossyDoubleIfPresent(
            .coreVoltage
        )

        undervoltNow = container.decodeLossyBool(
            .undervoltNow,
            default: false
        )

        undervoltHistory = container.decodeLossyBool(
            .undervoltHistory,
            default: false
        )

        throttledRaw = container.decodeLossyStringIfPresent(
            .throttledRaw
        )

        throttledHex = container.decodeLossyStringIfPresent(
            .throttledHex
        )

        mode = Self.decodeMode(
            from: container
        )

        manualDuty = container.decodeLossyIntIfPresent(
            .manualDuty
        )

        duty = container.decodeLossyIntIfPresent(
            .duty
        )

        dutyPercent = container.decodeLossyIntIfPresent(
            .dutyPercent
        )

        timestamp = container.decodeLossyStringIfPresent(
            .timestamp
        )

        source = container.decodeLossyStringIfPresent(
            .source
        )

        errors = Self.decodeErrors(
            from: container
        )

        /*
         Diagnostics decoding is deliberately isolated.

         If a nested diagnostic model drifts away from the Pi JSON schema,
         primary telemetry still remains available.
         */
        diagnostics = Self.decodeDiagnostics(
            from: container
        )

        print(
            """
            [NoctuaFanStatus] ✅ decoded \
            ok=\(ok) \
            rpm=\(rpm) \
            temp=\(Self.format(temperatureC, decimals: 1)) \
            coreV=\(Self.format(effectiveCoreVoltage, decimals: 3)) \
            mode=\(mode.rawValue) \
            duty=\(effectiveDutyPercent.map(String.init) ?? "nil") \
            source=\(source ?? "nil") \
            errors=\(errors.count) \
            diagnosticsPresent=\(diagnostics != nil) \
            pwmChips=\(diagnostics?.pwmChips.count ?? 0) \
            gpioChips=\(diagnostics?.gpioChips.count ?? 0)
            """
        )
    }

    // MARK: - Effective values

    var effectiveCoreVoltage: Double? {
        coreV ?? coreVoltage
    }

    var effectiveDutyPercent: Int? {
        dutyPercent ?? duty ?? manualDuty
    }

    var effectiveThrottledValue: String? {
        throttledHex ?? throttledRaw
    }

    // MARK: - Diagnostics convenience values

    var hasDiagnostics: Bool {
        diagnostics != nil
    }

    var pwmChips: [String] {
        diagnostics?.pwmChips ?? []
    }

    var gpioChips: [String] {
        diagnostics?.gpioChips ?? []
    }

    // MARK: - Logging

    var dutyLogString: String {
        let effective = effectiveDutyPercent.map(String.init) ?? "nil"
        let manual = manualDuty.map(String.init) ?? "nil"
        let rawDuty = duty.map(String.init) ?? "nil"
        let percent = dutyPercent.map(String.init) ?? "nil"

        return """
        effective=\(effective) \
        duty=\(rawDuty) \
        dutyPercent=\(percent) \
        manualDuty=\(manual)
        """
    }

    var debugSummary: String {
        """
        ok=\(ok) \
        rpm=\(rpm) \
        temp=\(Self.format(temperatureC, decimals: 1)) \
        coreV=\(Self.format(effectiveCoreVoltage, decimals: 3)) \
        throttled=\(effectiveThrottledValue ?? "nil") \
        undervoltNow=\(undervoltNow) \
        undervoltHistory=\(undervoltHistory) \
        mode=\(mode.rawValue) \
        duty={\(dutyLogString)} \
        source=\(source ?? "nil") \
        errors=\(errors.count) \
        diagnosticsPresent=\(diagnostics != nil) \
        pwmChips=\(pwmChips) \
        gpioChips=\(gpioChips)
        """
    }

    // MARK: - Fault-tolerant decoding

    private static func decodeMode(
        from container: KeyedDecodingContainer<CodingKeys>
    ) -> NoctuaMode {
        /*
         First attempt the normal enum decoder.
         */
        do {
            if let decoded = try container.decodeIfPresent(
                NoctuaMode.self,
                forKey: .mode
            ) {
                return decoded
            }
        } catch {
            print(
                """
                [NoctuaFanStatus] ⚠️ typed mode decode failed \
                error=\(String(reflecting: error))
                """
            )
        }

        /*
         Fall back to a lossy string in case the CGI returns different
         capitalization or a value not yet represented by NoctuaMode.
         */
        guard let rawMode = container
            .decodeLossyStringIfPresent(.mode)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
              !rawMode.isEmpty else {
            return .unknown
        }

        return NoctuaMode(rawValue: rawMode) ?? .unknown
    }

    private static func decodeErrors(
        from container: KeyedDecodingContainer<CodingKeys>
    ) -> [String] {
        do {
            if let decoded = try container.decodeIfPresent(
                [String].self,
                forKey: .errors
            ) {
                return decoded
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
                [NoctuaFanStatus] ⚠️ errors array decode failed \
                error=\(String(reflecting: error))
                """
            )
        }

        /*
         Accept a single string as a compatibility fallback.
         */
        if let single = container.decodeLossyStringIfPresent(.errors) {
            let trimmed = single.trimmingCharacters(
                in: .whitespacesAndNewlines
            )

            if !trimmed.isEmpty {
                return [trimmed]
            }
        }

        return []
    }

    private static func decodeDiagnostics(
        from container: KeyedDecodingContainer<CodingKeys>
    ) -> NoctuaFanDiagnostics? {
        guard container.contains(.diagnostics) else {
            print(
                "[NoctuaFanStatus] diagnostics key absent"
            )

            return nil
        }

        do {
            let decoded = try container.decodeIfPresent(
                NoctuaFanDiagnostics.self,
                forKey: .diagnostics
            )

            guard let decoded else {
                print(
                    "[NoctuaFanStatus] diagnostics value is null"
                )

                return nil
            }

            print(
                """
                [NoctuaFanStatus] ✅ diagnostics decoded \
                pwmChips=\(decoded.pwmChips) \
                gpioChips=\(decoded.gpioChips)
                """
            )

            return decoded
        } catch {
            /*
             Do not throw from here. Primary fan telemetry must remain usable
             even when an extended diagnostics field changes on the Pi.
             */
            print(
                """
                [NoctuaFanStatus] ⚠️ diagnostics decode failed \
                codingPath=\(codingPathDescription(from: error)) \
                error=\(String(reflecting: error))
                """
            )

            return nil
        }
    }

    // MARK: - Formatting

    private static func format(
        _ value: Double?,
        decimals: Int
    ) -> String {
        guard let value else {
            return "nil"
        }

        return String(
            format: "%.\(decimals)f",
            value
        )
    }

    private static func codingPathDescription(
        from error: Error
    ) -> String {
        let codingPath: [CodingKey]

        switch error {
        case let DecodingError.typeMismatch(_, context):
            codingPath = context.codingPath

        case let DecodingError.valueNotFound(_, context):
            codingPath = context.codingPath

        case let DecodingError.keyNotFound(key, context):
            codingPath = context.codingPath + [key]

        case let DecodingError.dataCorrupted(context):
            codingPath = context.codingPath

        default:
            return "unknown"
        }

        guard !codingPath.isEmpty else {
            return "<root>"
        }

        return codingPath
            .map(\.stringValue)
            .joined(separator: ".")
    }
}
