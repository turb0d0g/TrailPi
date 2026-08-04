//
//  RPiRelayView.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/20/26.
//


//
//  RPiRelayView.swift
//  SSHSwiftUIDemo
//
//  Raspberry Pi single-relay controller.
//  iOS 16+
//
/*
import SwiftUI

struct RPiRelayView: View {
    let device: Device

    @StateObject private var viewModel: RPiRelayViewModel

    init(device: Device, baseURL: URL? = nil) {
        self.device = device
        _viewModel = StateObject(
            wrappedValue: RPiRelayViewModel(device: device, baseURL: baseURL)
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                relayStateCard
                directControlsCard
                pulseCard
                hardwareCard

                if let message = viewModel.lastActionMessage {
                    successCard(message)
                }

                if let error = viewModel.errorMessage {
                    errorCard(error)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 32)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("RPi Relay")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    Task { await viewModel.refresh(showSpinner: true) }
                } label: {
                    if viewModel.isRefreshing {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(viewModel.isControlling)
                .accessibilityLabel("Refresh relay status")
            }
        }
        .refreshable {
            await viewModel.refresh(showSpinner: false)
        }
        .task {
            viewModel.startPolling(every: 2.0)
        }
        .onDisappear {
            viewModel.stopPolling()
        }
    }

    private var relayStateCard: some View {
        VStack(spacing: 18) {
            HStack(alignment: .center, spacing: 16) {
                ZStack {
                    Circle()
                        .fill(stateTint.opacity(0.14))
                        .frame(width: 72, height: 72)

                    Image(systemName: viewModel.isOn ? "power.circle.fill" : "power.circle")
                        .font(.system(size: 42, weight: .semibold))
                        .foregroundStyle(stateTint)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(device.name.isEmpty ? device.host : device.name)
                        .font(.headline)
                        .lineLimit(1)

                    Text(viewModel.stateLabel)
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .foregroundStyle(stateTint)

                    Text(stateSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)
            }

            Button {
                Task { await viewModel.setRelay(on: !viewModel.isOn) }
            } label: {
                HStack(spacing: 8) {
                    if viewModel.isControlling {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(systemName: viewModel.isOn ? "power" : "bolt.fill")
                    }

                    Text(viewModel.isOn ? "Turn Relay Off" : "Turn Relay On")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 50)
            }
            .buttonStyle(.borderedProminent)
            .tint(viewModel.isOn ? .red : .green)
            .disabled(viewModel.isBusy || !viewModel.piSecretWasFound)
        }
        .relayCard()
    }

    private var directControlsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle("Direct Control", systemImage: "switch.2")

            HStack(spacing: 10) {
                controlButton(
                    title: "On",
                    systemImage: "bolt.fill",
                    tint: .green,
                    disabled: viewModel.isBusy || viewModel.isOn
                ) {
                    await viewModel.setRelay(on: true)
                }

                controlButton(
                    title: "Off",
                    systemImage: "power",
                    tint: .red,
                    disabled: viewModel.isBusy || !viewModel.isOn
                ) {
                    await viewModel.setRelay(on: false)
                }

                controlButton(
                    title: "Toggle",
                    systemImage: "arrow.triangle.2.circlepath",
                    tint: .blue,
                    disabled: viewModel.isBusy || viewModel.status == nil
                ) {
                    await viewModel.toggleRelay()
                }
            }
        }
        .relayCard()
    }

    private var pulseCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionTitle("Timed Pulse", systemImage: "timer")

            Text("Energize the relay, then automatically turn it off after the selected duration.")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            Stepper(
                value: $viewModel.pulseSeconds,
                in: 0.5...300.0,
                step: 0.5
            ) {
                HStack {
                    Text("Duration")
                    Spacer()
                    Text(viewModel.pulseDescription)
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }

            Button {
                Task { await viewModel.pulseRelay() }
            } label: {
                Label("Start Pulse", systemImage: "waveform.path.ecg")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
            }
            .buttonStyle(.borderedProminent)
            .disabled(viewModel.isBusy || !viewModel.piSecretWasFound)

            if let remaining = viewModel.status?.pulseRemainingSeconds, remaining > 0.0 {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Pulse active — \(remaining, specifier: "%.1f") seconds remaining")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .relayCard()
    }

    private var hardwareCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle("Controller", systemImage: "cpu")

            infoRow("Endpoint", value: viewModel.resolvedBaseURL.absoluteString)
            infoRow("Authentication", value: viewModel.piSecretWasFound ? "Pi secret loaded" : "Pi secret missing")
            infoRow("Daemon", value: viewModel.status?.daemonRunning == true ? "Running" : "Unavailable")
            infoRow("GPIO", value: viewModel.status?.gpio.map(String.init) ?? "—")
            infoRow(
                "Relay Polarity",
                value: viewModel.status?.activeLow.map { $0 ? "Active-low" : "Active-high" } ?? "—"
            )
            infoRow("Boot Policy", value: viewModel.status?.bootPolicy?.uppercased() ?? "OFF")
            infoRow("Last Update", value: formattedLastUpdate)
        }
        .relayCard()
    }

    private func controlButton(
        title: String,
        systemImage: String,
        tint: Color,
        disabled: Bool,
        action: @escaping @MainActor () async -> Void
    ) -> some View {
        Button {
            Task { await action() }
        } label: {
            VStack(spacing: 7) {
                Image(systemName: systemImage)
                    .font(.title3.weight(.semibold))
                Text(title)
                    .font(.caption.weight(.semibold))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 68)
        }
        .buttonStyle(.bordered)
        .tint(tint)
        .disabled(disabled || !viewModel.piSecretWasFound)
    }

    private func sectionTitle(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.headline)
    }

    private func infoRow(_ title: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value)
                .font(.system(.subheadline, design: .monospaced))
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }

    private func successCard(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
            Text(message)
                .font(.subheadline)
            Spacer()
        }
        .relayCard()
    }

    private func errorCard(_ error: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                Text(error)
                    .font(.subheadline)
                    .textSelection(.enabled)
                Spacer()
            }

            Button("Dismiss") {
                viewModel.clearError()
            }
            .font(.caption.weight(.semibold))
        }
        .relayCard()
    }

    private var stateTint: Color {
        guard let status = viewModel.status, status.ok, status.daemonRunning else {
            return .orange
        }
        return status.isOn ? .green : .secondary
    }

    private var stateSubtitle: String {
        if viewModel.isRefreshing && viewModel.status == nil {
            return "Reading relay state…"
        }
        guard viewModel.piSecretWasFound else {
            return "Pi secret not found"
        }
        guard let status = viewModel.status else {
            return "No relay status received"
        }
        guard status.daemonRunning else {
            return "Relay daemon is not responding"
        }
        return status.isOn ? "Relay coil energized" : "Relay coil de-energized"
    }

    private var formattedLastUpdate: String {
        guard let date = viewModel.lastSuccessfulRefresh else { return "Never" }
        return date.formatted(date: .omitted, time: .standard)
    }
}

private extension View {
    func relayCard() -> some View {
        self
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.primary.opacity(0.06), lineWidth: 1)
            )
    }
}
*/

