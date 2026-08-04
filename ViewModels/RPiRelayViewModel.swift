//
//  state.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/20/26.
//


//
//  RPiRelayViewModel.swift
//  SSHSwiftUIDemo
//
//  Main-actor state owner for the Raspberry Pi relay screen.
//  iOS 16+
//
/*
import Foundation
import Combine

@MainActor
final class RPiRelayViewModel: ObservableObject {
    @Published private(set) var status: RelayStatus?
    @Published private(set) var isRefreshing = false
    @Published private(set) var isControlling = false
    @Published private(set) var lastSuccessfulRefresh: Date?
    @Published private(set) var lastActionMessage: String?
    @Published var errorMessage: String?
    @Published var pulseSeconds: Double = 1.0

    let device: Device
    let resolvedBaseURL: URL
    let piSecretWasFound: Bool

    private let client: RelayCGI?
    private let initializationError: Error?
    private var pollingTask: Task<Void, Never>?
    private var controlGeneration: UInt64 = 0

    init(device: Device, baseURL: URL? = nil) {
        self.device = device
        self.resolvedBaseURL = baseURL ?? Self.defaultBaseURL(for: device)

        let secret = Self.resolvePiSecret(for: device, baseURL: self.resolvedBaseURL)
        self.piSecretWasFound = !(secret?.isEmpty ?? true)

        do {
            guard let secret, !secret.isEmpty else {
                throw RelayCGIError.missingPiSecret
            }
            self.client = try RelayCGI(
                baseURL: self.resolvedBaseURL,
                piSecret: secret
            )
            self.initializationError = nil
        } catch {
            self.client = nil
            self.initializationError = error
        }

        print(
            "[RPiRelayVM] init device=\(device.name) baseURL=\(resolvedBaseURL.absoluteString) " +
            "secretFound=\(piSecretWasFound) initError=\(initializationError.map { String(describing: $0) } ?? "nil")"
        )
    }

    deinit {
        print("[RPiRelayVM] deinit")
    }

    var isBusy: Bool {
        isRefreshing || isControlling
    }

    var isOn: Bool {
        status?.isOn ?? false
    }

    var isReachable: Bool {
        status?.ok == true && status?.daemonRunning == true
    }

    var stateLabel: String {
        guard let status else { return "UNKNOWN" }
        return status.stateLabel
    }

    var pulseDescription: String {
        if pulseSeconds < 1.0 {
            return String(format: "%.1f seconds", pulseSeconds)
        }
        if pulseSeconds == 1.0 {
            return "1 second"
        }
        if pulseSeconds.rounded() == pulseSeconds {
            return "\(Int(pulseSeconds)) seconds"
        }
        return String(format: "%.1f seconds", pulseSeconds)
    }

    func startPolling(every interval: TimeInterval = 2.0) {
        stopPolling()
        let nanoseconds = UInt64(max(0.5, interval) * 1_000_000_000.0)

        print("[RPiRelayVM] polling START interval=\(interval)s")
        pollingTask = Task { [weak self] in
            guard let self else { return }

            await self.refresh(showSpinner: true)

            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: nanoseconds)
                } catch {
                    break
                }

                guard !Task.isCancelled else { break }
                await self.refresh(showSpinner: false)
            }

            print("[RPiRelayVM] polling EXIT")
        }
    }

    func stopPolling() {
        guard pollingTask != nil else { return }
        pollingTask?.cancel()
        pollingTask = nil
        print("[RPiRelayVM] polling STOP")
    }

    func refresh(showSpinner: Bool = true) async {
        guard !isControlling else {
            print("[RPiRelayVM] refresh skipped because control request is active")
            return
        }

        guard let client else {
            apply(error: initializationError ?? RelayCGIError.missingPiSecret, context: "refresh")
            return
        }

        if showSpinner {
            isRefreshing = true
        }
        defer {
            if showSpinner {
                isRefreshing = false
            }
        }

        do {
            let latest = try await client.status()
            apply(status: latest, context: "refresh")
        } catch is CancellationError {
            print("[RPiRelayVM] refresh cancelled")
        } catch {
            apply(error: error, context: "refresh")
        }
    }

    func setRelay(on: Bool) async {
        await performControl(
            label: on ? "turn-on" : "turn-off",
            successMessage: on ? "Relay turned on." : "Relay turned off."
        ) { client in
            if on {
                return try await client.turnOn()
            }
            return try await client.turnOff()
        }
    }

    func toggleRelay() async {
        await performControl(
            label: "toggle",
            successMessage: "Relay toggled."
        ) { client in
            try await client.toggle()
        }
    }

    func pulseRelay() async {
        let seconds = min(3_600.0, max(0.1, pulseSeconds))
        pulseSeconds = seconds

        await performControl(
            label: "pulse",
            successMessage: "Relay pulse started for \(pulseDescription)."
        ) { client in
            try await client.pulse(seconds: seconds)
        }
    }

    func clearError() {
        errorMessage = nil
    }

    private func performControl(
        label: String,
        successMessage: String,
        operation: @escaping @Sendable (RelayCGI) async throws -> RelayStatus
    ) async {
        guard !isControlling else {
            print("[RPiRelayVM] control ignored label=\(label) reason=already-busy")
            return
        }

        guard let client else {
            apply(error: initializationError ?? RelayCGIError.missingPiSecret, context: label)
            return
        }

        controlGeneration &+= 1
        let generation = controlGeneration
        isControlling = true
        errorMessage = nil
        lastActionMessage = nil
        print("[RPiRelayVM] control START label=\(label) generation=\(generation)")

        defer {
            if generation == controlGeneration {
                isControlling = false
            }
            print("[RPiRelayVM] control END label=\(label) generation=\(generation)")
        }

        do {
            let response = try await operation(client)
            guard generation == controlGeneration else {
                print("[RPiRelayVM] stale control response dropped generation=\(generation)")
                return
            }
            apply(status: response, context: label)
            lastActionMessage = successMessage
        } catch is CancellationError {
            print("[RPiRelayVM] control cancelled label=\(label)")
        } catch {
            guard generation == controlGeneration else { return }
            apply(error: error, context: label)
        }
    }

    private func apply(status: RelayStatus, context: String) {
        self.status = status
        self.lastSuccessfulRefresh = Date()
        self.errorMessage = status.errors.isEmpty ? nil : status.errors.joined(separator: "\n")
        print("[RPiRelayVM] apply context=\(context) \(status.debugSummary)")
    }

    private func apply(error: Error, context: String) {
        let description = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        errorMessage = description
        print("[RPiRelayVM] ERROR context=\(context) description=\(description)")
    }

    private static func defaultBaseURL(for device: Device) -> URL {
        var components = URLComponents()
        components.scheme = "http"
        components.host = device.host

        guard let url = components.url else {
            preconditionFailure("[RPiRelayVM] Invalid device host=\(device.host)")
        }
        return url
    }

    private static func resolvePiSecret(for device: Device, baseURL: URL) -> String? {
        let hostCandidates = Array(
            Set([
                device.host,
                baseURL.host ?? ""
            ].filter { !$0.isEmpty })
        )

        let accountCandidates = hostCandidates.flatMap { host in
            [
                "x-pi-secret@\(host)",
                "X-Pi-Secret@\(host)",
                "pi-secret@\(host)",
                "piSecret@\(host)"
            ]
        }

        for account in accountCandidates {
            do {
                if let value = try KeychainService.password(account: account)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !value.isEmpty {
                    print("[RPiRelayVM] Pi secret resolved from Keychain account=\(account) length=\(value.count)")
                    return value
                }
            } catch {
                print("[RPiRelayVM] Keychain lookup failed account=\(account) error=\(error)")
            }
        }

        let defaults = UserDefaults.standard
        for key in ["X-Pi-Secret", "X_PI_SECRET", "piSecret", "pi_secret"] {
            if let value = defaults.string(forKey: key)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !value.isEmpty {
                print("[RPiRelayVM] Pi secret resolved from UserDefaults key=\(key) length=\(value.count)")
                return value
            }
        }

        print(
            "[RPiRelayVM] Pi secret NOT FOUND accounts=\(accountCandidates.joined(separator: ","))"
        )
        return nil
    }
}
*/

