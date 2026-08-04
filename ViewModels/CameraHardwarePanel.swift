//
//  CameraHardwarePanel.swift
//  SSHSwiftUIDemo
//
//  Camera preset, Bright Pi controls, hardware diagnostics, and read-only
//  Pi-side stream diagnostics. The normal CameraView UI is not changed.
//

//
//  CameraHardwarePanel.swift
//  SSHSwiftUIDemo
//
//  Camera preset, Bright Pi controls, hardware diagnostics, and read-only
//  Pi-side stream diagnostics. The normal CameraView UI is not changed.
//

import SwiftUI

@MainActor
final class CameraHardwareViewModel: ObservableObject {
    @Published private(set) var preset: CameraPreset = .day
    @Published private(set) var irEnabled = false
    @Published var intensity = 100

    @Published private(set) var diagnostics: CameraHardwareDiagnostics?
    @Published private(set) var piDiagnostics: CameraPiDiagnostics?

    @Published private(set) var isRefreshingHardware = false
    @Published private(set) var isApplyingPreset = false
    @Published private(set) var isApplyingIR = false
    @Published private(set) var isLoadingPiDiagnostics = false

    @Published private(set) var piDiagnosticsLastSuccess: Date?
    @Published private(set) var piDiagnosticsLatency: TimeInterval?

    @Published var errorMessage: String?
    @Published var piDiagnosticsError: String?

    let host: String
    let device: Device?

    private var liveDiagnosticsTask: Task<Void, Never>?

    init(host: String) {
        self.host = host
        self.device = nil
    }

    init(device: Device) {
        self.host = device.host
        self.device = device
    }

    deinit {
        liveDiagnosticsTask?.cancel()
    }

    var isBusy: Bool {
        isRefreshingHardware ||
        isApplyingPreset ||
        isApplyingIR
    }

    var isBrightPiConnected: Bool {
        diagnostics?.brightPiDetected == true
    }

    func startLiveDiagnostics() {
        stopLiveDiagnostics()

        guard device != nil else {
            print(
                "[CameraHardware] Pi-side live diagnostics unavailable: " +
                "panel was initialized with host only"
            )
            return
        }

        liveDiagnosticsTask = Task { [weak self] in
            guard let self else {
                return
            }

            while !Task.isCancelled {
                await self.refreshPiDiagnostics()

                do {
                    try await Task.sleep(for: .seconds(2))
                } catch {
                    break
                }
            }
        }
    }

    func stopLiveDiagnostics() {
        liveDiagnosticsTask?.cancel()
        liveDiagnosticsTask = nil
        isLoadingPiDiagnostics = false
    }

    func refreshAll() async {
        async let hardware: Void = refresh()
        async let stream: Void = refreshPiDiagnostics()

        _ = await (hardware, stream)
    }

    func refresh() async {
        guard !isBusy else {
            print(
                "[CameraHardware] refresh ignored: hardware request active"
            )
            return
        }

        isRefreshingHardware = true

        defer {
            isRefreshingHardware = false
        }

        do {
            let state = try await CameraCGI.hardwareState(
                host: host
            )

            applyHardwareState(state)
            errorMessage = nil

            print(
                "[CameraHardware] refresh SUCCESS " +
                "preset=\(preset.rawValue) " +
                "ir=\(irEnabled) " +
                "intensity=\(intensity) " +
                "brightPiConnected=\(isBrightPiConnected)"
            )
        } catch is CancellationError {
            print(
                "[CameraHardware] refresh cancelled"
            )
        } catch {
            errorMessage = error.localizedDescription

            print(
                "[CameraHardware] refresh ERROR " +
                "error=\(error.localizedDescription)"
            )
        }
    }

    func refreshPiDiagnostics() async {
        guard !isLoadingPiDiagnostics else {
            return
        }

        guard let device else {
            piDiagnosticsError =
                "Pi-side diagnostics require CameraHardwarePanel(device:)."
            return
        }

        let started = Date()

        isLoadingPiDiagnostics = true

        defer {
            piDiagnosticsLatency =
                Date().timeIntervalSince(started)

            isLoadingPiDiagnostics = false
        }

        do {
            piDiagnostics = try await CameraCGI.cameraDiagnostics(
                device: device
            )

            piDiagnosticsLastSuccess = Date()
            piDiagnosticsError = nil
        } catch is CancellationError {
            return
        } catch {
            piDiagnosticsError = error.localizedDescription

            print(
                "[CameraHardware] Pi diagnostics ERROR " +
                "error=\(error.localizedDescription)"
            )
        }
    }

