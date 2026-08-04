//
//  NoctuaPWMViewModel.swift
//  SSHSwiftUIDemo
//
//  Main-actor state owner for the Noctua PWM fan controller.
//  iOS 16+
//

import Foundation
import SwiftUI

@MainActor
final class NoctuaPWMViewModel: ObservableObject {

    // MARK: - Live fan telemetry

    @Published private(set) var rpm: Int = 0
    @Published private(set) var temperatureC: Double = .nan
    @Published private(set) var voltageV: Double = .nan
    @Published private(set) var throttledRaw: String = "0x0"
    @Published private(set) var undervoltNow: Bool = false
    @Published private(set) var undervoltHistory: Bool = false

    // MARK: - Power telemetry

    @Published private(set) var powerSource: PiPowerSource = .checking
    @Published private(set) var powerSourceText: String =
        PiPowerSource.checking.defaultDisplayName
    @Published private(set) var powerSourceInputPath: String?
    @Published private(set) var powerSourcePowerMode: Int?
    @Published private(set) var powerInputVoltageV: Double?
    @Published private(set) var powerOutputVoltageV: Double?
    @Published private(set) var powerOutputCurrentA: Double?
    @Published private(set) var powerSourceBackend: String?
    @Published private(set) var powerSourceClassificationBasis: String?
    @Published private(set) var powerSourceTimestamp: String?
    @Published private(set) var powerSourceLastUpdated: Date?
    @Published private(set) var powerSourceError: String?
    @Published private(set) var isPowerSourceLoading = false

    // MARK: - Controller state

    @Published private(set) var backend: String = "unknown"
    @Published private(set) var controllerSource: String = "unknown"
    @Published private(set) var controllerRunning = false
    @Published private(set) var autoDuty: Int?
    @Published var mode: NoctuaMode = .auto
    @Published var manualDuty: Int = 40
    @Published private(set) var diagnostics: NoctuaFanDiagnostics?
    @Published private(set) var latestSnapshot: NoctuaPWMSnapshot?
    @Published private(set) var latestSnapshotJSON = ""

    // MARK: - UI operation state

    @Published private(set) var lastError: String?
    @Published private(set) var lastActionMessage: String?
    @Published private(set) var isPolling = false
    @Published private(set) var isBusy = false
    @Published private(set) var lastRefreshAttempt: Date?
    @Published private(set) var lastSuccessfulRefresh: Date?
    @Published private(set) var lastRefreshDuration: TimeInterval?
    @Published private(set) var lastFailureDate: Date?
    @Published private(set) var lastFailureDescription: String?
    @Published private(set) var successfulRefreshCount = 0
    @Published private(set) var failedRefreshCount = 0
    @Published private(set) var consecutiveFailureCount = 0

    let device: Device
    let resolvedBaseURL: URL

    private let actor: NoctuaActor
    private let powerSourceCGI: PowerSourceCGI

    private var consumeTask: Task<Void, Never>?
    private var powerSourcePollTask: Task<Void, Never>?
    private var operationGeneration: UInt64 = 0

    init(device: Device) {
        self.device = device
        self.resolvedBaseURL = device.requiredWebBaseURL
        self.actor = NoctuaActor(device: device)
        self.powerSourceCGI = PowerSourceCGI(
            baseURL: device.requiredWebBaseURL
        )

        print(
            "[NoctuaPWMVM] init device=\(device.name) " +
            "baseURL=\(resolvedBaseURL.absoluteString)"
        )

        consumeSnapshots()
    }

    deinit {
        print("[NoctuaPWMVM] deinit device=\(device.name)")

        consumeTask?.cancel()
        powerSourcePollTask?.cancel()

        let actor = actor
        Task {
            await actor.stop()
        }
    }

    // MARK: - Derived state

    var isReachable: Bool {
        latestSnapshot != nil && lastError == nil
    }

    var isFanRunning: Bool {
        rpm > 0
    }

    var effectiveDuty: Int {
        min(100, max(0, manualDuty))
    }

    var statusLabel: String {
        guard latestSnapshot != nil else {
            return "UNKNOWN"
        }

        if !controllerRunning && rpm == 0 {
            return "OFFLINE"
        }

        if rpm <= 0 {
            return "STOPPED"
        }

        return "RUNNING"
    }

    var operatingSubtitle: String {
        guard latestSnapshot != nil else {
            return "No fan status received"
        }

        if !controllerRunning {
            return "Fan controller is not reporting as active"
        }

        if rpm <= 0 {
            return "Fan is stopped"
        }

        switch mode {
        case .auto:
            return "Automatic thermal control"
        case .manual:
            return "Manual PWM control at \(effectiveDuty)%"
        case .unknown:
            return "Fan mode is unavailable"
        }
    }

    // MARK: - Polling

