//
//  PiPowerSource.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/17/26.
//


//
//  PiPowerSource.swift
//  SSHSwiftUIDemo
//

import Foundation

/// UI-facing classification of the Witty Pi electrical input path.
///
/// Witty Pi mode `0` means the board is receiving power through its USB-C/5 V
/// input. Mode `1` means power is entering through VIN and the onboard
/// regulator. The hardware cannot distinguish a USB-C wall adapter from a
/// USB-C battery bank, so `wall` is intentionally a UI label rather than a
/// guaranteed description of the upstream energy source.
enum PiPowerSource: String, Codable, Equatable, Sendable {
    case checking
    case wall
    case other
    case unknown
    case unavailable

    var defaultDisplayName: String {
        switch self {
        case .checking:
            return "Checking Power Source"
        case .wall:
            return "Wall Power"
        case .other:
            return "Other Source"
        case .unknown:
            return "Unknown Power Source"
        case .unavailable:
            return "Power Source Unavailable"
        }
    }
}

/// Payload returned by the isolated `/cgi-bin/get_power_source.cgi` endpoint.
struct PiPowerSourceStatus: Decodable, Equatable, Sendable {
    let ok: Bool
    let kind: String?
    let displayName: String?
    let inputPath: String?
    let powerMode: Int?
    let inputVoltage: Double?
    let outputVoltage: Double?
    let outputCurrent: Double?
    let timestamp: String?
    let source: String?
    let classificationBasis: String?
    let error: String?

    enum CodingKeys: String, CodingKey {
        case ok
        case kind
        case displayName
        case inputPath
        case powerMode
        case inputVoltage
        case outputVoltage
        case outputCurrent
        case timestamp
        case source
        case classificationBasis
        case error
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        ok = Self.decodeBool(container, key: .ok) ?? false
        kind = Self.decodeString(container, key: .kind)
        displayName = Self.decodeString(container, key: .displayName)
        inputPath = Self.decodeString(container, key: .inputPath)
        powerMode = Self.decodeInt(container, key: .powerMode)
        inputVoltage = Self.decodeDouble(container, key: .inputVoltage)
        outputVoltage = Self.decodeDouble(container, key: .outputVoltage)
        outputCurrent = Self.decodeDouble(container, key: .outputCurrent)
        timestamp = Self.decodeString(container, key: .timestamp)
        source = Self.decodeString(container, key: .source)
        classificationBasis = Self.decodeString(
            container,
            key: .classificationBasis
        )
        error = Self.decodeString(container, key: .error)
    }

    var resolvedSource: PiPowerSource {
        if !ok {
            return .unavailable
        }

        if let normalized = kind?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
           !normalized.isEmpty {
            switch normalized {
            case "wall", "wall_power", "wall-power", "usb", "usb-c", "usbc":
                return .wall
            case "other", "external", "vin", "ldo", "battery":
                return .other
            case "checking":
                return .checking
            case "unavailable", "error":
                return .unavailable
            default:
                break
            }
        }

        switch powerMode {
        case 0:
            return .wall
        case 1:
            return .other
        default:
            return .unknown
        }
    }

    var effectiveDisplayName: String {
        let trimmed = displayName?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if let trimmed, !trimmed.isEmpty {
            return trimmed
        }

        return resolvedSource.defaultDisplayName
    }

    private static func decodeString(
        _ container: KeyedDecodingContainer<CodingKeys>,
        key: CodingKeys
    ) -> String? {
        if let value = try? container.decode(String.self, forKey: key) {
            return value
        }
        if let value = try? container.decode(Int.self, forKey: key) {
            return String(value)
        }
        if let value = try? container.decode(Double.self, forKey: key) {
            return String(value)
        }
        return nil
    }

    private static func decodeBool(
        _ container: KeyedDecodingContainer<CodingKeys>,
        key: CodingKeys
    ) -> Bool? {
        if let value = try? container.decode(Bool.self, forKey: key) {
            return value
        }
        if let value = try? container.decode(Int.self, forKey: key) {
            return value != 0
        }
        if let value = try? container.decode(String.self, forKey: key) {
            switch value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "yes", "1", "on":
                return true
            case "false", "no", "0", "off":
                return false
            default:
                return nil
            }
        }
        return nil
    }

    private static func decodeInt(
        _ container: KeyedDecodingContainer<CodingKeys>,
        key: CodingKeys
    ) -> Int? {
        if let value = try? container.decode(Int.self, forKey: key) {
            return value
        }
        if let value = try? container.decode(Double.self, forKey: key) {
            return Int(value.rounded())
        }
        if let value = try? container.decode(String.self, forKey: key) {
            return Int(value)
        }
        return nil
    }

    private static func decodeDouble(
        _ container: KeyedDecodingContainer<CodingKeys>,
        key: CodingKeys
    ) -> Double? {
        if let value = try? container.decode(Double.self, forKey: key) {
            return value
        }
        if let value = try? container.decode(Int.self, forKey: key) {
            return Double(value)
        }
        if let value = try? container.decode(String.self, forKey: key) {
            return Double(value)
        }
        return nil
    }
}