    func setPreset(
        _ requestedPreset: CameraPreset
    ) async {
        guard !isBusy else {
            print(
                "[CameraHardware] setPreset ignored: " +
                "hardware request already active"
            )
            return
        }

        guard requestedPreset != preset else {
            print(
                "[CameraHardware] setPreset ignored: " +
                "already \(requestedPreset.rawValue)"
            )
            return
        }

        let previousPreset = preset

        print(
            "[CameraHardware] setPreset BEGIN " +
            "current=\(previousPreset.rawValue) " +
            "requested=\(requestedPreset.rawValue)"
        )

        /*
         Update immediately so the switch visibly moves.

         The previous value is restored only if the authenticated CGI request
         fails or the Pi confirms a different state.
         */
        preset = requestedPreset
        errorMessage = nil
        isApplyingPreset = true

        defer {
            isApplyingPreset = false
        }

        do {
            let confirmedState = try await CameraCGI.setPreset(
                host: host,
                preset: requestedPreset
            )

            applyHardwareState(confirmedState)
            errorMessage = nil

            print(
                "[CameraHardware] setPreset SUCCESS " +
                "requested=\(requestedPreset.rawValue) " +
                "confirmed=\(confirmedState.preset.rawValue)"
            )
        } catch is CancellationError {
            preset = previousPreset

            print(
                "[CameraHardware] setPreset CANCELLED " +
                "restored=\(previousPreset.rawValue)"
            )
        } catch {
            preset = previousPreset
            errorMessage = error.localizedDescription

            print(
                "[CameraHardware] setPreset ERROR " +
                "requested=\(requestedPreset.rawValue) " +
                "restored=\(previousPreset.rawValue) " +
                "error=\(error.localizedDescription)"
            )
        }
    }

    func togglePreset() async {
        await setPreset(
            preset.toggled
        )
    }

    func setIREnabled(
        _ enabled: Bool
    ) async {
        guard isBrightPiConnected else {
            errorMessage = nil

            print(
                "[CameraHardware] setIREnabled ignored: " +
                "Bright Pi is not connected"
            )
            return
        }

        guard enabled != irEnabled else {
            print(
                "[CameraHardware] setIREnabled ignored: " +
                "already \(enabled ? "on" : "off")"
            )
            return
        }

        await applyIR(
            enabled: enabled,
            intensity: intensity
        )
    }

    func toggleIR() async {
        await setIREnabled(
            !irEnabled
        )
    }

    func applyIntensity() async {
        guard isBrightPiConnected else {
            errorMessage = nil

            print(
                "[CameraHardware] applyIntensity ignored: " +
                "Bright Pi is not connected"
            )
            return
        }

        await applyIR(
            enabled: irEnabled,
            intensity: intensity
        )
    }

    private func applyIR(
        enabled: Bool,
        intensity: Int
    ) async {
        guard !isBusy else {
            print(
                "[CameraHardware] applyIR ignored: " +
                "hardware request already active"
            )
            return
        }

        guard isBrightPiConnected else {
            errorMessage = nil

            print(
                "[CameraHardware] applyIR ignored: " +
                "Bright Pi is not connected"
            )
            return
        }

        let previousEnabled = irEnabled
        let previousIntensity = self.intensity

        let clampedIntensity = min(
            max(intensity, 0),
            100
        )

        print(
            "[CameraHardware] applyIR BEGIN " +
            "enabled=\(enabled) " +
            "intensity=\(clampedIntensity)"
        )

        /*
         Optimistic state update keeps the switch visually responsive.

         The confirmed response replaces these values. Failure restores the
         previous values.
         */
        irEnabled = enabled
        self.intensity = clampedIntensity
        errorMessage = nil
        isApplyingIR = true

        defer {
            isApplyingIR = false
        }

        do {
            let response = try await CameraCGI.setBrightPiIR(
                enabled: enabled,
                intensity: clampedIntensity,
                host: host
            )

            irEnabled = response.brightPiIR
            self.intensity = response.brightPiIntensity
            errorMessage = nil

            print(
                "[CameraHardware] applyIR SUCCESS " +
                "enabled=\(response.brightPiIR) " +
                "intensity=\(response.brightPiIntensity)"
            )

            await refreshAfterIRMutation()
        } catch is CancellationError {
            irEnabled = previousEnabled
            self.intensity = previousIntensity

            print(
                "[CameraHardware] applyIR CANCELLED " +
                "restoredEnabled=\(previousEnabled) " +
                "restoredIntensity=\(previousIntensity)"
            )
        } catch {
            irEnabled = previousEnabled
            self.intensity = previousIntensity
            errorMessage = error.localizedDescription

            print(
                "[CameraHardware] applyIR ERROR " +
                "enabled=\(enabled) " +
                "intensity=\(clampedIntensity) " +
                "restoredEnabled=\(previousEnabled) " +
                "restoredIntensity=\(previousIntensity) " +
                "error=\(error.localizedDescription)"
            )
        }
    }