    func startPolling(every interval: TimeInterval = 3.0) {
        let safeInterval = max(2.0, interval)

        print(
            "[NoctuaPWMVM] polling START interval=" +
            String(format: "%.3f", safeInterval)
        )

        isPolling = true

        let actor = actor
        Task {
            await actor.startPolling(every: safeInterval)
        }

        startPowerSourcePolling(every: safeInterval)
    }

    func stopPolling() {
        print("[NoctuaPWMVM] polling STOP")

        isPolling = false
        powerSourcePollTask?.cancel()
        powerSourcePollTask = nil

        let actor = actor
        Task {
            await actor.stop()
        }
    }

    func refreshAll() async {
        await performOperation(
            label: "refresh-all",
            successMessage: nil
        ) {
            await self.actor.refreshAll()
            await self.refreshPowerSource(reason: "refreshAll")
        }
    }

    func refreshNow() async {
        await performOperation(
            label: "refresh-now",
            successMessage: nil
        ) {
            await self.actor.refreshNow()
            await self.refreshPowerSource(reason: "refreshNow")
        }
    }

    func probe() async {
        await performOperation(
            label: "probe",
            successMessage: "Fan telemetry probe completed."
        ) {
            await self.actor.probe()
            await self.refreshPowerSource(reason: "probe")
        }
    }

    // MARK: - Controls

    func setAuto() async {
        await performOperation(
            label: "set-auto",
            successMessage: "Automatic fan control enabled."
        ) {
            await self.actor.setAuto()
        }
    }

    func setManual(duty: Int) async {
        let clamped = Self.clampDuty(duty)
        manualDuty = clamped

        await performOperation(
            label: "set-manual-\(clamped)",
            successMessage: "Manual fan duty set to \(clamped)%."
        ) {
            await self.actor.setManual(duty: clamped)
        }
    }

    func nudge(_ delta: Int) async {
        let next = Self.clampDuty(manualDuty + delta)
        manualDuty = next

        await performOperation(
            label: "nudge-\(delta)",
            successMessage: "Manual fan duty set to \(next)%."
        ) {
            await self.actor.setManual(duty: next)
        }
    }

    func stopFan() async {
        await performOperation(
            label: "stop-fan",
            successMessage: "Fan stop command sent."
        ) {
            await self.actor.stopFan()
        }
    }

    func clearError() {
        print("[NoctuaPWMVM] clearError")
        lastError = nil
    }

    func clearActionMessage() {
        lastActionMessage = nil
    }

    // MARK: - Compatibility

    func startPolling(interval: TimeInterval) {
        startPolling(every: interval)
    }

    func startPolling() {
        startPolling(every: 3.0)
    }

    func stop() {
        stopPolling()
    }

    func refresh() async {
        await refreshNow()
    }

    func setManualDuty(_ duty: Int) async {
        await setManual(duty: duty)
    }

    // MARK: - Operation coordination

    private func performOperation(
        label: String,
        successMessage: String?,
        operation: @escaping @MainActor () async -> Void
    ) async {
        guard !isBusy else {
            print("[NoctuaPWMVM] operation SKIPPED label=\(label) busy=true")
            return
        }

        operationGeneration &+= 1
        let generation = operationGeneration
        let started = Date()

        lastRefreshAttempt = started
        isBusy = true
        lastActionMessage = nil

        print(
            "[NoctuaPWMVM] operation START label=\(label) " +
            "generation=\(generation)"
        )

        defer {
            if generation == operationGeneration {
                isBusy = false
            }

            lastRefreshDuration = Date().timeIntervalSince(started)

            print(
                "[NoctuaPWMVM] operation END label=\(label) " +
                "generation=\(generation) durationMs=" +
                String(format: "%.0f", (lastRefreshDuration ?? 0) * 1_000)
            )
        }

        await operation()

        guard generation == operationGeneration else {
            print(
                "[NoctuaPWMVM] stale operation result dropped " +
                "label=\(label) generation=\(generation)"
            )
            return
        }

        if let successMessage, lastError == nil {
            lastActionMessage = successMessage
        }
    }

    // MARK: - Snapshot consumption

    private func consumeSnapshots() {
        consumeTask?.cancel()

        consumeTask = Task { [weak self] in
            guard let self else { return }

            print("[NoctuaPWMVM] snapshot stream START")

            let stream = await actor.stream()

            for await snapshot in stream {
                if Task.isCancelled {
                    print("[NoctuaPWMVM] snapshot stream CANCELLED")
                    break
                }

                await MainActor.run {
                    self.apply(snapshot, reason: "stream")
                }
            }

            print("[NoctuaPWMVM] snapshot stream END")
        }
    }