//
//  state.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/20/26.
//


//
//  RPiRelayViewModel.swift
//  SSHSwiftUIDemo
//
//  Main-actor state owner for the Raspberry Pi relay screen.
//  iOS 16+
//

import Foundation
import Combine

@MainActor
final class RPiRelayViewModel: ObservableObject {
    @Published private(set) var status: RelayStatus?
    @Published private(set) var isRefreshing = false
    @Published private(set) var isControlling = false
    @Published private(set) var lastSuccessfulRefresh: Date?
    @Published private(set) var lastActionMessage: String?
    @Published var errorMessage: String?
    @Published var pulseSeconds: Double = 1.0

    // Diagnostics only. These values do not alter relay behavior or UI state.
    @Published private(set) var isPolling = false
    @Published private(set) var lastRefreshAttempt: Date?
    @Published private(set) var lastRefreshDuration: TimeInterval?
    @Published private(set) var lastFailureDate: Date?
    @Published private(set) var lastFailureDescription: String?
    @Published private(set) var successfulRefreshCount = 0
    @Published private(set) var failedRefreshCount = 0
    @Published private(set) var consecutiveFailureCount = 0

    // Deep Pi-side diagnostics. Active only while the hidden diagnostics sheet is open.
    @Published private(set) var serverDiagnostics: RelayServerDiagnostics?
    @Published private(set) var isRefreshingServerDiagnostics = false
    @Published private(set) var serverDiagnosticsLastAttempt: Date?
    @Published private(set) var serverDiagnosticsLastSuccess: Date?
    @Published private(set) var serverDiagnosticsLatency: TimeInterval?
    @Published private(set) var serverDiagnosticsError: String?

