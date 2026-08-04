//
//  RemoteProcess.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/18/26.
//


//
//  RemoteProcess.swift
//  SSHSwiftUIDemo
//
//  Process snapshot and process-control models.
//  iOS 16+
//

import Foundation

struct RemoteProcess: Identifiable, Hashable, Sendable, Decodable {
    let pid: Int
    let user: String
    let priority: Int
    let nice: Int
    let virtualMemoryKB: UInt64
    let residentMemoryKB: UInt64
    let sharedMemoryKB: UInt64
    let status: String
    let cpuPercent: Double
    let memoryPercent: Double
    let elapsedTime: String
    let commandName: String
    let killable: Bool

    var id: Int { pid }

    init(
        pid: Int,
        user: String,
        priority: Int,
        nice: Int,
        virtualMemoryKB: UInt64,
        residentMemoryKB: UInt64,
        sharedMemoryKB: UInt64,
        status: String,
        cpuPercent: Double,
        memoryPercent: Double,
        elapsedTime: String,
        commandName: String,
        killable: Bool
    ) {
        self.pid = pid
        self.user = user
        self.priority = priority
        self.nice = nice
        self.virtualMemoryKB = virtualMemoryKB
        self.residentMemoryKB = residentMemoryKB
        self.sharedMemoryKB = sharedMemoryKB
        self.status = status
        self.cpuPercent = cpuPercent
        self.memoryPercent = memoryPercent
        self.elapsedTime = elapsedTime
        self.commandName = commandName
        self.killable = killable
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: AnyCodingKey.self)

        guard let decodedPID = container.flexibleInt(for: ["pid"]) else {
            throw DecodingError.keyNotFound(
                AnyCodingKey("pid"),
                DecodingError.Context(
                    codingPath: decoder.codingPath,
                    debugDescription: "Process entry does not contain a valid pid."
                )
            )
        }

        pid = decodedPID
        user = container.flexibleString(for: ["user", "username"]) ?? "?"
        priority = container.flexibleInt(for: ["priority", "pri"]) ?? 0
        nice = container.flexibleInt(for: ["nice", "ni"]) ?? 0

        virtualMemoryKB = container.flexibleUInt64(
            for: [
                "virtual_memory_kb",
                "virtualMemoryKB",
                "virtual_memory",
                "vsz_kb",
                "vsz"
            ]
        ) ?? 0

        residentMemoryKB = container.flexibleUInt64(
            for: [
                "resident_memory_kb",
                "residentMemoryKB",
                "physical_memory_kb",
                "physicalMemoryKB",
                "physical_memory",
                "rss_kb",
                "rss"
            ]
        ) ?? 0

        sharedMemoryKB = container.flexibleUInt64(
            for: [
                "shared_memory_kb",
                "sharedMemoryKB",
                "shared_memory",
                "shr_kb",
                "shr"
            ]
        ) ?? 0

        status = container.flexibleString(for: ["status", "stat", "state"]) ?? "?"
        cpuPercent = container.flexibleDouble(
            for: ["cpu_percent", "cpuPercent", "percent_cpu", "cpu", "%cpu"]
        ) ?? 0
        memoryPercent = container.flexibleDouble(
            for: [
                "memory_percent",
                "memoryPercent",
                "ram_percent",
                "ramPercent",
                "percent_mem",
                "mem",
                "%mem"
            ]
        ) ?? 0
        elapsedTime = container.flexibleString(
            for: ["elapsed_time", "elapsedTime", "elapsed", "etime", "time"]
        ) ?? "0:00.00"
        commandName = container.flexibleString(
            for: ["command_name", "commandName", "command", "comm", "name"]
        ) ?? "(unknown)"
        killable = container.flexibleBool(for: ["killable", "can_kill", "canKill"]) ?? true
    }

    var protectedReason: String? {
        if pid <= 1 {
            return "PID \(pid) is protected."
        }

        let name = commandName.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = name.lowercased()

        if name.hasPrefix("[") && name.hasSuffix("]") {
            return "Kernel threads are protected."
        }

        let protectedPrefixes = [
            "kworker/",
            "ksoftirqd/",
            "migration/",
            "watchdog/",
            "rcu_",
            "rcu-",
            "cpuhp/",
            "idle_inject/",
            "kcompactd",
            "kswapd",
            "kthreadd"
        ]

        if protectedPrefixes.contains(where: { lowered.hasPrefix($0) }) {
            return "Kernel worker processes are protected."
        }

        if !killable {
            return "The Raspberry Pi marked this process as non-terminable."
        }

        return nil
    }

    var canRequestTermination: Bool {
        protectedReason == nil
    }

    var elapsedSeconds: Double {
        Self.parseElapsedSeconds(elapsedTime)
    }

    private static func parseElapsedSeconds(_ value: String) -> Double {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 0 }

        let daySplit = trimmed.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let dayCount: Double
        let clockPart: Substring

        if daySplit.count == 2, let days = Double(daySplit[0]) {
            dayCount = days
            clockPart = daySplit[1]
        } else {
            dayCount = 0
            clockPart = Substring(trimmed)
        }

        let clockComponents = clockPart.split(separator: ":", omittingEmptySubsequences: false)
        let numeric = clockComponents.map { Double($0) ?? 0 }

        let clockSeconds: Double
        switch numeric.count {
        case 3:
            clockSeconds = (numeric[0] * 3_600) + (numeric[1] * 60) + numeric[2]
        case 2:
            clockSeconds = (numeric[0] * 60) + numeric[1]
        case 1:
            clockSeconds = numeric[0]
        default:
            clockSeconds = 0
        }

        return (dayCount * 86_400) + clockSeconds
    }
}