//
//  RPiRelayView.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/20/26.
//
//  Industrial Raspberry Pi single-relay controller.
//  iOS 16+
//

import SwiftUI
import UIKit

struct RPiRelayView: View {
    let device: Device

    @StateObject private var viewModel: RPiRelayViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShowingDiagnostics = false
    @State private var diagnosticsCopied = false

    private let expectedRelayGPIO = 17

    init(device: Device, baseURL: URL? = nil) {
        self.device = device
        _viewModel = StateObject(
            wrappedValue: RPiRelayViewModel(
                device: device,
                baseURL: baseURL
            )
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                industrialStatusCard
                contactDiagramCard
                directControlsCard
                pulseCard
                hardwareCard

                if let message = viewModel.lastActionMessage {
                    successCard(message)
                }

                if let error = viewModel.errorMessage {
                    errorCard(error)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 32)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("RPi Relay")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("RPi Relay")
                    .font(.headline)
                    .onTapGesture(count: 3) {
                        isShowingDiagnostics = true
                    }
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityHint("Triple tap to open relay diagnostics")
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    Task {
                        await viewModel.refresh(showSpinner: true)
                    }
                } label: {
                    if viewModel.isRefreshing {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(viewModel.isControlling)
                .accessibilityLabel("Refresh relay status")
            }
        }
        .refreshable {
            await viewModel.refresh(showSpinner: false)
        }
        .task {
            viewModel.startPolling(every: 2.0)
        }
        .onDisappear {
            viewModel.stopPolling()
        }
        .sheet(isPresented: $isShowingDiagnostics) {
            relayDiagnosticsSheet
        }
    }

    // MARK: - Hidden Diagnostics Sheet