    let device: Device
    let resolvedBaseURL: URL
    let piSecretWasFound: Bool

    private var client: RelayCGI?
    private let diagnosticsClient: RelayDiagnosticsClient?
    private let initializationError: Error?
    private var pollingTask: Task<Void, Never>?
    private var diagnosticsPollingTask: Task<Void, Never>?
    private var controlGeneration: UInt64 = 0

    init(device: Device, baseURL: URL? = nil) {
        self.device = device
        self.resolvedBaseURL = baseURL ?? Self.defaultBaseURL(for: device)

        let secret = Self.resolvePiSecret(for: device, baseURL: self.resolvedBaseURL)
        self.piSecretWasFound = !(secret?.isEmpty ?? true)

        do {
            guard let secret, !secret.isEmpty else {
                throw RelayCGIError.missingPiSecret
            }
            self.client = try RelayCGI(
                baseURL: self.resolvedBaseURL,
                piSecret: secret
            )
            self.diagnosticsClient = try RelayDiagnosticsClient(
                baseURL: self.resolvedBaseURL,
                piSecret: secret
            )
            self.initializationError = nil
        } catch {
            self.client = nil
            self.diagnosticsClient = nil
            self.initializationError = error
        }

        print(
            "[RPiRelayVM] init device=\(device.name) baseURL=\(resolvedBaseURL.absoluteString) " +
            "secretFound=\(piSecretWasFound) initError=\(initializationError.map { String(describing: $0) } ?? "nil")"
        )
    }

    deinit {
        print("[RPiRelayVM] deinit")
    }

    var isBusy: Bool {
        isRefreshing || isControlling
    }

    var isOn: Bool {
        status?.isOn ?? false
    }

    var isReachable: Bool {
        status?.ok == true && status?.daemonRunning == true
    }

    var stateLabel: String {
        guard let status else { return "UNKNOWN" }
        return status.stateLabel
    }

    var pulseDescription: String {
        if pulseSeconds < 1.0 {
            return String(format: "%.1f seconds", pulseSeconds)
        }
        if pulseSeconds == 1.0 {
            return "1 second"
        }
        if pulseSeconds.rounded() == pulseSeconds {
            return "\(Int(pulseSeconds)) seconds"
        }
        return String(format: "%.1f seconds", pulseSeconds)
    }