    private func refreshAfterIRMutation() async {
        do {
            let state = try await CameraCGI.hardwareState(
                host: host
            )

            applyHardwareState(state)

            print(
                "[CameraHardware] post-IR refresh SUCCESS " +
                "preset=\(preset.rawValue) " +
                "ir=\(irEnabled) " +
                "intensity=\(intensity)"
            )
        } catch is CancellationError {
            return
        } catch {
            /*
             The IR mutation itself already succeeded. A secondary diagnostics
             refresh failure must not turn that successful operation into a
             false failure.
             */
            print(
                "[CameraHardware] post-IR refresh ERROR " +
                "error=\(error.localizedDescription)"
            )
        }
    }

    private func applyHardwareState(
        _ state: CameraHardwareState
    ) {
        preset = state.preset
        irEnabled = state.brightPiIR
        intensity = state.brightPiIntensity
        diagnostics = state.diagnostics
    }
}

struct CameraHardwarePanel: View {
    @StateObject private var viewModel: CameraHardwareViewModel

    init(host: String) {
        _viewModel = StateObject(
            wrappedValue: CameraHardwareViewModel(
                host: host
            )
        )
    }

    init(device: Device) {
        _viewModel = StateObject(
            wrappedValue: CameraHardwareViewModel(
                device: device
            )
        )
    }

    var body: some View {
        VStack(
            alignment: .leading,
            spacing: 14
        ) {
            controlsSection

            Divider()

            hardwareDiagnosticsSection

            if viewModel.device != nil {
                Divider()
                piDiagnosticsSection
            }

            if let error = viewModel.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }

            Text(
                "These controls and diagnostics do not start, stop, restart, " +
                "repair, inspect destructively, or modify the HLS stream."
            )
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
        .task {
            await viewModel.refreshAll()
            viewModel.startLiveDiagnostics()
        }
        .onDisappear {
            viewModel.stopLiveDiagnostics()
        }
    }

