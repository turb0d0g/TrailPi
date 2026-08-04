//
//  DeviceStore.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/26/25.
//

//
//  DeviceStore.swift
//  SSHSwiftUIDemo
//
//  Persists [Device] (no secrets) to Application Support as JSON.
//  Stores per-device passwords in Keychain via KeychainService.
//  iOS 16+
//
//  Updated 2026-01-02
//

import Foundation
import OSLog

@MainActor
public final class DeviceStore: ObservableObject {

    // MARK: - Published state (non-secret)
    @Published private(set) var devices: [Device] = []

    // MARK: - Logging / paths
    private let logger = Logger(subsystem: "com.SSHSwiftUIDemo", category: "DeviceStore")
    private let fileURL: URL

    // MARK: - Init
    public init(filename: String = "devices.json") {
        self.fileURL = {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            let bundleID = Bundle.main.bundleIdentifier ?? "SSHSwiftUIDemo"
            return base
                .appendingPathComponent(bundleID, isDirectory: true)
                .appendingPathComponent(filename)
        }()

        logger.log("[DeviceStore] init fileURL=\(self.fileURL.path, privacy: .public)")
    }

    // MARK: - Load / Save (disk, no secrets)
    public func load() async {
        do {
            guard FileManager.default.fileExists(atPath: fileURL.path) else {
                logger.log("[DeviceStore] load() no file; starting empty")
                devices = []
                return
            }

            let data = try Data(contentsOf: fileURL, options: [.mappedIfSafe])
            let decoded = try JSONDecoder().decode([Device].self, from: data)
            devices = decoded

            logger.log("[DeviceStore] load() ok count=\(self.devices.count, privacy: .public)")
        } catch {
            logger.error("[DeviceStore] load() failed: \(error.localizedDescription, privacy: .public)")
            devices = []
        }
    }

    public func saveNow() async {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )

            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            let data = try encoder.encode(devices)

            try data.write(to: fileURL, options: [.atomic])

            logger.log("[DeviceStore] saveNow() wrote \(data.count, privacy: .public) bytes -> \(self.fileURL.lastPathComponent, privacy: .public)")
        } catch {
            logger.error("[DeviceStore] saveNow() failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - CRUD (non-secret)
    @discardableResult
    func add(_ d: Device) async -> Device {
        logger.log("[DeviceStore] add() \(self.summary(d), privacy: .public)")
        devices.append(d)
        await saveNow()
        return d
    }

    func update(id: Device.ID, _ mutate: (inout Device) -> Void) async {
        guard let idx = devices.firstIndex(where: { $0.id == id }) else {
            logger.error("[DeviceStore] update() id not found \(String(describing: id), privacy: .public)")
            return
        }

        var copy = devices[idx]
        mutate(&copy)
        devices[idx] = copy

        logger.log("[DeviceStore] update() \(self.summary(copy), privacy: .public)")
        await saveNow()
    }

    public func remove(at offsets: IndexSet) async {
        let doomed = offsets.compactMap { devices.indices.contains($0) ? devices[$0] : nil }
        logger.log("[DeviceStore] remove() count=\(doomed.count, privacy: .public)")

        for d in doomed {
            let acct = accountKey(for: d)
            do {
                try KeychainService.delete(account: acct)
                logger.log("[DeviceStore] Keychain delete ok account=\(acct, privacy: .public)")
            } catch {
                logger.error("[DeviceStore] Keychain delete failed account=\(acct, privacy: .public) err=\(error.localizedDescription, privacy: .public)")
            }
        }

        devices.remove(atOffsets: offsets)
        await saveNow()
    }

    // MARK: - Passwords (KeychainService)
    /// Save/replace the password for `deviceID`. Pass nil or "" to clear.
    func setPassword(_ password: String?, for deviceID: Device.ID) async {
        guard let d = devices.first(where: { $0.id == deviceID }) else {
            logger.error("[DeviceStore] setPassword() missing id \(String(describing: deviceID), privacy: .public)")
            return
        }

        let acct = accountKey(for: d)
        do {
            if let p = password, !p.isEmpty {
                try KeychainService.savePassword(account: acct, password: p)
                logger.log("[DeviceStore] setPassword() saved account=\(acct, privacy: .public)")
            } else {
                try KeychainService.delete(account: acct)
                logger.log("[DeviceStore] setPassword() cleared account=\(acct, privacy: .public)")
            }
        } catch {
            logger.error("[DeviceStore] setPassword() failed account=\(acct, privacy: .public) err=\(error.localizedDescription, privacy: .public)")
        }
    }

    /// Load (non-caching) password for a device. Use only when needed.
    func password(for deviceID: Device.ID) -> String? {
        guard let d = devices.first(where: { $0.id == deviceID }) else { return nil }
        let acct = accountKey(for: d)
        do {
            return try KeychainService.password(account: acct)
        } catch {
            logger.error("[DeviceStore] password() load failed account=\(acct, privacy: .public) err=\(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// True if a password exists for the device (metadata only).
    func hasPassword(for deviceID: Device.ID) -> Bool {
        guard let d = devices.first(where: { $0.id == deviceID }) else { return false }
        do {
            return try KeychainService.password(account: accountKey(for: d)) != nil
        } catch {
            logger.error("[DeviceStore] hasPassword() failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    // MARK: - Helpers
    /// Stable, human-legible Keychain account key.
    private func accountKey(for d: Device) -> String {
        "\(d.username)@\(d.host):\(d.port)"
    }

    private func summary(_ d: Device) -> String {
        "[\(d.username)@\(d.host):\(d.port)] id=\(String(describing: d.id))"
    }
}

/*
import Foundation
import Combine

@MainActor
final class DeviceStore: ObservableObject {
    
    @Published private(set) var devices: [Device] = []

    private let defaults = UserDefaults.standard
    private let key = "devices.v1"

    init() {
        load()
    }

    func add(_ device: Device) {
        devices.append(device)
    }

    func remove(at offsets: IndexSet) {
        devices.remove(atOffsets: offsets)
    }

    // MARK: persistence
    private func load() {
        guard let data = defaults.data(forKey: key) else { return }
        do {
            devices = try JSONDecoder().decode([Device].self, from: data)
        } catch {
            print("[DeviceStore] load error:", error)
            devices = []
        }
    }

    private func save() {
        do {
            let data = try JSONEncoder().encode(devices)
            defaults.set(data, forKey: key)
        } catch {
            print("[DeviceStore] save error:", error)
        }
    }
    
    func replace(_ device: Device) {
        if let i = devices.firstIndex(where: { $0.id == device.id }) {
            devices[i] = device
            save() // persist to disk
        }
    }
}
*/
