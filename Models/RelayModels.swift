//
//  RelayPowerState.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/20/26.
//


//
//  RelayModels.swift
//  SSHSwiftUIDemo
//
//  RPi relay transport models.
//  iOS 16+
//

import Foundation

enum RelayPowerState: String, Codable, Sendable {
    case on
    case off
    case unknown

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()

        if let bool = try? container.decode(Bool.self) {
            self = bool ? .on : .off
            return
        }

        if let int = try? container.decode(Int.self) {
            self = int == 0 ? .off : .on
            return
        }

        let rawValue = (try? container.decode(String.self))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        switch rawValue {
        case "on", "enabled", "energized", "active", "true", "1":
            self = .on
        case "off", "disabled", "deenergized", "inactive", "false", "0":
            self = .off
        default:
            self = .unknown
        }
    }
}

struct RelayStatus: Decodable, Equatable, Sendable {
    let ok: Bool
    let action: String?
    let state: RelayPowerState
    let energized: Bool
    let gpio: Int?
    let activeLow: Bool?
    let daemonRunning: Bool
    let source: String?
    let timestamp: String?
    let lastChangedAt: String?
    let pulseEndsAt: String?
    let pulseRemainingSeconds: Double?
    let bootPolicy: String?
    let message: String?
    let errors: [String]

    enum CodingKeys: String, CodingKey {
        case ok
        case action
        case state
        case energized
        case gpio
        case activeLow = "active_low"
        case daemonRunning = "daemon_running"
        case source
        case timestamp
        case lastChangedAt = "last_changed_at"
        case pulseEndsAt = "pulse_ends_at"
        case pulseRemainingSeconds = "pulse_remaining_seconds"
        case bootPolicy = "boot_policy"
        case message
        case errors
        case error
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        ok = container.decodeLossyBoolIfPresent(forKey: .ok) ?? false
        action = container.decodeLossyStringIfPresent(forKey: .action)
        state = (try? container.decode(RelayPowerState.self, forKey: .state)) ?? .unknown
        energized = container.decodeLossyBoolIfPresent(forKey: .energized) ?? (state == .on)
        gpio = container.decodeLossyIntIfPresent(forKey: .gpio)
        activeLow = container.decodeLossyBoolIfPresent(forKey: .activeLow)
        daemonRunning = container.decodeLossyBoolIfPresent(forKey: .daemonRunning) ?? ok
        source = container.decodeLossyStringIfPresent(forKey: .source)
        timestamp = container.decodeLossyStringIfPresent(forKey: .timestamp)
        lastChangedAt = container.decodeLossyStringIfPresent(forKey: .lastChangedAt)
        pulseEndsAt = container.decodeLossyStringIfPresent(forKey: .pulseEndsAt)
        pulseRemainingSeconds = container.decodeLossyDoubleIfPresent(forKey: .pulseRemainingSeconds)
        bootPolicy = container.decodeLossyStringIfPresent(forKey: .bootPolicy)
        message = container.decodeLossyStringIfPresent(forKey: .message)

        var decodedErrors = (try? container.decodeIfPresent([String].self, forKey: .errors)) ?? []
        if let singleError = container.decodeLossyStringIfPresent(forKey: .error), !singleError.isEmpty {
            decodedErrors.append(singleError)
        }
        errors = decodedErrors
    }

    var isOn: Bool {
        energized || state == .on
    }

    var stateLabel: String {
        switch state {
        case .on:
            return "ON"
        case .off:
            return "OFF"
        case .unknown:
            return energized ? "ON" : "UNKNOWN"
        }
    }

    var debugSummary: String {
        "ok=\(ok) state=\(state.rawValue) energized=\(energized) " +
        "gpio=\(gpio.map(String.init) ?? "nil") activeLow=\(activeLow.map(String.init) ?? "nil") " +
        "daemonRunning=\(daemonRunning) pulseRemaining=\(pulseRemainingSeconds.map { String(format: "%.2f", $0) } ?? "nil") " +
        "errors=\(errors.isEmpty ? "[]" : errors.joined(separator: " | "))"
    }
}

private extension KeyedDecodingContainer {
    func decodeLossyStringIfPresent(forKey key: Key) -> String? {
        if let value = try? decodeIfPresent(String.self, forKey: key) {
            return value
        }
        if let value = try? decodeIfPresent(Int.self, forKey: key) {
            return String(value)
        }
        if let value = try? decodeIfPresent(Double.self, forKey: key) {
            return String(value)
        }
        if let value = try? decodeIfPresent(Bool.self, forKey: key) {
            return String(value)
        }
        return nil
    }

    func decodeLossyBoolIfPresent(forKey key: Key) -> Bool? {
        if let value = try? decodeIfPresent(Bool.self, forKey: key) {
            return value
        }
        if let value = try? decodeIfPresent(Int.self, forKey: key) {
            return value != 0
        }
        if let value = try? decodeIfPresent(String.self, forKey: key) {
            let normalized = value
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            switch normalized {
            case "true", "yes", "on", "enabled", "active", "energized", "1":
                return true
            case "false", "no", "off", "disabled", "inactive", "deenergized", "0":
                return false
            default:
                return nil
            }
        }
        return nil
    }

    func decodeLossyIntIfPresent(forKey key: Key) -> Int? {
        if let value = try? decodeIfPresent(Int.self, forKey: key) {
            return value
        }
        if let value = try? decodeIfPresent(Double.self, forKey: key) {
            return Int(value)
        }
        if let value = try? decodeIfPresent(String.self, forKey: key) {
            return Int(value)
        }
        return nil
    }

    func decodeLossyDoubleIfPresent(forKey key: Key) -> Double? {
        if let value = try? decodeIfPresent(Double.self, forKey: key) {
            return value
        }
        if let value = try? decodeIfPresent(Int.self, forKey: key) {
            return Double(value)
        }
        if let value = try? decodeIfPresent(String.self, forKey: key) {
            return Double(value)
        }
        return nil
    }
}