    private var relayDiagnosticsSheet: some View {
        NavigationStack {
            List {
                diagnosticsSummarySection
                diagnosticsConnectionSection
                diagnosticsRelaySection
                diagnosticsLiveHealthSection
                diagnosticsServerChecksSection
                diagnosticsServiceSection
                diagnosticsGPIOSection
                diagnosticsJournalSection
                diagnosticsPollingSection
                diagnosticsFailureSection
                diagnosticsRawSection
                diagnosticsChecklistSection
            }
            .navigationTitle("Relay Diagnostics")
            .navigationBarTitleDisplayMode(.inline)
            .task {
                viewModel.startLiveDiagnostics(every: 1.0)
            }
            .onDisappear {
                viewModel.stopLiveDiagnostics()
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        isShowingDiagnostics = false
                    }
                }

                ToolbarItem(placement: .primaryAction) {
                    Button {
                        UIPasteboard.general.string = relayDiagnosticsReport
                        diagnosticsCopied = true
                    } label: {
                        Image(systemName: diagnosticsCopied ? "checkmark" : "doc.on.doc")
                    }
                    .accessibilityLabel("Copy relay diagnostics")
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    Task {
                        diagnosticsCopied = false
                        async let relayRefresh: Void = viewModel.refresh(showSpinner: true)
                        async let deepRefresh: Void = viewModel.refreshServerDiagnostics()
                        _ = await (relayRefresh, deepRefresh)
                    }
                } label: {
                    HStack {
                        if viewModel.isRefreshing {
                            ProgressView()
                        } else {
                            Image(systemName: "waveform.path.ecg")
                        }
                        Text("Run Live Diagnostic Refresh")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                }
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.isControlling || viewModel.isRefreshing)
                .padding(.horizontal)
                .padding(.top, 8)
                .background(.bar)
            }
        }
    }

    private var diagnosticsSummarySection: some View {
        Section("Overall") {
            diagnosticRow("Availability", availabilityLabel)
            diagnosticRow("Relay State", viewModel.stateLabel)
            diagnosticRow("Commands", relayCommandsDisabled ? "DISABLED" : "ENABLED")
            diagnosticRow("Configuration", gpioConfigurationMismatch ? "GPIO MISMATCH" : "MATCHED")
            diagnosticRow("Authentication", viewModel.piSecretWasFound ? "PI SECRET LOADED" : "PI SECRET MISSING")
        }
    }

    private var diagnosticsConnectionSection: some View {
        Section("Connection") {
            diagnosticRow("Device", deviceDisplayName)
            diagnosticRow("Host", device.host)
            diagnosticRow("Base URL", viewModel.resolvedBaseURL.absoluteString)
            diagnosticRow("Scheme", viewModel.resolvedBaseURL.scheme?.uppercased() ?? "UNKNOWN")
            diagnosticRow("Endpoint Host", viewModel.resolvedBaseURL.host ?? "UNKNOWN")
            diagnosticRow("Port", viewModel.resolvedBaseURL.port.map(String.init) ?? defaultPortDescription)
        }
    }

    private var diagnosticsRelaySection: some View {
        Section("Relay and GPIO") {
            diagnosticRow("Expected GPIO", "BCM GPIO \(expectedRelayGPIO)")
            diagnosticRow("Reported GPIO", reportedGPIODescription)
            diagnosticRow("Control Logic", relayPolarityDescription)
            diagnosticRow("Daemon", daemonLabel)
            diagnosticRow("API OK", viewModel.status?.ok == true ? "TRUE" : "FALSE")
            diagnosticRow("Coil", viewModel.isOn ? "ENERGIZED" : "RELEASED")
            diagnosticRow("Active Contact", activeContactLabel)
        }
    }

    private var diagnosticsLiveHealthSection: some View {
        Section("Live Health — 1 Second") {
            diagnosticStatusRow(
                "Pi Diagnostics",
                value: viewModel.serverDiagnostics?.ok == true ? "ONLINE" : "UNAVAILABLE",
                passes: viewModel.serverDiagnostics?.ok == true
            )
            diagnosticStatusRow(
                "Service",
                value: viewModel.serverDiagnostics?.serviceActiveState.uppercased() ?? "UNKNOWN",
                passes: viewModel.serverDiagnostics?.serviceActiveState == "active"
            )
            diagnosticStatusRow(
                "GPIO Claim",
                value: viewModel.serverDiagnostics?.gpio?.matchingLines?.isEmpty == false
                    ? "VISIBLE"
                    : "NOT VISIBLE",
                passes: viewModel.serverDiagnostics?.gpio?.matchingLines?.isEmpty == false
            )
            diagnosticStatusRow(
                "Automated Checks",
                value: serverCheckSummary,
                passes: viewModel.serverDiagnostics?.failedChecks.isEmpty == true
            )
            diagnosticRow(
                "Endpoint Latency",
                formattedDuration(viewModel.serverDiagnosticsLatency)
            )
            diagnosticRow(
                "Collector Runtime",
                viewModel.serverDiagnostics?.durationMs.map {
                    String(format: "%.0f ms", $0)
                } ?? "NOT RECORDED"
            )
            diagnosticRow(
                "Last Deep Success",
                formattedDiagnosticDate(viewModel.serverDiagnosticsLastSuccess)
            )

            if viewModel.isRefreshingServerDiagnostics {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Refreshing read-only Pi diagnostics…")
                        .foregroundStyle(.secondary)
                }
            }

            if let error = viewModel.serverDiagnosticsError {
                Text(error)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
        }
    }

    private var diagnosticsServerChecksSection: some View {
        Section("Pi-Side Checks") {
            if let checks = viewModel.serverDiagnostics?.checks, !checks.isEmpty {
                ForEach(checks) { check in
                    VStack(alignment: .leading, spacing: 4) {
                        diagnosticCheck(check.id, passes: check.ok)
                        Text(check.summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            } else {
                Text("No Pi-side checks have been received.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var diagnosticsServiceSection: some View {
        Section("Daemon Service") {
            diagnosticRow("Unit", viewModel.serverDiagnostics?.service?.name ?? "UNKNOWN")
            diagnosticRow("Active State", viewModel.serverDiagnostics?.serviceActiveState ?? "UNKNOWN")
            diagnosticRow("Substate", viewModel.serverDiagnostics?.serviceSubState ?? "UNKNOWN")
            diagnosticRow("Main PID", viewModel.serverDiagnostics?.servicePID ?? "UNKNOWN")
            diagnosticRow("Restarts", viewModel.serverDiagnostics?.serviceRestarts ?? "UNKNOWN")

            if let status = viewModel.serverDiagnostics?.service?.status?.stdout,
               !status.isEmpty {
                DisclosureGroup("Full systemctl status") {
                    Text(status)
                        .font(.system(.caption2, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
        }
    }

    private var diagnosticsGPIOSection: some View {
        Section("Live GPIO Ownership") {
            diagnosticRow(
                "Expected BCM",
                viewModel.serverDiagnostics?.expectedGPIO.map(String.init) ?? "UNKNOWN"
            )
            diagnosticRow(
                "Physical Pin",
                viewModel.serverDiagnostics?.gpio?.physicalPin.map(String.init) ?? "UNKNOWN"
            )
            Text(viewModel.serverDiagnostics?.gpioLineDescription ?? "No GPIO diagnostics received.")
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)

            if let pinctrl = viewModel.serverDiagnostics?.gpio?.pinctrl?.stdout,
               !pinctrl.isEmpty {
                Text(pinctrl)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
            }

            if let processes = viewModel.serverDiagnostics?.gpio?.processSearch?.stdout,
               !processes.isEmpty {
                DisclosureGroup("GPIO-related processes") {
                    Text(processes)
                        .font(.system(.caption2, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
        }
    }

    private var diagnosticsJournalSection: some View {
        Section("Recent Relay Journal") {
            if let journal = viewModel.serverDiagnostics?.service?.journal?.stdout,
               !journal.isEmpty {
                Text(journal)
                    .font(.system(.caption2, design: .monospaced))
                    .textSelection(.enabled)
            } else {
                Text("No relay journal output received.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func diagnosticStatusRow(
        _ title: String,
        value: String,
        passes: Bool
    ) -> some View {
        LabeledContent(title) {
            Label(
                value,
                systemImage: passes
                    ? "checkmark.circle.fill"
                    : "xmark.octagon.fill"
            )
            .font(.system(.subheadline, design: .monospaced))
            .foregroundStyle(passes ? Color.green : Color.red)
        }
    }

    private var serverCheckSummary: String {
        guard let diagnostics = viewModel.serverDiagnostics else {
            return "NOT RECEIVED"
        }
        return diagnostics.failedChecks.isEmpty
            ? "\(diagnostics.checks.count) PASSED"
            : "\(diagnostics.failedChecks.count) FAILED"
    }

    private var diagnosticsPollingSection: some View {
        Section("Requests and Polling") {
            diagnosticRow("Polling", viewModel.isPolling ? "RUNNING" : "STOPPED")
            diagnosticRow("Refreshing", viewModel.isRefreshing ? "YES" : "NO")
            diagnosticRow("Controlling", viewModel.isControlling ? "YES" : "NO")
            diagnosticRow("Last Attempt", formattedDiagnosticDate(viewModel.lastRefreshAttempt))
            diagnosticRow("Last Success", formattedDiagnosticDate(viewModel.lastSuccessfulRefresh))
            diagnosticRow("Response Time", formattedDuration(viewModel.lastRefreshDuration))
            diagnosticRow("Successful Requests", String(viewModel.successfulRefreshCount))
            diagnosticRow("Failed Requests", String(viewModel.failedRefreshCount))
            diagnosticRow("Consecutive Failures", String(viewModel.consecutiveFailureCount))
            diagnosticRow("Status Age", statusAgeDescription)
        }
    }

    private var diagnosticsFailureSection: some View {
        Section("Errors") {
            diagnosticRow("Last Failure", formattedDiagnosticDate(viewModel.lastFailureDate))

            if let failure = viewModel.lastFailureDescription, !failure.isEmpty {
                Text(failure)
                    .font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled)
            } else {
                Text("No transport or decoding failure recorded in this view session.")
                    .foregroundStyle(.secondary)
            }

            if let statusErrors = viewModel.status?.errors, !statusErrors.isEmpty {
                ForEach(Array(statusErrors.enumerated()), id: \.offset) { _, error in
                    Text(error)
                        .font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
        }
    }

    private var diagnosticsRawSection: some View {
        Section("Raw Decoded Status") {
            Text(rawStatusDescription)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
        }
    }

    private var diagnosticsChecklistSection: some View {
        Section("Repair Checklist") {
            diagnosticCheck("Pi secret is present", passes: viewModel.piSecretWasFound)
            diagnosticCheck("Relay endpoint returned status", passes: viewModel.status != nil)
            diagnosticCheck("API response reports ok", passes: viewModel.status?.ok == true)
            diagnosticCheck("Relay daemon is running", passes: viewModel.status?.daemonRunning == true)
            diagnosticCheck("Daemon GPIO matches BCM 17", passes: !gpioConfigurationMismatch && viewModel.status?.gpio != nil)
            diagnosticCheck("Control logic was reported", passes: viewModel.status?.activeLow != nil)
            diagnosticCheck("Recent refresh succeeded", passes: isStatusFresh)
        }
    }

    private func diagnosticRow(_ title: String, _ value: String) -> some View {
        LabeledContent(title) {
            Text(value)
                .font(.system(.subheadline, design: .monospaced))
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }

    private func diagnosticCheck(_ title: String, passes: Bool) -> some View {
        Label(title, systemImage: passes ? "checkmark.circle.fill" : "xmark.octagon.fill")
            .foregroundStyle(passes ? Color.green : Color.red)
    }

    private var defaultPortDescription: String {
        switch viewModel.resolvedBaseURL.scheme?.lowercased() {
        case "https": return "443 (default)"
        case "http": return "80 (default)"
        default: return "NOT SPECIFIED"
        }
    }

    private var rawStatusDescription: String {
        guard let status = viewModel.status else {
            return "No RelayStatus object has been decoded."
        }
        return String(reflecting: status)
    }

    private var isStatusFresh: Bool {
        guard let date = viewModel.lastSuccessfulRefresh else { return false }
        return Date().timeIntervalSince(date) <= 10
    }

    private var statusAgeDescription: String {
        guard let date = viewModel.lastSuccessfulRefresh else { return "NEVER" }
        let seconds = max(0, Date().timeIntervalSince(date))
        if seconds < 60 { return String(format: "%.1f seconds", seconds) }
        return String(format: "%.1f minutes", seconds / 60)
    }

    private func formattedDuration(_ duration: TimeInterval?) -> String {
        guard let duration else { return "NOT RECORDED" }
        return String(format: "%.0f ms", duration * 1_000)
    }

    private func formattedDiagnosticDate(_ date: Date?) -> String {
        guard let date else { return "NEVER" }
        return date.formatted(date: .abbreviated, time: .standard)
    }

    private var relayDiagnosticsReport: String {
        let statusErrors = viewModel.status?.errors.joined(separator: " | ") ?? "None"
        return """
        RPi Relay Diagnostics
        Generated: \(Date().formatted(date: .abbreviated, time: .standard))
        Device: \(deviceDisplayName)
        Host: \(device.host)
        Base URL: \(viewModel.resolvedBaseURL.absoluteString)
        Authentication: \(viewModel.piSecretWasFound ? "Pi secret loaded" : "Pi secret missing")
        Availability: \(availabilityLabel)
        API OK: \(viewModel.status?.ok == true)
        Daemon running: \(viewModel.status?.daemonRunning == true)
        Expected GPIO: BCM \(expectedRelayGPIO)
        Reported GPIO: \(viewModel.status?.gpio.map(String.init) ?? "not reported")
        GPIO mismatch: \(gpioConfigurationMismatch)
        Active-low: \(viewModel.status?.activeLow.map(String.init) ?? "not reported")
        Relay state: \(viewModel.stateLabel)
        Coil energized: \(viewModel.isOn)
        Active contact: \(activeContactLabel)
        Polling: \(viewModel.isPolling)
        Refreshing: \(viewModel.isRefreshing)
        Controlling: \(viewModel.isControlling)
        Last attempt: \(formattedDiagnosticDate(viewModel.lastRefreshAttempt))
        Last success: \(formattedDiagnosticDate(viewModel.lastSuccessfulRefresh))
        Response time: \(formattedDuration(viewModel.lastRefreshDuration))
        Successful requests: \(viewModel.successfulRefreshCount)
        Failed requests: \(viewModel.failedRefreshCount)
        Consecutive failures: \(viewModel.consecutiveFailureCount)
        Last failure: \(viewModel.lastFailureDescription ?? "None")
        Status errors: \(statusErrors)
        Pi diagnostics endpoint OK: \(viewModel.serverDiagnostics?.ok == true)
        Pi diagnostics latency: \(formattedDuration(viewModel.serverDiagnosticsLatency))
        Pi diagnostics error: \(viewModel.serverDiagnosticsError ?? "None")
        Pi service: \(viewModel.serverDiagnostics?.service?.name ?? "Unknown")
        Pi service active state: \(viewModel.serverDiagnostics?.serviceActiveState ?? "Unknown")
        Pi service PID: \(viewModel.serverDiagnostics?.servicePID ?? "Unknown")
        Pi service restarts: \(viewModel.serverDiagnostics?.serviceRestarts ?? "Unknown")
        Pi GPIO line: \(viewModel.serverDiagnostics?.gpioLineDescription ?? "Unknown")
        Pi failed checks: \(viewModel.serverDiagnostics?.failedChecks.map(\.summary).joined(separator: " | ") ?? "None")
        Raw status: \(rawStatusDescription)
        """
    }

    // MARK: - Industrial Status

    private var industrialStatusCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 16) {
                RelayCoilIndicator(
                    isEnergized: viewModel.isOn,
                    isAvailable: relayIsAvailable,
                    isBusy: viewModel.isControlling,
                    reduceMotion: reduceMotion
                )

                VStack(alignment: .leading, spacing: 5) {
                    Text(deviceDisplayName)
                        .font(.headline)
                        .lineLimit(1)

                    Text(viewModel.stateLabel)
                        .font(
                            .system(
                                size: 30,
                                weight: .bold,
                                design: .rounded
                            )
                        )
                        .foregroundStyle(stateTint)

                    Text(stateSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)

                relayAvailabilityBadge
            }

            Divider()

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), alignment: .leading),
                    GridItem(.flexible(), alignment: .leading)
                ],
                alignment: .leading,
                spacing: 14
            ) {
                diagnosticMetric(
                    title: "COIL",
                    value: viewModel.isOn ? "ENERGIZED" : "RELEASED",
                    tint: viewModel.isOn ? .green : .secondary
                )

                diagnosticMetric(
                    title: "CONTACT",
                    value: activeContactLabel,
                    tint: activeContactTint
                )

                diagnosticMetric(
                    title: "GPIO",
                    value: compactGPIODescription,
                    tint: gpioConfigurationMismatch ? .orange : .blue
                )

                diagnosticMetric(
                    title: "LOGIC",
                    value: compactPolarityDescription,
                    tint: .secondary
                )

                diagnosticMetric(
                    title: "DAEMON",
                    value: daemonLabel,
                    tint: daemonTint
                )

                diagnosticMetric(
                    title: "UPDATED",
                    value: formattedLastUpdate,
                    tint: .secondary
                )
            }

            Button {
                Task {
                    await viewModel.setRelay(on: !viewModel.isOn)
                }
            } label: {
                HStack(spacing: 10) {
                    if viewModel.isControlling {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(
                            systemName: viewModel.isOn
                                ? "power"
                                : "bolt.fill"
                        )
                    }

                    Text(
                        viewModel.isOn
                            ? "De-Energize Relay"
                            : "Energize Relay"
                    )
                    .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 50)
            }
            .buttonStyle(.borderedProminent)
            .tint(viewModel.isOn ? .red : .green)
            .disabled(relayCommandsDisabled)
        }
        .relayCard()
    }

    private var relayAvailabilityBadge: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(availabilityTint)
                .frame(width: 8, height: 8)

            Text(availabilityLabel)
                .font(.caption2.weight(.bold))
                .foregroundStyle(availabilityTint)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            Capsule()
                .fill(availabilityTint.opacity(0.12))
        )
        .overlay {
            Capsule()
                .stroke(
                    availabilityTint.opacity(0.30),
                    lineWidth: 1
                )
        }
        .accessibilityElement(children: .combine)
    }

    private func diagnosticMetric(
        title: String,
        value: String,
        tint: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(
                    .system(
                        size: 10,
                        weight: .bold,
                        design: .monospaced
                    )
                )
                .foregroundStyle(.secondary)

            Text(value)
                .font(
                    .system(
                        .subheadline,
                        design: .monospaced
                    )
                    .weight(.semibold)
                )
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Live Contact Diagram

    private var contactDiagramCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionTitle(
                "Live Contact Position",
                systemImage: "point.3.connected.trianglepath.dotted"
            )

            RelayContactDiagram(
                isEnergized: viewModel.isOn,
                isAvailable: relayIsAvailable,
                reduceMotion: reduceMotion
            )
            .frame(height: 210)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(contactDiagramAccessibilityLabel)

            HStack(spacing: 10) {
                contactLegend(
                    title: "COM",
                    subtitle: "Common",
                    tint: .blue
                )

                contactLegend(
                    title: "NO",
                    subtitle: "Normally Open",
                    tint: .green
                )

                contactLegend(
                    title: "NC",
                    subtitle: "Normally Closed",
                    tint: .orange
                )
            }

            HStack(alignment: .top, spacing: 10) {
                Image(systemName: currentContactSystemImage)
                    .foregroundStyle(activeContactTint)

                Text(relayContactDescription)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .relayCard()
    }

    private func contactLegend(
        title: String,
        subtitle: String,
        tint: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(
                    .system(
                        .caption,
                        design: .monospaced
                    )
                    .weight(.bold)
                )
                .foregroundStyle(tint)

            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(
            RoundedRectangle(
                cornerRadius: 10,
                style: .continuous
            )
            .fill(tint.opacity(0.08))
        )
    }

    // MARK: - Direct Controls

    private var directControlsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle(
                "Direct Control",
                systemImage: "switch.2"
            )

            HStack(spacing: 10) {
                controlButton(
                    title: "On",
                    systemImage: "bolt.fill",
                    tint: .green,
                    disabled: viewModel.isOn
                ) {
                    await viewModel.setRelay(on: true)
                }

                controlButton(
                    title: "Off",
                    systemImage: "power",
                    tint: .red,
                    disabled: !viewModel.isOn
                ) {
                    await viewModel.setRelay(on: false)
                }

                controlButton(
                    title: "Toggle",
                    systemImage: "arrow.triangle.2.circlepath",
                    tint: .blue,
                    disabled: viewModel.status == nil
                ) {
                    await viewModel.toggleRelay()
                }
            }

            if gpioConfigurationMismatch {
                Text(
                    "Relay controls are disabled until the daemon reports BCM GPIO \(expectedRelayGPIO)."
                )
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .relayCard()
    }

    // MARK: - Timed Pulse

    private var pulseCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionTitle(
                "Timed Pulse",
                systemImage: "timer"
            )

            Text(
                "Energize the relay, then automatically release it after the selected duration."
            )
            .font(.subheadline)
            .foregroundStyle(.secondary)

            Stepper(
                value: $viewModel.pulseSeconds,
                in: 0.5...300.0,
                step: 0.5
            ) {
                HStack {
                    Text("Duration")

                    Spacer()

                    Text(viewModel.pulseDescription)
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }

            Button {
                Task {
                    await viewModel.pulseRelay()
                }
            } label: {
                Label(
                    "Start Pulse",
                    systemImage: "waveform.path.ecg"
                )
                .fontWeight(.semibold)
                .frame(maxWidth: .infinity)
                .frame(height: 46)
            }
            .buttonStyle(.borderedProminent)
            .disabled(relayCommandsDisabled)

            if let remaining = viewModel.status?.pulseRemainingSeconds,
               remaining > 0 {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        ProgressView()

                        Text(
                            "Pulse active — \(remaining, specifier: "%.1f") seconds remaining"
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }

                    ProgressView(
                        value: remaining,
                        total: max(viewModel.pulseSeconds, 0.5)
                    )
                    .tint(.green)
                }
            }
        }
        .relayCard()
    }

    // MARK: - Relay Hardware

    private var hardwareCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionTitle(
                "Relay Hardware",
                systemImage: "cpu"
            )

            hardwareSection(title: "YOUR CONTROL WIRING") {
                wireRow(
                    wireColor: .green,
                    title: "Green Wire",
                    value: "Signal → BCM GPIO\(expectedRelayGPIO)",
                    needsOutline: false
                )

                wireRow(
                    wireColor: .orange,
                    title: "Orange Wire",
                    value: "Power → 5V",
                    needsOutline: false
                )

                wireRow(
                    wireColor: .white,
                    title: "White Wire",
                    value: "Ground → Pi GND",
                    needsOutline: true
                )
            }

            if gpioConfigurationMismatch {
                gpioMismatchWarning
            }

            Divider()

            hardwareSection(title: "CONTROL CIRCUIT") {
                infoRow(
                    "Relay Board",
                    value: "Adafruit Power Relay FeatherWing"
                )

                infoRow(
                    "Coil Voltage",
                    value: "5 VDC"
                )

                infoRow(
                    "Expected GPIO",
                    value: "BCM GPIO \(expectedRelayGPIO)"
                )

                infoRow(
                    "Daemon GPIO",
                    value: reportedGPIODescription
                )

                infoRow(
                    "Control Logic",
                    value: relayPolarityDescription
                )
            }

            Divider()

            hardwareSection(title: "LOAD TERMINALS") {
                wiringRow(
                    marker: "COM",
                    title: "Common",
                    description: "Common switched-load connection",
                    tint: .blue
                )

                wiringRow(
                    marker: "NO",
                    title: "Normally Open",
                    description: "Connected to COM while the relay is energized",
                    tint: .green
                )

                wiringRow(
                    marker: "NC",
                    title: "Normally Closed",
                    description: "Connected to COM while the relay is released",
                    tint: .orange
                )
            }

            Divider()

            hardwareSection(title: "CONTROLLER STATUS") {
                infoRow(
                    "Endpoint",
                    value: viewModel.resolvedBaseURL.absoluteString
                )

                infoRow(
                    "Authentication",
                    value: viewModel.piSecretWasFound
                        ? "Pi secret loaded"
                        : "Pi secret missing"
                )

                infoRow(
                    "Daemon",
                    value: daemonLabel
                )

                infoRow(
                    "Boot Policy",
                    value: viewModel.status?.bootPolicy?
                        .uppercased() ?? "OFF"
                )

                infoRow(
                    "Last Update",
                    value: formattedLastUpdate
                )
            }
        }
        .relayCard()
    }

    private var gpioMismatchWarning: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)

            VStack(alignment: .leading, spacing: 4) {
                Text("GPIO Configuration Mismatch")
                    .font(.subheadline.weight(.semibold))

                Text(
                    """
                    The configured signal wire expects BCM GPIO \
                    \(expectedRelayGPIO), but the relay daemon reports \
                    \(reportedGPIODescription). Correct the wiring or Pi service before \
                    operating the relay.
                    """
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(12)
        .background(
            RoundedRectangle(
                cornerRadius: 12,
                style: .continuous
            )
            .fill(Color.orange.opacity(0.10))
        )
        .overlay {
            RoundedRectangle(
                cornerRadius: 12,
                style: .continuous
            )
            .stroke(
                Color.orange.opacity(0.35),
                lineWidth: 1
            )
        }
    }

    // MARK: - Shared Components

    private func controlButton(
        title: String,
        systemImage: String,
        tint: Color,
        disabled: Bool,
        action: @escaping @MainActor () async -> Void
    ) -> some View {
        Button {
            Task {
                await action()
            }
        } label: {
            VStack(spacing: 7) {
                Image(systemName: systemImage)
                    .font(.title3.weight(.semibold))

                Text(title)
                    .font(.caption.weight(.semibold))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 68)
        }
        .buttonStyle(.bordered)
        .tint(tint)
        .disabled(
            disabled ||
            relayCommandsDisabled
        )
    }

    private func sectionTitle(
        _ title: String,
        systemImage: String
    ) -> some View {
        Label(title, systemImage: systemImage)
            .font(.headline)
    }

    private func hardwareSection<Content: View>(
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(
                    .system(
                        size: 11,
                        weight: .bold,
                        design: .monospaced
                    )
                )
                .foregroundStyle(.secondary)

            content()
        }
    }

    private func infoRow(
        _ title: String,
        value: String
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .foregroundStyle(.secondary)

            Spacer(minLength: 12)

            Text(value)
                .font(.system(.subheadline, design: .monospaced))
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }

    private func wireRow(
        wireColor: Color,
        title: String,
        value: String,
        needsOutline: Bool
    ) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Capsule()
                .fill(wireColor)
                .frame(width: 9, height: 38)
                .overlay {
                    if needsOutline {
                        Capsule()
                            .stroke(
                                Color.secondary.opacity(0.5),
                                lineWidth: 1
                            )
                    }
                }

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))

                Text(value)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)
        }
    }

    private func wiringRow(
        marker: String,
        title: String,
        description: String,
        tint: Color
    ) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(marker)
                .font(
                    .system(
                        .caption,
                        design: .monospaced
                    )
                    .weight(.bold)
                )
                .foregroundStyle(.white)
                .frame(width: 46, height: 30)
                .background(
                    RoundedRectangle(
                        cornerRadius: 7,
                        style: .continuous
                    )
                    .fill(tint)
                )

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))

                Text(description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
    }

    // MARK: - Messages

    private func successCard(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)

            Text(message)
                .font(.subheadline)

            Spacer()
        }
        .relayCard()
    }

    private func errorCard(_ error: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)

                Text(error)
                    .font(.subheadline)
                    .textSelection(.enabled)

                Spacer()
            }

            Button("Dismiss") {
                viewModel.clearError()
            }
            .font(.caption.weight(.semibold))
        }
        .relayCard()
    }

    // MARK: - Derived State

    private var deviceDisplayName: String {
        device.name.isEmpty ? device.host : device.name
    }

    private var relayIsAvailable: Bool {
        guard let status = viewModel.status else {
            return false
        }

        return status.ok && status.daemonRunning
    }

    private var relayCommandsDisabled: Bool {
        viewModel.isBusy ||
        !viewModel.piSecretWasFound ||
        gpioConfigurationMismatch
    }

    private var gpioConfigurationMismatch: Bool {
        guard let reportedGPIO = viewModel.status?.gpio else {
            return false
        }

        return reportedGPIO != expectedRelayGPIO
    }

    private var stateTint: Color {
        guard relayIsAvailable else {
            return .orange
        }

        return viewModel.isOn ? .green : .secondary
    }

    private var stateSubtitle: String {
        if viewModel.isRefreshing && viewModel.status == nil {
            return "Reading relay state…"
        }

        guard viewModel.piSecretWasFound else {
            return "Pi secret not found"
        }

        guard let status = viewModel.status else {
            return "No relay status received"
        }

        guard status.daemonRunning else {
            return "Relay daemon is not responding"
        }

        if gpioConfigurationMismatch {
            return "GPIO mismatch — controls disabled"
        }

        return status.isOn
            ? "Relay coil energized"
            : "Relay coil de-energized"
    }

    private var availabilityLabel: String {
        guard viewModel.piSecretWasFound else {
            return "NO AUTH"
        }

        guard viewModel.status != nil else {
            return "UNKNOWN"
        }

        if gpioConfigurationMismatch {
            return "GPIO ERROR"
        }

        return relayIsAvailable ? "ONLINE" : "OFFLINE"
    }

    private var availabilityTint: Color {
        guard viewModel.piSecretWasFound else {
            return .red
        }

        guard viewModel.status != nil else {
            return .orange
        }

        if gpioConfigurationMismatch {
            return .orange
        }

        return relayIsAvailable ? .green : .red
    }

    private var daemonLabel: String {
        viewModel.status?.daemonRunning == true
            ? "RUNNING"
            : "UNAVAILABLE"
    }

    private var daemonTint: Color {
        viewModel.status?.daemonRunning == true
            ? .green
            : .red
    }

    private var activeContactLabel: String {
        viewModel.isOn ? "COM → NO" : "COM → NC"
    }

    private var activeContactTint: Color {
        viewModel.isOn ? .green : .orange
    }

    private var currentContactSystemImage: String {
        viewModel.isOn
            ? "arrow.up.right.circle.fill"
            : "arrow.down.right.circle.fill"
    }

    private var contactDiagramAccessibilityLabel: String {
        viewModel.isOn
            ? "Relay energized. Common is connected to normally open."
            : "Relay released. Common is connected to normally closed."
    }

    private var reportedGPIODescription: String {
        guard let gpio = viewModel.status?.gpio else {
            return "Not reported"
        }

        return "BCM GPIO \(gpio)"
    }

    private var compactGPIODescription: String {
        guard let gpio = viewModel.status?.gpio else {
            return "—"
        }

        return "BCM \(gpio)"
    }

    private var relayPolarityDescription: String {
        guard let activeLow = viewModel.status?.activeLow else {
            return "Not reported"
        }

        return activeLow ? "Active-low" : "Active-high"
    }

    private var compactPolarityDescription: String {
        guard let activeLow = viewModel.status?.activeLow else {
            return "—"
        }

        return activeLow ? "ACTIVE LOW" : "ACTIVE HIGH"
    }

    private var relayContactDescription: String {
        guard let status = viewModel.status else {
            return "Relay contact state is unavailable."
        }

        guard status.daemonRunning else {
            return """
            The relay daemon is unavailable, so the physical contact state cannot be confirmed.
            """
        }

        if status.isOn {
            return "Coil energized: COM is connected to NO. NC is disconnected."
        }

        return "Coil released: COM is connected to NC. NO is disconnected."
    }

    private var formattedLastUpdate: String {
        guard let date = viewModel.lastSuccessfulRefresh else {
            return "Never"
        }

        return date.formatted(
            date: .omitted,
            time: .standard
        )
    }
}