    private var controlsSection: some View {
        VStack(
            alignment: .leading,
            spacing: 14
        ) {
            presetControl

            Divider()

            brightPiControl

            if viewModel.isBusy {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)

                    Text(hardwareProgressText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var presetControl: some View {
        VStack(
            alignment: .leading,
            spacing: 10
        ) {
            HStack {
                Label(
                    "Camera preset",
                    systemImage:
                        viewModel.preset == .night
                        ? "moon.stars.fill"
                        : "sun.max.fill"
                )

                Spacer()

                Text(viewModel.preset.title)
                    .font(
                        .subheadline.weight(
                            .semibold
                        )
                    )
                    .foregroundStyle(
                        viewModel.preset == .night
                            ? Color.indigo
                            : Color.orange
                    )
            }

            Toggle(
                isOn: Binding(
                    get: {
                        viewModel.preset == .night
                    },
                    set: { isNight in
                        let requestedPreset: CameraPreset =
                            isNight
                            ? .night
                            : .day

                        Task {
                            await viewModel.setPreset(
                                requestedPreset
                            )
                        }
                    }
                )
            ) {
                HStack(spacing: 8) {
                    Text("Day")
                        .fontWeight(
                            viewModel.preset == .day
                                ? .semibold
                                : .regular
                        )
                        .foregroundStyle(
                            viewModel.preset == .day
                                ? Color.primary
                                : Color.secondary
                        )

                    Image(
                        systemName:
                            viewModel.preset == .night
                            ? "arrow.right"
                            : "arrow.left"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    Text("Night")
                        .fontWeight(
                            viewModel.preset == .night
                                ? .semibold
                                : .regular
                        )
                        .foregroundStyle(
                            viewModel.preset == .night
                                ? Color.primary
                                : Color.secondary
                        )
                }
            }
            .toggleStyle(.switch)
            .disabled(
                viewModel.isRefreshingHardware ||
                viewModel.isApplyingPreset ||
                viewModel.isApplyingIR
            )
            .accessibilityLabel(
                "Camera day or night preset"
            )
            .accessibilityValue(
                viewModel.preset.title
            )
        }
    }

    private var brightPiControl: some View {
        VStack(
            alignment: .leading,
            spacing: 10
        ) {
            HStack {
                Label(
                    "Bright Pi infrared",
                    systemImage:
                        viewModel.irEnabled
                        ? "lightbulb.fill"
                        : "lightbulb.slash"
                )

                Spacer()

                Text(brightPiStatusText)
                    .font(
                        .subheadline.weight(
                            .semibold
                        )
                    )
                    .foregroundStyle(
                        brightPiStatusColor
                    )
            }

            Toggle(
                "Illuminate IR LEDs",
                isOn: Binding(
                    get: {
                        viewModel.irEnabled
                    },
                    set: { enabled in
                        Task {
                            await viewModel.setIREnabled(
                                enabled
                            )
                        }
                    }
                )
            )
            .toggleStyle(.switch)
            .disabled(
                viewModel.isBusy ||
                !viewModel.isBrightPiConnected
            )
            .accessibilityValue(
                viewModel.irEnabled
                    ? "On"
                    : "Off"
            )

            if !viewModel.isBrightPiConnected {
                Label(
                    "Bright Pi not connected",
                    systemImage:
                        "exclamationmark.circle"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            VStack(
                alignment: .leading,
                spacing: 6
            ) {
                HStack {
                    Text("IR intensity")

                    Spacer()

                    Text(
                        "\(viewModel.intensity)%"
                    )
                    .font(
                        .subheadline.weight(
                            .semibold
                        )
                    )
                    .monospacedDigit()
                }

                Slider(
                    value: Binding(
                        get: {
                            Double(
                                viewModel.intensity
                            )
                        },
                        set: {
                            viewModel.intensity =
                                Int($0.rounded())
                        }
                    ),
                    in: 0...100,
                    step: 1
                )
                .disabled(
                    viewModel.isBusy ||
                    !viewModel.isBrightPiConnected
                )

                Button("Apply Intensity") {
                    Task {
                        await viewModel.applyIntensity()
                    }
                }
                .buttonStyle(.bordered)
                .disabled(
                    viewModel.isBusy ||
                    !viewModel.isBrightPiConnected
                )
            }
        }
    }

    private var hardwareProgressText: String {
        if viewModel.isApplyingPreset {
            return "Applying camera preset…"
        }

        if viewModel.isApplyingIR {
            return "Applying Bright Pi setting…"
        }

        return "Refreshing hardware state…"
    }

    private var brightPiStatusText: String {
        guard viewModel.isBrightPiConnected else {
            return "Not connected"
        }

        return viewModel.irEnabled
            ? "On"
            : "Off"
    }

    private var brightPiStatusColor: Color {
        guard viewModel.isBrightPiConnected else {
            return .secondary
        }

        return viewModel.irEnabled
            ? .green
            : .secondary
    }

    private var hardwareDiagnosticsSection: some View {
        VStack(
            alignment: .leading,
            spacing: 10
        ) {
            HStack {
                Text("Hardware diagnostics")
                    .font(.headline)

                Spacer()

                Button {
                    Task {
                        await viewModel.refreshAll()
                    }
                } label: {
                    if viewModel.isBusy ||
                       viewModel.isLoadingPiDiagnostics {
                        ProgressView()
                    } else {
                        Image(
                            systemName:
                                "arrow.clockwise"
                        )
                    }
                }
                .buttonStyle(.plain)
                .disabled(
                    viewModel.isBusy ||
                    viewModel.isLoadingPiDiagnostics
                )
            }

            if let diagnostics =
                viewModel.diagnostics {
                Grid(
                    alignment: .leading,
                    horizontalSpacing: 12,
                    verticalSpacing: 5
                ) {
                    diagnosticRow(
                        "Preset file",
                        diagnostics.presetFile
                    )

                    diagnosticRow(
                        "I²C device",
                        diagnostics.i2cDevice
                    )

                    diagnosticRow(
                        "I²C bus",
                        diagnostics.i2cBusPresent
                            ? "Present"
                            : "Missing"
                    )

                    diagnosticRow(
                        "Bright Pi",
                        diagnostics.brightPiDetected
                            ? "Detected"
                            : "Not detected"
                    )

                    diagnosticRow(
                        "LED register",
                        diagnostics.ledRegister.map {
                            String(
                                format: "0x%02X",
                                $0
                            )
                        } ?? "Unavailable"
                    )

                    diagnosticRow(
                        "Gain",
                        diagnostics.gain.map(
                            String.init
                        ) ?? "Unavailable"
                    )

                    diagnosticRow(
                        "IR channels",
                        diagnostics
                            .infraredChannelsOn
                            .isEmpty
                        ? "Off"
                        : diagnostics
                            .infraredChannelsOn
                            .map(String.init)
                            .joined(separator: ", ")
                    )

                    diagnosticRow(
                        "White channels",
                        diagnostics
                            .whiteChannelsOn
                            .isEmpty
                        ? "Off"
                        : diagnostics
                            .whiteChannelsOn
                            .map(String.init)
                            .joined(separator: ", ")
                    )

                    diagnosticRow(
                        "Timestamp",
                        diagnostics.timestamp
                    )
                }
                .font(.caption)

                if !diagnostics.errors.isEmpty {
                    Text(
                        diagnostics.errors.joined(
                            separator: "\n"
                        )
                    )
                    .font(.caption)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                }
            } else if !viewModel.isBusy {
                Text(
                    "Diagnostics have not been loaded."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    private var piDiagnosticsSection: some View {
        VStack(
            alignment: .leading,
            spacing: 12
        ) {
            HStack {
                Text("Pi-side camera diagnostics")
                    .font(.headline)

                Spacer()

                if viewModel.isLoadingPiDiagnostics {
                    ProgressView()
                }
            }

            if let diagnostics =
                viewModel.piDiagnostics {
                piSummary(diagnostics)
                piChecks(diagnostics)
                piProcesses(diagnostics)
                piPaths(diagnostics)
                piPlaylist(diagnostics)
                piSegments(diagnostics)
                piLogs(diagnostics)
            } else if !viewModel.isLoadingPiDiagnostics {
                Text(
                    "Pi-side camera diagnostics have not been loaded."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            if let error =
                viewModel.piDiagnosticsError {
                Text(error)
                    .font(
                        .system(
                            .caption,
                            design: .monospaced
                        )
                    )
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
        }
    }

    private func piSummary(
        _ diagnostics: CameraPiDiagnostics
    ) -> some View {
        Grid(
            alignment: .leading,
            horizontalSpacing: 12,
            verticalSpacing: 5
        ) {
            diagnosticRow(
                "Collector",
                diagnostics.ok
                    ? "Healthy"
                    : "Failed"
            )

            diagnosticRow(
                "Hostname",
                diagnostics.hostname
                    ?? "Unavailable"
            )

            diagnosticRow(
                "Camera processes",
                "\(diagnostics.cameraProcessCount)"
            )

            diagnosticRow(
                "Checks",
                diagnostics.failedChecks.isEmpty
                    ? "\(diagnostics.checks.count) passed"
                    : "\(diagnostics.failedChecks.count) failed"
            )

            diagnosticRow(
                "Playlist",
                diagnostics.playlist?.exists == true
                    ? "Present"
                    : "Missing"
            )

            diagnosticRow(
                "Segments",
                "\(diagnostics.segments.count)"
            )

            diagnosticRow(
                "Latest segment age",
                diagnostics.latestSegmentAge.map {
                    String(
                        format: "%.1f s",
                        $0
                    )
                } ?? "Unavailable"
            )

            diagnosticRow(
                "CGI latency",
                viewModel.piDiagnosticsLatency.map {
                    String(
                        format: "%.0f ms",
                        $0 * 1_000
                    )
                } ?? "Unavailable"
            )
        }
        .font(.caption)
    }

    private func piChecks(
        _ diagnostics: CameraPiDiagnostics
    ) -> some View {
        DisclosureGroup(
            "Automated checks"
        ) {
            VStack(
                alignment: .leading,
                spacing: 10
            ) {
                ForEach(
                    diagnostics.checks
                ) { check in
                    VStack(
                        alignment: .leading,
                        spacing: 3
                    ) {
                        Label(
                            check.summary,
                            systemImage:
                                check.ok
                                ? "checkmark.circle.fill"
                                : "xmark.octagon.fill"
                        )
                        .foregroundStyle(
                            check.ok
                                ? Color.green
                                : Color.red
                        )

                        if let repairHint =
                            check.repairHint,
                           !repairHint.isEmpty {
                            Text(repairHint)
                                .font(.caption2)
                                .foregroundStyle(
                                    .secondary
                                )
                                .textSelection(
                                    .enabled
                                )
                        }
                    }
                }
            }
            .padding(.top, 6)
        }
    }

    private func piProcesses(
        _ diagnostics: CameraPiDiagnostics
    ) -> some View {
        DisclosureGroup(
            "Camera and FFmpeg processes"
        ) {
            VStack(
                alignment: .leading,
                spacing: 8
            ) {
                if diagnostics.processes.isEmpty {
                    Text(
                        "No matching camera processes."
                    )
                    .foregroundStyle(.secondary)
                }

                ForEach(
                    diagnostics.processes
                ) { process in
                    Text(
                        "PID \(process.pid) " +
                        "PPID \(process.ppid ?? -1) " +
                        "USER \(process.user ?? "?") " +
                        "STATE \(process.state ?? "?") " +
                        "AGE \(process.elapsedSeconds ?? -1)s\n" +
                        "\(process.command ?? "")"
                    )
                    .font(
                        .system(
                            .caption2,
                            design: .monospaced
                        )
                    )
                    .textSelection(.enabled)
                }
            }
            .padding(.top, 6)
        }
    }

    private func piPaths(
        _ diagnostics: CameraPiDiagnostics
    ) -> some View {
        DisclosureGroup(
            "FIFOs, PID files, locks, and state"
        ) {
            VStack(
                alignment: .leading,
                spacing: 8
            ) {
                ForEach(
                    diagnostics.fifoAndLockPaths
                ) { path in
                    Text(
                        "\(path.exists ? "✓" : "✗") " +
                        "\(path.path)\n" +
                        "type=\(path.type ?? "?") " +
                        "size=\(path.size ?? 0) " +
                        "age=\(path.ageSeconds.map { String(format: "%.1fs", $0) } ?? "?") " +
                        "owner=\(path.owner ?? "?"):\(path.group ?? "?") " +
                        "mode=\(path.mode ?? "?")"
                    )
                    .font(
                        .system(
                            .caption2,
                            design: .monospaced
                        )
                    )
                    .foregroundStyle(
                        path.exists
                            ? Color.primary
                            : Color.secondary
                    )
                    .textSelection(.enabled)
                }
            }
            .padding(.top, 6)
        }
    }

    private func piPlaylist(
        _ diagnostics: CameraPiDiagnostics
    ) -> some View {
        DisclosureGroup(
            "Playlist file"
        ) {
            if let playlist =
                diagnostics.playlist {
                VStack(
                    alignment: .leading,
                    spacing: 8
                ) {
                    Text(
                        playlistDiagnosticText(
                            playlist
                        )
                    )
                    .font(
                        .system(
                            .caption2,
                            design: .monospaced
                        )
                    )
                    .textSelection(.enabled)

                    if let body = playlist.body,
                       !body.isEmpty {
                        Text(body)
                            .font(
                                .system(
                                    .caption2,
                                    design:
                                        .monospaced
                                )
                            )
                            .textSelection(.enabled)
                    }

                    if let errors = playlist.errors,
                       !errors.isEmpty {
                        Text(
                            errors.joined(
                                separator: "\n"
                            )
                        )
                        .font(
                            .system(
                                .caption2,
                                design:
                                    .monospaced
                            )
                        )
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                    }
                }
                .padding(.top, 6)
            } else {
                Text(
                    "No playlist information."
                )
                .foregroundStyle(.secondary)
            }
        }
    }

    private func playlistDiagnosticText(
        _ playlist: CameraPiDiagnostics.Playlist
    ) -> String {
        let sizeText = String(
            playlist.size ?? 0
        )

        let ageText: String

        if let age = playlist.ageSeconds {
            ageText = String(
                format: "%.1f s",
                age
            )
        } else {
            ageText = "Unavailable"
        }

        let mediaSequenceText: String

        if let mediaSequence =
            playlist.mediaSequence {
            mediaSequenceText = String(
                mediaSequence
            )
        } else {
            mediaSequenceText =
                "Unavailable"
        }

        let targetDurationText: String

        if let targetDuration =
            playlist.targetDuration {
            targetDurationText = String(
                format: "%.1f s",
                targetDuration
            )
        } else {
            targetDurationText =
                "Unavailable"
        }

        let segmentCountText = String(
            playlist.segmentCount ?? 0
        )

        let latestSegmentText =
            playlist.latestSegment
            ?? "Unavailable"

        let latestSegmentExistsText: String

        if let latestSegmentExists =
            playlist.latestSegmentExists {
            latestSegmentExistsText =
                latestSegmentExists
                ? "Yes"
                : "No"
        } else {
            latestSegmentExistsText =
                "Unavailable"
        }

        let endListText: String

        if let hasEndList =
            playlist.hasEndList {
            endListText =
                hasEndList
                ? "Yes"
                : "No"
        } else {
            endListText =
                "Unavailable"
        }

        let lines: [String] = [
            "path=\(playlist.path)",
            "exists=\(playlist.exists ? "Yes" : "No")",
            "size=\(sizeText)",
            "age=\(ageText)",
            "mediaSequence=\(mediaSequenceText)",
            "targetDuration=\(targetDurationText)",
            "segments=\(segmentCountText)",
            "latest=\(latestSegmentText)",
            "latestExists=\(latestSegmentExistsText)",
            "endList=\(endListText)"
        ]

        return lines.joined(
            separator: "\n"
        )
    }

    private func piSegments(
        _ diagnostics: CameraPiDiagnostics
    ) -> some View {
        DisclosureGroup(
            "Recent HLS segments"
        ) {
            VStack(
                alignment: .leading,
                spacing: 8
            ) {
                if diagnostics.segments.isEmpty {
                    Text(
                        "No segment files found."
                    )
                    .foregroundStyle(.secondary)
                }

                ForEach(
                    diagnostics.segments
                ) { segment in
                    Text(
                        "\(segment.name) " +
                        "bytes=\(segment.size ?? 0) " +
                        "age=\(segment.ageSeconds.map { String(format: "%.1fs", $0) } ?? "?") " +
                        "sequence=\(segment.sequence.map(String.init) ?? "?")"
                    )
                    .font(
                        .system(
                            .caption2,
                            design: .monospaced
                        )
                    )
                    .textSelection(.enabled)
                }
            }
            .padding(.top, 6)
        }
    }

    private func piLogs(
        _ diagnostics: CameraPiDiagnostics
    ) -> some View {
        DisclosureGroup(
            "Camera and FFmpeg logs"
        ) {
            VStack(
                alignment: .leading,
                spacing: 12
            ) {
                ForEach(
                    diagnostics.logs
                ) { log in
                    VStack(
                        alignment: .leading,
                        spacing: 4
                    ) {
                        Text(log.path)
                            .font(
                                .caption.bold()
                            )

                        if let error = log.error {
                            Text(error)
                                .font(.caption2)
                                .foregroundStyle(
                                    .red
                                )
                        } else {
                            Text(
                                log.lines.joined(
                                    separator: "\n"
                                )
                            )
                            .font(
                                .system(
                                    .caption2,
                                    design:
                                        .monospaced
                                )
                            )
                            .textSelection(
                                .enabled
                            )
                        }
                    }
                }
            }
            .padding(.top, 6)
        }
    }

    private func diagnosticRow(
        _ label: String,
        _ value: String
    ) -> some View {
        GridRow {
            Text(label)
                .foregroundStyle(.secondary)

            Text(value)
                .textSelection(.enabled)
        }
    }
}