    private func apply(
        _ snapshot: NoctuaPWMSnapshot,
        reason: String
    ) {
        latestSnapshot = snapshot

        rpm = snapshot.rpm
        temperatureC = snapshot.temperatureC
        voltageV = snapshot.voltageV
        throttledRaw = snapshot.throttledRaw
        undervoltNow = snapshot.undervoltNow
        undervoltHistory = snapshot.undervoltHistory
        diagnostics = snapshot.diagnostics

        backend = Self.nonEmpty(snapshot.diagnostics?.rpmHelper) ?? backend
        controllerSource = Self.nonEmpty(snapshot.source) ?? controllerSource
        controllerRunning = snapshot.error == nil

        switch snapshot.mode {
        case .auto:
            mode = .auto
        case .manual:
            mode = .manual
        case .unknown:
            break
        }

        if (0...100).contains(snapshot.dutyPercent) {
            manualDuty = snapshot.dutyPercent
        }

        if let error = Self.nonEmpty(snapshot.error) {
            registerFailure(
                description: error,
                context: reason
            )
        } else {
            lastError = nil
            lastSuccessfulRefresh = Date()
            successfulRefreshCount += 1
            consecutiveFailureCount = 0
        }

        updateSnapshotJSON(snapshot)

        print("""
        [NoctuaPWMVM] apply reason=\(reason) \
        source=\(snapshot.source) \
        rpm=\(rpm) \
        temp=\(temperatureC.isFinite ? String(format: "%.1f", temperatureC) : "nan") \
        voltage=\(voltageV.isFinite ? String(format: "%.3f", voltageV) : "nan") \
        mode=\(mode.rawValue) \
        duty=\(manualDuty) \
        running=\(controllerRunning) \
        error=\(lastError ?? "nil")
        """)
    }

    private func registerFailure(
        description: String,
        context: String
    ) {
        lastError = description
        lastFailureDate = Date()
        lastFailureDescription = "[\(context)] \(description)"
        failedRefreshCount += 1
        consecutiveFailureCount += 1

        print(
            "[NoctuaPWMVM] ERROR context=\(context) " +
            "description=\(description)"
        )
    }

    // MARK: - Power-source polling

    private func startPowerSourcePolling(
        every interval: TimeInterval
    ) {
        powerSourcePollTask?.cancel()

        let nanoseconds = UInt64(
            max(2.0, interval) * 1_000_000_000.0
        )

        powerSourcePollTask = Task { [weak self] in
            guard let self else { return }

            print(
                "[NoctuaPWMVM] power polling START interval=" +
                String(format: "%.3f", interval)
            )

            while !Task.isCancelled {
                await self.refreshPowerSource(reason: "poll")

                if Task.isCancelled {
                    break
                }

                do {
                    try await Task.sleep(
                        nanoseconds: nanoseconds
                    )
                } catch {
                    break
                }
            }

            print("[NoctuaPWMVM] power polling END")
        }
    }

    private func refreshPowerSource(
        reason: String
    ) async {
        guard !isPowerSourceLoading else {
            print(
                "[NoctuaPWMVM] power refresh SKIPPED " +
                "reason=\(reason) alreadyLoading=true"
            )
            return
        }

        isPowerSourceLoading = true
        defer {
            isPowerSourceLoading = false
        }

        print(
            "[NoctuaPWMVM] power refresh START reason=\(reason)"
        )

        do {
            let status = try await powerSourceCGI.status()
            applyPowerSource(status, reason: reason)
        } catch {
            let message = error.localizedDescription

            powerSource = .unavailable
            powerSourceText =
                PiPowerSource.unavailable.defaultDisplayName
            powerSourceInputPath = nil
            powerSourcePowerMode = nil
            powerInputVoltageV = nil
            powerOutputVoltageV = nil
            powerOutputCurrentA = nil
            powerSourceBackend = nil
            powerSourceClassificationBasis = nil
            powerSourceTimestamp = nil
            powerSourceLastUpdated = Date()
            powerSourceError = message

            if let latestSnapshot {
                updateSnapshotJSON(latestSnapshot)
            }

            print(
                "[NoctuaPWMVM] power refresh ERROR reason=\(reason) " +
                "description=\(message)"
            )
        }
    }

    private func applyPowerSource(
        _ status: PiPowerSourceStatus,
        reason: String
    ) {
        powerSource = status.resolvedSource
        powerSourceText = status.effectiveDisplayName
        powerSourceInputPath = Self.nonEmpty(status.inputPath)
        powerSourcePowerMode = status.powerMode
        powerInputVoltageV = status.inputVoltage
        powerOutputVoltageV = status.outputVoltage
        powerOutputCurrentA = status.outputCurrent
        powerSourceBackend = Self.nonEmpty(status.source)
        powerSourceClassificationBasis =
            Self.nonEmpty(status.classificationBasis)
        powerSourceTimestamp = Self.nonEmpty(status.timestamp)
        powerSourceLastUpdated = Date()
        powerSourceError = Self.nonEmpty(status.error)

        if let latestSnapshot {
            updateSnapshotJSON(latestSnapshot)
        }

        print("""
        [NoctuaPWMVM] power apply reason=\(reason) \
        source=\(powerSource.rawValue) \
        text=\(powerSourceText) \
        inputPath=\(powerSourceInputPath ?? "nil") \
        powerMode=\(powerSourcePowerMode.map(String.init) ?? "nil") \
        inputV=\(Self.formatOptional(powerInputVoltageV, decimals: 2)) \
        outputV=\(Self.formatOptional(powerOutputVoltageV, decimals: 2)) \
        outputA=\(Self.formatOptional(powerOutputCurrentA, decimals: 2)) \
        backend=\(powerSourceBackend ?? "nil")
        """)
    }