// MARK: - Animated Relay Coil

private struct RelayCoilIndicator: View {
    let isEnergized: Bool
    let isAvailable: Bool
    let isBusy: Bool
    let reduceMotion: Bool

    @State private var pulseScale: CGFloat = 1.0

    private var tint: Color {
        guard isAvailable else {
            return .orange
        }

        return isEnergized ? .green : .secondary
    }

    var body: some View {
        ZStack {
            Circle()
                .fill(tint.opacity(0.11))
                .frame(width: 82, height: 82)

            Circle()
                .stroke(
                    tint.opacity(isEnergized ? 0.55 : 0.20),
                    lineWidth: 2
                )
                .frame(width: 70, height: 70)
                .scaleEffect(pulseScale)

            VStack(spacing: 2) {
                Image(systemName: "alternatingcurrent")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(tint)
                    .offset(y: isEnergized ? 3 : -3)

                RoundedRectangle(
                    cornerRadius: 2,
                    style: .continuous
                )
                .fill(tint)
                .frame(width: 28, height: 5)
                .offset(y: isEnergized ? 2 : -2)
            }
            .animation(
                reduceMotion
                    ? nil
                    : .spring(
                        response: 0.28,
                        dampingFraction: 0.58
                    ),
                value: isEnergized
            )

            if isBusy {
                ProgressView()
                    .scaleEffect(0.75)
                    .offset(x: 29, y: -29)
            }
        }
        .onAppear {
            updatePulseAnimation()
        }
        .onChange(of: isEnergized) { _ in
            updatePulseAnimation()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            isEnergized
                ? "Relay coil energized"
                : "Relay coil released"
        )
    }

