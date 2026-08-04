//
//  LossyDecodingHelpers.swift
//  SSHSwiftUIDemo
//

import Foundation

extension KeyedDecodingContainer {
    func decodeLossyBool(_ key: Key, default defaultValue: Bool) -> Bool {
        decodeLossyBoolIfPresent(key) ?? defaultValue
    }

    func decodeLossyBoolIfPresent(_ key: Key) -> Bool? {
        if let value = try? decode(Bool.self, forKey: key) {
            return value
        }

        if let value = try? decode(Int.self, forKey: key) {
            return value != 0
        }

        if let value = try? decode(Double.self, forKey: key) {
            return value != 0
        }

        if let value = try? decode(String.self, forKey: key) {
            switch value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "yes", "1", "y", "on":
                return true
            case "false", "no", "0", "n", "off":
                return false
            default:
                print("[LossyDecodingHelpers] ⚠️ Could not coerce Bool for key=\(key.stringValue), raw=\(value)")
                return nil
            }
        }

        return nil
    }

    func decodeLossyInt(_ key: Key, default defaultValue: Int) -> Int {
        decodeLossyIntIfPresent(key) ?? defaultValue
    }

    func decodeLossyIntIfPresent(_ key: Key) -> Int? {
        if let value = try? decode(Int.self, forKey: key) {
            return value
        }

        if let value = try? decode(Double.self, forKey: key) {
            return Int(value)
        }

        if let value = try? decode(String.self, forKey: key) {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)

            if let intValue = Int(trimmed) {
                return intValue
            }

            if let doubleValue = Double(trimmed) {
                return Int(doubleValue)
            }

            print("[LossyDecodingHelpers] ⚠️ Could not coerce Int for key=\(key.stringValue), raw=\(value)")
            return nil
        }

        return nil
    }

    func decodeLossyDouble(_ key: Key, default defaultValue: Double) -> Double {
        decodeLossyDoubleIfPresent(key) ?? defaultValue
    }

    func decodeLossyDoubleIfPresent(_ key: Key) -> Double? {
        if let value = try? decode(Double.self, forKey: key) {
            return value
        }

        if let value = try? decode(Int.self, forKey: key) {
            return Double(value)
        }

        if let value = try? decode(String.self, forKey: key) {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)

            if let doubleValue = Double(trimmed) {
                return doubleValue
            }

            print("[LossyDecodingHelpers] ⚠️ Could not coerce Double for key=\(key.stringValue), raw=\(value)")
            return nil
        }

        return nil
    }

    func decodeLossyStringIfPresent(_ key: Key) -> String? {
        if let value = try? decode(String.self, forKey: key) {
            return value
        }

        if let value = try? decode(Int.self, forKey: key) {
            return String(value)
        }

        if let value = try? decode(Double.self, forKey: key) {
            return String(value)
        }

        if let value = try? decode(Bool.self, forKey: key) {
            return String(value)
        }

        return nil
    }
}