enum ProcessSortColumn: String, CaseIterable, Sendable {
    case pid
    case user
    case priority
    case nice
    case virtualMemory
    case residentMemory
    case sharedMemory
    case status
    case cpuPercent
    case memoryPercent
    case elapsedTime
    case commandName
}

enum ProcessSortDirection: Sendable {
    case ascending
    case descending

    mutating func toggle() {
        self = self == .ascending ? .descending : .ascending
    }

    var symbolName: String {
        switch self {
        case .ascending:
            return "arrow.up"
        case .descending:
            return "arrow.down"
        }
    }
}

enum ProcessSignal: String, Codable, Sendable {
    case terminate = "TERM"
    case kill = "KILL"
}

struct ProcessSnapshot: Sendable {
    let processes: [RemoteProcess]
    let hostname: String?
    let generatedAt: String?
}

struct ProcessSnapshotEnvelope: Decodable, Sendable {
    let ok: Bool
    let message: String?
    let hostname: String?
    let generatedAt: String?
    let processes: [RemoteProcess]

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: AnyCodingKey.self)
        ok = container.flexibleBool(for: ["ok", "success"]) ?? true
        message = container.flexibleString(for: ["message", "error"])
        hostname = container.flexibleString(for: ["hostname", "host"])
        generatedAt = container.flexibleString(
            for: ["generated_at", "generatedAt", "timestamp", "captured_at"]
        )
        processes = (try? container.decode([RemoteProcess].self, forKey: AnyCodingKey("processes"))) ?? []
    }
}

struct ProcessControlResponse: Decodable, Sendable {
    let ok: Bool
    let message: String?
    let pid: Int?
    let signal: String?
    let stillRunning: Bool?

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: AnyCodingKey.self)
        ok = container.flexibleBool(for: ["ok", "success"]) ?? true
        message = container.flexibleString(for: ["message", "error"])
        pid = container.flexibleInt(for: ["pid"])
        signal = container.flexibleString(for: ["signal"])
        stillRunning = container.flexibleBool(for: ["still_running", "stillRunning", "running"])
    }

    init(
        ok: Bool,
        message: String? = nil,
        pid: Int? = nil,
        signal: String? = nil,
        stillRunning: Bool? = nil
    ) {
        self.ok = ok
        self.message = message
        self.pid = pid
        self.signal = signal
        self.stillRunning = stillRunning
    }
}

private struct AnyCodingKey: CodingKey, Hashable {
    let stringValue: String
    let intValue: Int?

    init(_ stringValue: String) {
        self.stringValue = stringValue
        self.intValue = nil
    }

    init?(stringValue: String) {
        self.init(stringValue)
    }

    init?(intValue: Int) {
        self.stringValue = String(intValue)
        self.intValue = intValue
    }
}

private extension KeyedDecodingContainer where Key == AnyCodingKey {
    func flexibleString(for keys: [String]) -> String? {
        for rawKey in keys {
            let key = AnyCodingKey(rawKey)

            if let value = try? decode(String.self, forKey: key) {
                return value
            }
            if let value = try? decode(Int.self, forKey: key) {
                return String(value)
            }
            if let value = try? decode(UInt64.self, forKey: key) {
                return String(value)
            }
            if let value = try? decode(Double.self, forKey: key) {
                return String(value)
            }
        }

        return nil
    }

    func flexibleInt(for keys: [String]) -> Int? {
        for rawKey in keys {
            let key = AnyCodingKey(rawKey)

            if let value = try? decode(Int.self, forKey: key) {
                return value
            }
            if let value = try? decode(Int64.self, forKey: key) {
                return Int(exactly: value)
            }
            if let value = try? decode(UInt64.self, forKey: key) {
                return Int(exactly: value)
            }
            if let value = try? decode(Double.self, forKey: key) {
                return Int(value)
            }
            if let value = try? decode(String.self, forKey: key) {
                return Int(value.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }

        return nil
    }

    func flexibleUInt64(for keys: [String]) -> UInt64? {
        for rawKey in keys {
            let key = AnyCodingKey(rawKey)

            if let value = try? decode(UInt64.self, forKey: key) {
                return value
            }
            if let value = try? decode(Int64.self, forKey: key), value >= 0 {
                return UInt64(value)
            }
            if let value = try? decode(Double.self, forKey: key), value >= 0 {
                return UInt64(value)
            }
            if let value = try? decode(String.self, forKey: key) {
                return UInt64(value.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }

        return nil
    }

    func flexibleDouble(for keys: [String]) -> Double? {
        for rawKey in keys {
            let key = AnyCodingKey(rawKey)

            if let value = try? decode(Double.self, forKey: key) {
                return value
            }
            if let value = try? decode(Int.self, forKey: key) {
                return Double(value)
            }
            if let value = try? decode(UInt64.self, forKey: key) {
                return Double(value)
            }
            if let value = try? decode(String.self, forKey: key) {
                let normalized = value
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: "%", with: "")
                return Double(normalized)
            }
        }

        return nil
    }

    func flexibleBool(for keys: [String]) -> Bool? {
        for rawKey in keys {
            let key = AnyCodingKey(rawKey)

            if let value = try? decode(Bool.self, forKey: key) {
                return value
            }
            if let value = try? decode(Int.self, forKey: key) {
                return value != 0
            }
            if let value = try? decode(String.self, forKey: key) {
                switch value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
                case "true", "yes", "1", "ok", "success":
                    return true
                case "false", "no", "0", "failed", "failure":
                    return false
                default:
                    break
                }
            }
        }

        return nil
    }
}