    private func updatePulseAnimation() {
        guard isEnergized, !reduceMotion else {
            withAnimation(.easeOut(duration: 0.15)) {
                pulseScale = 1.0
            }
            return
        }

        pulseScale = 1.0

        withAnimation(
            .easeInOut(duration: 0.85)
                .repeatForever(autoreverses: true)
        ) {
            pulseScale = 1.10
        }
    }
}

// MARK: - Animated Contact Diagram With Mechanical Bounce

private struct RelayContactDiagram: View {
    let isEnergized: Bool
    let isAvailable: Bool
    let reduceMotion: Bool

    private let terminalDiameter: CGFloat = 22

    /// 0.0 is NC; 1.0 is NO.
    @State private var animatedContactPosition: CGFloat = 0.0

    /// Invalidates stale bounce sequences after rapid state changes.
    @State private var transitionGeneration: UInt64 = 0

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size

            let common = CGPoint(
                x: size.width * 0.24,
                y: size.height * 0.50
            )

            let normallyClosed = CGPoint(
                x: size.width * 0.76,
                y: size.height * 0.27
            )

            let normallyOpen = CGPoint(
                x: size.width * 0.76,
                y: size.height * 0.73
            )

            let animatedDestination = interpolatedPoint(
                from: normallyClosed,
                to: normallyOpen,
                progress: animatedContactPosition
            )