    // MARK: - Diagnostics JSON

    func updateSnapshotJSONNow() {
        guard let latestSnapshot else {
            latestSnapshotJSON = """
            {
              "ok": false,
              "error": "No snapshot has been received yet."
            }
            """
            return
        }

        updateSnapshotJSON(latestSnapshot)
    }

    private func updateSnapshotJSON(
        _ snapshot: NoctuaPWMSnapshot
    ) {
        let tempText = snapshot.temperatureC.isFinite
            ? String(format: "%.1f", snapshot.temperatureC)
            : "null"

        let voltageText = snapshot.voltageV.isFinite
            ? String(format: "%.3f", snapshot.voltageV)
            : "null"

        let rawStatusSummary: String

        if let raw = snapshot.rawStatus {
            rawStatusSummary = """
              "rawStatus": {
                "ok": \(raw.ok),
                "rpm": \(raw.rpm),
                "temperatureC": \(raw.temperatureC.map { String(format: "%.1f", $0) } ?? "null"),
                "coreV": \(raw.effectiveCoreVoltage.map { String(format: "%.3f", $0) } ?? "null"),
                "mode": "\(raw.mode.rawValue)",
                "dutyPercent": \(raw.effectiveDutyPercent.map(String.init) ?? "null"),
                "timestamp": "\(escape(raw.timestamp ?? ""))",
                "source": "\(escape(raw.source ?? ""))"
              },
            """
        } else {
            rawStatusSummary = #"  "rawStatus": null,"#
        }

        latestSnapshotJSON = """
        {
          "source": "\(escape(snapshot.source))",
          "rpm": \(snapshot.rpm),
          "temperatureC": \(tempText),
          "voltageV": \(voltageText),
          "throttledRaw": "\(escape(snapshot.throttledRaw))",
          "undervoltNow": \(snapshot.undervoltNow),
          "undervoltHistory": \(snapshot.undervoltHistory),
          "mode": "\(snapshot.mode.rawValue)",
          "dutyPercent": \(snapshot.dutyPercent),
          "powerSource": {
            "kind": "\(powerSource.rawValue)",
            "displayName": "\(escape(powerSourceText))",
            "inputPath": \(jsonString(powerSourceInputPath)),
            "powerMode": \(powerSourcePowerMode.map(String.init) ?? "null"),
            "inputVoltage": \(jsonNumber(powerInputVoltageV, decimals: 3)),
            "outputVoltage": \(jsonNumber(powerOutputVoltageV, decimals: 3)),
            "outputCurrent": \(jsonNumber(powerOutputCurrentA, decimals: 3)),
            "backend": \(jsonString(powerSourceBackend)),
            "classificationBasis": \(jsonString(powerSourceClassificationBasis)),
            "timestamp": \(jsonString(powerSourceTimestamp)),
            "error": \(jsonString(powerSourceError))
          },
        \(rawStatusSummary)
          "diagnosticsPresent": \(snapshot.diagnostics != nil),
          "error": \(snapshot.error.map { "\"\(escape($0))\"" } ?? "null")
        }
        """
    }

    private func jsonString(
        _ value: String?
    ) -> String {
        guard let value else {
            return "null"
        }

        return "\"\(escape(value))\""
    }

    private func jsonNumber(
        _ value: Double?,
        decimals: Int
    ) -> String {
        guard let value, value.isFinite else {
            return "null"
        }

        return String(
            format: "%.*f",
            decimals,
            value
        )
    }

    private func escape(
        _ value: String
    ) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\t", with: "\\t")
    }

    private static func clampDuty(
        _ duty: Int
    ) -> Int {
        min(100, max(0, duty))
    }

    private static func nonEmpty(
        _ value: String?
    ) -> String? {
        guard let value = value?
            .trimmingCharacters(
                in: .whitespacesAndNewlines
            ),
            !value.isEmpty else {
            return nil
        }

        return value
    }

    private static func formatOptional(
        _ value: Double?,
        decimals: Int
    ) -> String {
        guard let value, value.isFinite else {
            return "nil"
        }

        return String(
            format: "%.*f",
            decimals,
            value
        )
    }
}
