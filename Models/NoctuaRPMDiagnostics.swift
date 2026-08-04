
//
//  NoctuaRPMDiagnostics.swift
//  SSHSwiftUIDemo
//

import Foundation

struct NoctuaRPMDiagnostics: Decodable, Equatable {
    let ok: Bool?
    let rpm: Int?
    let tachGPIO: Int?
    let pulses: Int?
    let changes: Int?
    let high: Int?
    let low: Int?
    let elapsed: Double?

    enum CodingKeys: String, CodingKey {
        case ok
        case rpm
        case tachGPIO
        case pulses
        case changes
        case high
        case low
        case elapsed
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)

        self.ok = c.decodeLossyBoolIfPresent(CodingKeys.ok)
        self.rpm = c.decodeLossyIntIfPresent(CodingKeys.rpm)
        self.tachGPIO = c.decodeLossyIntIfPresent(CodingKeys.tachGPIO)
        self.pulses = c.decodeLossyIntIfPresent(CodingKeys.pulses)
        self.changes = c.decodeLossyIntIfPresent(CodingKeys.changes)
        self.high = c.decodeLossyIntIfPresent(CodingKeys.high)
        self.low = c.decodeLossyIntIfPresent(CodingKeys.low)
        self.elapsed = c.decodeLossyDoubleIfPresent(CodingKeys.elapsed)

        print("""
        [NoctuaRPMDiagnostics] ✅ decoded \
        ok=\(Self.boolString(ok)) \
        rpm=\(Self.intString(rpm)) \
        tachGPIO=\(Self.intString(tachGPIO)) \
        pulses=\(Self.intString(pulses)) \
        changes=\(Self.intString(changes)) \
        high=\(Self.intString(high)) \
        low=\(Self.intString(low)) \
        elapsed=\(Self.doubleString(elapsed))
        """)
    }

    private static func boolString(_ value: Bool?) -> String {
        guard let value else {
            return "nil"
        }

        return value ? "true" : "false"
    }

    private static func intString(_ value: Int?) -> String {
        guard let value else {
            return "nil"
        }

        return String(value)
    }

    private static func doubleString(_ value: Double?) -> String {
        guard let value else {
            return "nil"
        }

        return String(format: "%.6f", value)
    }
}