            ZStack {
                RoundedRectangle(
                    cornerRadius: 14,
                    style: .continuous
                )
                .fill(Color.primary.opacity(0.025))

                RoundedRectangle(
                    cornerRadius: 14,
                    style: .continuous
                )
                .stroke(
                    Color.primary.opacity(0.08),
                    lineWidth: 1
                )

                contactTrace(
                    from: common,
                    to: normallyClosed,
                    active: !isEnergized,
                    tint: .orange
                )

                contactTrace(
                    from: common,
                    to: normallyOpen,
                    active: isEnergized,
                    tint: .green
                )

                contactArm(
                    from: common,
                    to: animatedDestination
                )

                terminal(
                    point: common,
                    title: "COM",
                    subtitle: "COMMON",
                    tint: .blue,
                    active: true,
                    size: size
                )

                terminal(
                    point: normallyClosed,
                    title: "NC",
                    subtitle: "CLOSED WHEN OFF",
                    tint: .orange,
                    active: !isEnergized,
                    size: size
                )

                terminal(
                    point: normallyOpen,
                    title: "NO",
                    subtitle: "CLOSED WHEN ON",
                    tint: .green,
                    active: isEnergized,
                    size: size
                )

                coilGraphic(size: size)
            }
        }
        .onAppear {
            animatedContactPosition = isEnergized ? 1.0 : 0.0

            print(
                "[RPiRelayView][ContactDiagram] initial-state " +
                "isEnergized=\(isEnergized) " +
                "position=\(animatedContactPosition)"
            )
        }
        .onChange(of: isEnergized) { newValue in
            beginContactTransition(toEnergizedState: newValue)
        }
        .onDisappear {
            transitionGeneration &+= 1

            print(
                "[RPiRelayView][ContactDiagram] disappear " +
                "cancelGeneration=\(transitionGeneration)"
            )
        }
    }

    private func contactArm(
        from start: CGPoint,
        to end: CGPoint
    ) -> some View {
        Path { path in
            path.move(to: start)
            path.addLine(to: end)
        }
        .stroke(
            activeArmTint,
            style: StrokeStyle(
                lineWidth: 6,
                lineCap: .round
            )
        )
        .shadow(
            color: activeArmTint.opacity(
                isAvailable ? 0.40 : 0.0
            ),
            radius: 6
        )
    }

    private var activeArmTint: Color {
        guard isAvailable else {
            return .secondary
        }

        return isEnergized ? .green : .orange
    }

    private func beginContactTransition(
        toEnergizedState energized: Bool
    ) {
        transitionGeneration &+= 1
        let generation = transitionGeneration
        let target: CGFloat = energized ? 1.0 : 0.0

        guard !reduceMotion else {
            animatedContactPosition = target

            print(
                "[RPiRelayView][ContactDiagram] reduce-motion " +
                "isEnergized=\(energized) target=\(target)"
            )
            return
        }

        print(
            "[RPiRelayView][ContactDiagram] transition-start " +
            "generation=\(generation) " +
            "isEnergized=\(energized) " +
            "current=\(animatedContactPosition) " +
            "target=\(target)"
        )

        Task { @MainActor in
            let approachPosition: CGFloat = energized ? 0.94 : 0.06
            let firstRebound: CGFloat = energized ? 0.82 : 0.18
            let secondImpact: CGFloat = energized ? 1.0 : 0.0
            let secondRebound: CGFloat = energized ? 0.95 : 0.05

            guard generation == transitionGeneration else {
                return
            }

            withAnimation(.easeIn(duration: 0.110)) {
                animatedContactPosition = approachPosition
            }

            try? await Task.sleep(nanoseconds: 110_000_000)

            guard generation == transitionGeneration else {
                return
            }

            withAnimation(.easeOut(duration: 0.038)) {
                animatedContactPosition = target
            }

            try? await Task.sleep(nanoseconds: 38_000_000)

            guard generation == transitionGeneration else {
                return
            }

            withAnimation(.easeOut(duration: 0.045)) {
                animatedContactPosition = firstRebound
            }

            try? await Task.sleep(nanoseconds: 45_000_000)

            guard generation == transitionGeneration else {
                return
            }

            withAnimation(.easeIn(duration: 0.035)) {
                animatedContactPosition = secondImpact
            }

            try? await Task.sleep(nanoseconds: 35_000_000)

            guard generation == transitionGeneration else {
                return
            }

            withAnimation(.easeOut(duration: 0.032)) {
                animatedContactPosition = secondRebound
            }

            try? await Task.sleep(nanoseconds: 32_000_000)

            guard generation == transitionGeneration else {
                return
            }

            withAnimation(
                .spring(
                    response: 0.18,
                    dampingFraction: 0.82
                )
            ) {
                animatedContactPosition = target
            }

            print(
                "[RPiRelayView][ContactDiagram] transition-settled " +
                "generation=\(generation) " +
                "isEnergized=\(energized) " +
                "final=\(target)"
            )
        }
    }

    private func interpolatedPoint(
        from start: CGPoint,
        to end: CGPoint,
        progress: CGFloat
    ) -> CGPoint {
        CGPoint(
            x: start.x + ((end.x - start.x) * progress),
            y: start.y + ((end.y - start.y) * progress)
        )
    }

    private func contactTrace(
        from start: CGPoint,
        to end: CGPoint,
        active: Bool,
        tint: Color
    ) -> some View {
        Path { path in
            path.move(to: start)
            path.addLine(to: end)
        }
        .stroke(
            tint.opacity(active ? 0.25 : 0.08),
            style: StrokeStyle(
                lineWidth: active ? 8 : 3,
                lineCap: .round,
                dash: active ? [] : [5, 6]
            )
        )
        .animation(
            reduceMotion
                ? nil
                : .easeInOut(duration: 0.16),
            value: active
        )
    }

    private func terminal(
        point: CGPoint,
        title: String,
        subtitle: String,
        tint: Color,
        active: Bool,
        size: CGSize
    ) -> some View {
        ZStack {
            Circle()
                .fill(
                    active
                        ? tint
                        : Color(.secondarySystemGroupedBackground)
                )
                .frame(
                    width: terminalDiameter,
                    height: terminalDiameter
                )

            Circle()
                .stroke(
                    tint.opacity(active ? 1.0 : 0.45),
                    lineWidth: 3
                )
                .frame(
                    width: terminalDiameter,
                    height: terminalDiameter
                )

            if active {
                Circle()
                    .fill(Color.white)
                    .frame(width: 7, height: 7)
            }

            VStack(
                alignment: point.x < size.width / 2
                    ? .leading
                    : .trailing,
                spacing: 1
            ) {
                Text(title)
                    .font(
                        .system(
                            .caption,
                            design: .monospaced
                        )
                        .weight(.bold)
                    )
                    .foregroundStyle(tint)

                Text(subtitle)
                    .font(
                        .system(
                            size: 8,
                            weight: .semibold,
                            design: .monospaced
                        )
                    )
                    .foregroundStyle(.secondary)
            }
            .fixedSize()
            .offset(
                x: point.x < size.width / 2 ? -5 : 5,
                y: -27
            )
        }
        .position(point)
        .animation(
            reduceMotion
                ? nil
                : .easeInOut(duration: 0.16),
            value: active
        )
    }

    private func coilGraphic(
        size: CGSize
    ) -> some View {
        VStack(spacing: 4) {
            Image(systemName: "alternatingcurrent")
                .font(.system(size: 23, weight: .bold))
                .foregroundStyle(
                    isEnergized
                        ? Color.green
                        : Color.secondary
                )

            Text(isEnergized ? "COIL ON" : "COIL OFF")
                .font(
                    .system(
                        size: 9,
                        weight: .bold,
                        design: .monospaced
                    )
                )
                .foregroundStyle(
                    isEnergized
                        ? Color.green
                        : Color.secondary
                )
        }
        .position(
            x: size.width * 0.50,
            y: size.height * 0.88
        )
        .scaleEffect(isEnergized ? 1.08 : 1.0)
        .animation(
            reduceMotion
                ? nil
                : .spring(
                    response: 0.30,
                    dampingFraction: 0.60
                ),
            value: isEnergized
        )
    }
}

// MARK: - Relay Card Styling

private extension View {
    func relayCard() -> some View {
        self
            .padding(16)
            .background(
                RoundedRectangle(
                    cornerRadius: 16,
                    style: .continuous
                )
                .fill(Color(.secondarySystemGroupedBackground))
            )
            .overlay(
                RoundedRectangle(
                    cornerRadius: 16,
                    style: .continuous
                )
                .stroke(
                    Color.primary.opacity(0.06),
                    lineWidth: 1
                )
            )
    }
}