    func startPolling(every interval: TimeInterval = 2.0) {
        stopPolling()
        let nanoseconds = UInt64(max(0.5, interval) * 1_000_000_000.0)

        isPolling = true
        print("[RPiRelayVM] polling START interval=\(interval)s")
        pollingTask = Task { [weak self] in
            guard let self else { return }

            await self.refresh(showSpinner: true)

            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: nanoseconds)
                } catch {
                    break
                }

                guard !Task.isCancelled else { break }
                await self.refresh(showSpinner: false)
            }

            print("[RPiRelayVM] polling EXIT")
        }
    }

    func stopPolling() {
        guard pollingTask != nil else { return }
        pollingTask?.cancel()
        pollingTask = nil
        isPolling = false
        print("[RPiRelayVM] polling STOP")
    }

    func refresh(showSpinner: Bool = true) async {
        let refreshStartedAt = Date()
        lastRefreshAttempt = refreshStartedAt
        guard !isControlling else {
            print("[RPiRelayVM] refresh skipped because control request is active")
            return
        }

        guard let client else {
            apply(error: initializationError ?? RelayCGIError.missingPiSecret, context: "refresh")
            return
        }

        if showSpinner {
            isRefreshing = true
        }
        defer {
            lastRefreshDuration = Date().timeIntervalSince(refreshStartedAt)
            if showSpinner {
                isRefreshing = false
            }
        }

        do {
            let latest = try await client.status()
            apply(status: latest, context: "refresh")
        } catch is CancellationError {
            print("[RPiRelayVM] refresh cancelled")
        } catch {
            apply(error: error, context: "refresh")
        }
    }

    func setRelay(on: Bool) async {
        await performControl(
            label: on ? "turn-on" : "turn-off",
            successMessage: on ? "Relay turned on." : "Relay turned off."
        ) { client in
            if on {
                return try await client.turnOn()
            }
            return try await client.turnOff()
        }
    }

    func toggleRelay() async {
        await performControl(
            label: "toggle",
            successMessage: "Relay toggled."
        ) { client in
            try await client.toggle()
        }
    }

    func pulseRelay() async {
        let seconds = min(3_600.0, max(0.1, pulseSeconds))
        pulseSeconds = seconds

        await performControl(
            label: "pulse",
            successMessage: "Relay pulse started for \(pulseDescription)."
        ) { client in
            try await client.pulse(seconds: seconds)
        }
    }

    func startLiveDiagnostics(every interval: TimeInterval = 1.0) {
        stopLiveDiagnostics()
        let nanoseconds = UInt64(max(1.0, interval) * 1_000_000_000)

        print("[RPiRelayVM][Diagnostics] live polling START interval=\(interval)s")
        diagnosticsPollingTask = Task { [weak self] in
            guard let self else { return }

            await self.refreshServerDiagnostics()

            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: nanoseconds)
                } catch {
                    break
                }

                guard !Task.isCancelled else { break }
                await self.refreshServerDiagnostics()
            }

            print("[RPiRelayVM][Diagnostics] live polling EXIT")
        }
    }

    func stopLiveDiagnostics() {
        diagnosticsPollingTask?.cancel()
        diagnosticsPollingTask = nil
        isRefreshingServerDiagnostics = false
        print("[RPiRelayVM][Diagnostics] live polling STOP")
    }

    func refreshServerDiagnostics() async {
        guard !isRefreshingServerDiagnostics else {
            print("[RPiRelayVM][Diagnostics] refresh skipped: already running")
            return
        }

        guard let diagnosticsClient else {
            serverDiagnosticsError = (
                initializationError as? LocalizedError
            )?.errorDescription ?? initializationError?.localizedDescription ??
            "Relay diagnostics client is unavailable."
            return
        }

        let started = Date()
        serverDiagnosticsLastAttempt = started
        isRefreshingServerDiagnostics = true
        defer {
            serverDiagnosticsLatency = Date().timeIntervalSince(started)
            isRefreshingServerDiagnostics = false
        }

        do {
            let diagnostics = try await diagnosticsClient.fetch()
            guard !Task.isCancelled else { return }

            serverDiagnostics = diagnostics
            serverDiagnosticsLastSuccess = Date()
            serverDiagnosticsError = nil

            print(
                "[RPiRelayVM][Diagnostics] success checks=\(diagnostics.checks.count) " +
                "failed=\(diagnostics.failedChecks.count) durationMs=\(diagnostics.durationMs ?? -1)"
            )
        } catch is CancellationError {
            print("[RPiRelayVM][Diagnostics] cancelled")
        } catch {
            guard !Task.isCancelled else { return }
            let description = (error as? LocalizedError)?.errorDescription ??
                error.localizedDescription
            serverDiagnosticsError = description
            print("[RPiRelayVM][Diagnostics] ERROR \(description)")
        }
    }

    func clearError() {
        errorMessage = nil
    }

    private func performControl(
        label: String,
        successMessage: String,
        operation: @escaping @Sendable (RelayCGI) async throws -> RelayStatus
    ) async {
        guard !isControlling else {
            print("[RPiRelayVM] control ignored label=\(label) reason=already-busy")
            return
        }

        guard let client else {
            apply(error: initializationError ?? RelayCGIError.missingPiSecret, context: label)
            return
        }

        controlGeneration &+= 1
        let generation = controlGeneration
        isControlling = true
        errorMessage = nil
        lastActionMessage = nil
        print("[RPiRelayVM] control START label=\(label) generation=\(generation)")

        defer {
            if generation == controlGeneration {
                isControlling = false
            }
            print("[RPiRelayVM] control END label=\(label) generation=\(generation)")
        }

        do {
            let response = try await operation(client)
            guard generation == controlGeneration else {
                print("[RPiRelayVM] stale control response dropped generation=\(generation)")
                return
            }
            apply(status: response, context: label)
            lastActionMessage = successMessage
        } catch is CancellationError {
            print("[RPiRelayVM] control cancelled label=\(label)")
        } catch {
            guard generation == controlGeneration else { return }
            apply(error: error, context: label)
        }
    }

    private func apply(status: RelayStatus, context: String) {
        self.status = status
        self.lastSuccessfulRefresh = Date()
        self.successfulRefreshCount += 1
        self.consecutiveFailureCount = 0
        self.errorMessage = status.errors.isEmpty ? nil : status.errors.joined(separator: "\n")
        print("[RPiRelayVM] apply context=\(context) \(status.debugSummary)")
    }

    private func apply(error: Error, context: String) {
        let description = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        errorMessage = description
        lastFailureDate = Date()
        lastFailureDescription = "[\(context)] \(description)"
        failedRefreshCount += 1
        consecutiveFailureCount += 1
        print("[RPiRelayVM] ERROR context=\(context) description=\(description)")
    }

    private static func defaultBaseURL(for device: Device) -> URL {
        var components = URLComponents()
        components.scheme = "http"
        components.host = device.host

        guard let url = components.url else {
            preconditionFailure("[RPiRelayVM] Invalid device host=\(device.host)")
        }
        return url
    }

    private static func resolvePiSecret(for device: Device, baseURL: URL) -> String? {
        let hostCandidates = Array(
            Set([
                device.host,
                baseURL.host ?? ""
            ].filter { !$0.isEmpty })
        )

        let accountCandidates = hostCandidates.flatMap { host in
            [
                "x-pi-secret@\(host)",
                "X-Pi-Secret@\(host)",
                "pi-secret@\(host)",
                "piSecret@\(host)"
            ]
        }

        for account in accountCandidates {
            do {
                if let value = try KeychainService.password(account: account)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !value.isEmpty {
                    print("[RPiRelayVM] Pi secret resolved from Keychain account=\(account) length=\(value.count)")
                    return value
                }
            } catch {
                print("[RPiRelayVM] Keychain lookup failed account=\(account) error=\(error)")
            }
        }

        let defaults = UserDefaults.standard
        for key in ["X-Pi-Secret", "X_PI_SECRET", "piSecret", "pi_secret"] {
            if let value = defaults.string(forKey: key)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !value.isEmpty {
                print("[RPiRelayVM] Pi secret resolved from UserDefaults key=\(key) length=\(value.count)")
                return value
            }
        }

        print(
            "[RPiRelayVM] Pi secret NOT FOUND accounts=\(accountCandidates.joined(separator: ","))"
        )
        return nil
    }
}
