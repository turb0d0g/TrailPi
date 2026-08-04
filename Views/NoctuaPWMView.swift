//
//  NoctuaPWMView.swift
//  SSHSwiftUIDemo
//
//  Industrial Noctua PWM fan controller.
//  iOS 16+
//

import SwiftUI

public struct NoctuaPWMView: View {
    let device: Device

    @StateObject private var viewModel: NoctuaPWMViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showDiagnostics = false
    @State private var powerSourceExpanded = false

    init(device: Device) {
        self.device = device
        _viewModel = StateObject(
            wrappedValue: NoctuaPWMViewModel(device: device)
        )
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                industrialStatusCard
                liveFanCard
                modeAndDutyCard
                directControlsCard
                hardwareCard

                if let message = viewModel.lastActionMessage {
                    successCard(message)
                }

                if let error = viewModel.lastError, !error.isEmpty {
                    errorCard(error)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 32)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Noctua PWM")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("Noctua PWM")
                    .font(.headline)
                    .onTapGesture(count: 3) {
                        viewModel.updateSnapshotJSONNow()
                        showDiagnostics = true
                    }
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityHint(
                        "Triple tap to open fan diagnostics"
                    )
            }

            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    Task {
                        await viewModel.refreshAll()
                    }
                } label: {
                    if viewModel.isBusy {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(viewModel.isBusy)
                .accessibilityLabel("Refresh fan status")
            }
        }
        .refreshable {
            await viewModel.refreshAll()
        }
        .task {
            viewModel.startPolling(every: 3.0)
        }
        .onDisappear {
            viewModel.stopPolling()
        }
        .sheet(isPresented: $showDiagnostics) {
            NavigationStack {
                NoctuaDiagnosticsSheet(
                    diagnostics: viewModel.diagnostics,
                    backend: viewModel.backend,
                    controllerSource: viewModel.controllerSource,
                    controllerRunning: viewModel.controllerRunning,
                    resolvedBaseURL:
                        viewModel.resolvedBaseURL.absoluteString,
                    throttledRaw: viewModel.throttledRaw,
                    undervoltNow: viewModel.undervoltNow,
                    undervoltHistory: viewModel.undervoltHistory,
                    powerSource: viewModel.powerSource,
                    powerSourceText: viewModel.powerSourceText,
                    powerSourceInputPath:
                        viewModel.powerSourceInputPath,
                    powerSourcePowerMode:
                        viewModel.powerSourcePowerMode,
                    powerInputVoltageV:
                        viewModel.powerInputVoltageV,
                    powerOutputVoltageV:
                        viewModel.powerOutputVoltageV,
                    powerOutputCurrentA:
                        viewModel.powerOutputCurrentA,
                    powerSourceBackend:
                        viewModel.powerSourceBackend,
                    powerSourceClassificationBasis:
                        viewModel.powerSourceClassificationBasis,
                    powerSourceTimestamp:
                        viewModel.powerSourceTimestamp,
                    powerSourceError:
                        viewModel.powerSourceError,
                    lastError: viewModel.lastError,
                    rawJSON: viewModel.latestSnapshotJSON
                )
                .navigationTitle("Fan Diagnostics")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(
                        placement: .topBarTrailing
                    ) {
                        Button("Done") {
                            showDiagnostics = false
                        }
                    }
                }
            }
        }
    }

    // MARK: - Industrial status

    private var industrialStatusCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 16) {
                FanRotorIndicator(
                    rpm: viewModel.rpm,
                    isAvailable: fanIsAvailable,
                    isBusy: viewModel.isBusy,
                    reduceMotion: reduceMotion
                )

                VStack(alignment: .leading, spacing: 5) {
                    Text(deviceDisplayName)
                        .font(.headline)
                        .lineLimit(1)

                    Text(viewModel.statusLabel)
                        .font(
                            .system(
                                size: 30,
                                weight: .bold,
                                design: .rounded
                            )
                        )
                        .foregroundStyle(statusTint)

                    Text(viewModel.operatingSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(
                            horizontal: false,
                            vertical: true
                        )
                }

                Spacer(minLength: 0)

                availabilityBadge
            }

            Divider()

            LazyVGrid(
                columns: [
                    GridItem(
                        .flexible(),
                        alignment: .leading
                    ),
                    GridItem(
                        .flexible(),
                        alignment: .leading
                    )
                ],
                alignment: .leading,
                spacing: 14
            ) {
                diagnosticMetric(
                    title: "SPEED",
                    value: "\(viewModel.rpm) RPM",
                    tint: rpmTint
                )

                diagnosticMetric(
                    title: "MODE",
                    value: modeLabel,
                    tint: modeTint
                )

                diagnosticMetric(
                    title: "DUTY",
                    value: "\(viewModel.effectiveDuty)%",
                    tint: .blue
                )

                diagnosticMetric(
                    title: "TEMP",
                    value: formattedTemperature,
                    tint: temperatureTint
                )

                diagnosticMetric(
                    title: "POWER",
                    value: compactPowerLabel,
                    tint: powerTint
                )

                diagnosticMetric(
                    title: "UPDATED",
                    value: formattedLastUpdate,
                    tint: .secondary
                )
            }

            Button {
                Task {
                    if viewModel.isFanRunning {
                        await viewModel.stopFan()
                    } else if viewModel.mode == .manual {
                        await viewModel.setManual(
                            duty: max(
                                viewModel.manualDuty,
                                30
                            )
                        )
                    } else {
                        await viewModel.setAuto()
                    }
                }
            } label: {
                HStack(spacing: 10) {
                    if viewModel.isBusy {
                        ProgressView()
                            .tint(.white)
                    } else {
                        Image(
                            systemName:
                                viewModel.isFanRunning
                                ? "stop.fill"
                                : "fanblades.fill"
                        )
                    }

                    Text(
                        viewModel.isFanRunning
                            ? "Stop Fan"
                            : "Start Fan"
                    )
                    .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 50)
            }
            .buttonStyle(.borderedProminent)
            .tint(
                viewModel.isFanRunning
                    ? .red
                    : .green
            )
            .disabled(viewModel.isBusy)
        }
        .fanCard()
    }

    private var availabilityBadge: some View {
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
                .fill(
                    availabilityTint.opacity(0.12)
                )
        )
        .overlay {
            Capsule()
                .stroke(
                    availabilityTint.opacity(0.30),
                    lineWidth: 1
                )
        }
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
                .minimumScaleFactor(0.70)
        }
        .frame(
            maxWidth: .infinity,
            alignment: .leading
        )
    }

    // MARK: - Live fan telemetry

    private var liveFanCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionTitle(
                "Live Fan Telemetry",
                systemImage:
                    "gauge.with.dots.needle.67percent"
            )

            HStack(spacing: 12) {
                telemetryTile(
                    title: "RPM",
                    value: "\(viewModel.rpm)",
                    subtitle: fanSpeedDescription,
                    tint: rpmTint
                )

                telemetryTile(
                    title: "CPU TEMP",
                    value: formattedTemperature,
                    subtitle: temperatureDescription,
                    tint: temperatureTint
                )
            }

            HStack(spacing: 12) {
                telemetryTile(
                    title: "CORE VOLTAGE",
                    value: formattedCoreVoltage,
                    subtitle: "Pi core rail",
                    tint: powerTint
                )

                telemetryTile(
                    title: "PWM DUTY",
                    value: "\(viewModel.effectiveDuty)%",
                    subtitle: modeLabel,
                    tint: .blue
                )
            }

            powerStatusPanel
        }
        .fanCard()
    }

    private func telemetryTile(
        title: String,
        value: String,
        subtitle: String,
        tint: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(
                    .system(
                        size: 9,
                        weight: .bold,
                        design: .monospaced
                    )
                )
                .foregroundStyle(.secondary)

            Text(value)
                .font(
                    .system(
                        .title2,
                        design: .rounded
                    )
                    .weight(.bold)
                )
                .foregroundStyle(tint)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.72)

            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.70)
        }
        .frame(
            maxWidth: .infinity,
            alignment: .leading
        )
        .padding(12)
        .background(
            RoundedRectangle(
                cornerRadius: 12,
                style: .continuous
            )
            .fill(tint.opacity(0.08))
        )
    }

    private var powerStatusPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(
                    .easeInOut(duration: 0.22)
                ) {
                    powerSourceExpanded.toggle()
                }
            } label: {
                HStack(spacing: 10) {
                    if viewModel.isPowerSourceLoading {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(
                            systemName: powerSourceSymbol
                        )
                    }

                    VStack(
                        alignment: .leading,
                        spacing: 2
                    ) {
                        Text(viewModel.powerSourceText)
                            .font(
                                .subheadline.weight(
                                    .semibold
                                )
                            )

                        Text(powerConditionDescription)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 8)

                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .rotationEffect(
                            .degrees(
                                powerSourceExpanded
                                    ? 180
                                    : 0
                            )
                        )
                }
                .foregroundStyle(powerTint)
            }
            .buttonStyle(.plain)

            if powerSourceExpanded {
                Divider()

                infoRow(
                    "Input Path",
                    value: formattedPowerInputPath
                )

                infoRow(
                    "Input Voltage",
                    value: formatPowerMetric(
                        viewModel.powerInputVoltageV,
                        unit: "V"
                    )
                )

                infoRow(
                    "Output Voltage",
                    value: formatPowerMetric(
                        viewModel.powerOutputVoltageV,
                        unit: "V"
                    )
                )

                infoRow(
                    "Output Current",
                    value: formatPowerMetric(
                        viewModel.powerOutputCurrentA,
                        unit: "A"
                    )
                )

                infoRow(
                    "Witty Pi Mode",
                    value:
                        viewModel.powerSourcePowerMode
                        .map(String.init) ?? "—"
                )
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(
                cornerRadius: 12,
                style: .continuous
            )
            .fill(powerTint.opacity(0.08))
        )
        .overlay {
            RoundedRectangle(
                cornerRadius: 12,
                style: .continuous
            )
            .stroke(
                powerTint.opacity(0.22),
                lineWidth: 1
            )
        }
    }

    // MARK: - Mode and duty

    private var modeAndDutyCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionTitle(
                "Operating Mode",
                systemImage: "slider.horizontal.3"
            )

            Picker(
                "Mode",
                selection: Binding(
                    get: {
                        viewModel.mode
                    },
                    set: { newValue in
                        Task {
                            switch newValue {
                            case .auto:
                                await viewModel.setAuto()
                            case .manual:
                                await viewModel.setManual(
                                    duty:
                                        viewModel.manualDuty
                                )
                            case .unknown:
                                break
                            }
                        }
                    }
                )
            ) {
                Text("Auto")
                    .tag(NoctuaMode.auto)
                Text("Manual")
                    .tag(NoctuaMode.manual)
            }
            .pickerStyle(.segmented)
            .disabled(viewModel.isBusy)

            if viewModel.mode == .manual {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("Manual PWM Duty")
                            .font(
                                .subheadline.weight(
                                    .semibold
                                )
                            )

                        Spacer()

                        Text(
                            "\(viewModel.manualDuty)%"
                        )
                        .font(
                            .system(
                                .body,
                                design: .monospaced
                            )
                            .weight(.bold)
                        )
                        .foregroundStyle(.blue)
                    }

                    Slider(
                        value: Binding(
                            get: {
                                Double(
                                    viewModel.manualDuty
                                )
                            },
                            set: {
                                viewModel.manualDuty =
                                    Int($0.rounded())
                            }
                        ),
                        in: 0...100,
                        step: 1
                    )
                    .disabled(viewModel.isBusy)

                    HStack(spacing: 8) {
                        dutyButton("-10") {
                            await viewModel.nudge(-10)
                        }

                        dutyButton("-1") {
                            await viewModel.nudge(-1)
                        }

                        Spacer()

                        dutyButton("+1") {
                            await viewModel.nudge(1)
                        }

                        dutyButton("+10") {
                            await viewModel.nudge(10)
                        }
                    }

                    Button {
                        Task {
                            await viewModel.setManual(
                                duty:
                                    viewModel.manualDuty
                            )
                        }
                    } label: {
                        Label(
                            "Apply \(viewModel.manualDuty)% Duty",
                            systemImage:
                                "waveform.path"
                        )
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(viewModel.isBusy)
                }
            } else {
                Text(
                    "Automatic mode lets the Pi-side controller select PWM duty from thermal conditions."
                )
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(
                    horizontal: false,
                    vertical: true
                )
            }
        }
        .fanCard()
    }

    private func dutyButton(
        _ title: String,
        action: @escaping @MainActor () async -> Void
    ) -> some View {
        Button(title) {
            Task {
                await action()
            }
        }
        .buttonStyle(.bordered)
        .disabled(viewModel.isBusy)
    }

    // MARK: - Direct controls

    private var directControlsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            sectionTitle(
                "Direct Control",
                systemImage: "switch.2"
            )

            HStack(spacing: 10) {
                controlButton(
                    title: "Auto",
                    systemImage:
                        "thermometer.medium",
                    tint: .green,
                    disabled:
                        viewModel.mode == .auto
                ) {
                    await viewModel.setAuto()
                }

                controlButton(
                    title: "Manual",
                    systemImage:
                        "slider.horizontal.2.square",
                    tint: .blue,
                    disabled:
                        viewModel.mode == .manual
                ) {
                    await viewModel.setManual(
                        duty:
                            viewModel.manualDuty
                    )
                }

                controlButton(
                    title: "Stop",
                    systemImage: "stop.fill",
                    tint: .red,
                    disabled:
                        !viewModel.isFanRunning
                ) {
                    await viewModel.stopFan()
                }
            }

            Button {
                Task {
                    await viewModel.probe()
                }
            } label: {
                Label(
                    "Run Fan Probe",
                    systemImage:
                        "waveform.path.ecg"
                )
                .fontWeight(.semibold)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
            }
            .buttonStyle(.bordered)
            .disabled(viewModel.isBusy)
        }
        .fanCard()
    }

    private func controlButton(
        title: String,
        systemImage: String,
        tint: Color,
        disabled: Bool,
        action:
            @escaping @MainActor () async -> Void
    ) -> some View {
        Button {
            Task {
                await action()
            }
        } label: {
            VStack(spacing: 7) {
                Image(systemName: systemImage)
                    .font(
                        .title3.weight(.semibold)
                    )

                Text(title)
                    .font(
                        .caption.weight(.semibold)
                    )
            }
            .frame(maxWidth: .infinity)
            .frame(height: 68)
        }
        .buttonStyle(.bordered)
        .tint(tint)
        .disabled(disabled || viewModel.isBusy)
    }

    // MARK: - Hardware

    private var hardwareCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionTitle(
                "Fan Hardware",
                systemImage: "cpu"
            )

            hardwareSection(
                title: "NOCTUA CONNECTIONS"
            ) {
                wireRow(
                    wireColor: .yellow,
                    title: "Yellow Wire",
                    value: "12 V fan power",
                    needsOutline: false
                )

                wireRow(
                    wireColor: .black,
                    title: "Black Wire",
                    value: "Ground",
                    needsOutline: false
                )

                wireRow(
                    wireColor: .green,
                    title: "Green Wire",
                    value:
                        "Tachometer → BCM GPIO \(tachGPIOText)",
                    needsOutline: false
                )

                wireRow(
                    wireColor: .blue,
                    title: "Blue Wire",
                    value:
                        "PWM control → BCM GPIO \(pwmGPIOText)",
                    needsOutline: false
                )
            }

            Divider()

            hardwareSection(
                title: "CONTROL CIRCUIT"
            ) {
                infoRow(
                    "Controller",
                    value:
                        "gpiozero Noctua PWM"
                )

                infoRow(
                    "PWM GPIO",
                    value:
                        diagnosticsGPIO(
                            viewModel.diagnostics?
                                .pwmGPIO
                        )
                )

                infoRow(
                    "Tach GPIO",
                    value:
                        diagnosticsGPIO(
                            viewModel.diagnostics?
                                .tachGPIO
                        )
                )

                infoRow(
                    "Pulses / Revolution",
                    value:
                        viewModel.diagnostics?
                        .pulsesPerRev
                        .map(String.init) ?? "2"
                )

                infoRow(
                    "RPM Sample Window",
                    value:
                        viewModel.diagnostics?
                        .rpmWindowSeconds
                        .map {
                            String(
                                format:
                                    "%.2f seconds",
                                $0
                            )
                        } ?? "—"
                )

                infoRow(
                    "Controller Source",
                    value:
                        viewModel.controllerSource
                )

                infoRow(
                    "Backend",
                    value: viewModel.backend
                )
            }

            Divider()

            hardwareSection(
                title: "CONTROLLER STATUS"
            ) {
                infoRow(
                    "Endpoint",
                    value:
                        viewModel.resolvedBaseURL
                        .absoluteString
                )

                infoRow(
                    "Controller",
                    value:
                        viewModel.controllerRunning
                        ? "RUNNING"
                        : "UNAVAILABLE"
                )

                infoRow(
                    "Polling",
                    value:
                        viewModel.isPolling
                        ? "RUNNING"
                        : "STOPPED"
                )

                infoRow(
                    "Power Source",
                    value:
                        viewModel.powerSourceText
                )

                infoRow(
                    "Throttled Flags",
                    value:
                        viewModel.throttledRaw
                )

                infoRow(
                    "Last Update",
                    value:
                        formattedLastUpdate
                )
            }
        }
        .fanCard()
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
                                Color.secondary
                                    .opacity(0.5),
                                lineWidth: 1
                            )
                    }
                }

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(
                        .subheadline.weight(
                            .semibold
                        )
                    )

                Text(value)
                    .font(
                        .system(
                            .caption,
                            design: .monospaced
                        )
                    )
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)
        }
    }

    // MARK: - Shared rows and cards

    private func sectionTitle(
        _ title: String,
        systemImage: String
    ) -> some View {
        Label(title, systemImage: systemImage)
            .font(.headline)
    }

    private func infoRow(
        _ title: String,
        value: String
    ) -> some View {
        HStack(
            alignment: .firstTextBaseline,
            spacing: 12
        ) {
            Text(title)
                .foregroundStyle(.secondary)

            Spacer(minLength: 12)

            Text(value)
                .font(
                    .system(
                        .subheadline,
                        design: .monospaced
                    )
                )
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }

    private func successCard(
        _ message: String
    ) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(
                systemName: "checkmark.circle.fill"
            )
            .foregroundStyle(.green)

            Text(message)
                .font(.subheadline)

            Spacer()
        }
        .fanCard()
    }

    private func errorCard(
        _ error: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(
                    systemName:
                        "exclamationmark.triangle.fill"
                )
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
        .fanCard()
    }

    // MARK: - Derived display state

    private var deviceDisplayName: String {
        device.name.isEmpty
            ? device.host
            : device.name
    }

    private var fanIsAvailable: Bool {
        viewModel.latestSnapshot != nil &&
        viewModel.lastError == nil
    }

    private var availabilityLabel: String {
        guard viewModel.latestSnapshot != nil else {
            return "UNKNOWN"
        }

        return fanIsAvailable
            ? "ONLINE"
            : "OFFLINE"
    }

    private var availabilityTint: Color {
        guard viewModel.latestSnapshot != nil else {
            return .orange
        }

        return fanIsAvailable
            ? .green
            : .red
    }

    private var statusTint: Color {
        guard fanIsAvailable else {
            return .orange
        }

        return viewModel.isFanRunning
            ? .green
            : .secondary
    }

    private var rpmTint: Color {
        if viewModel.rpm <= 0 {
            return .secondary
        }

        if viewModel.rpm < 500 {
            return .orange
        }

        return .green
    }

    private var temperatureTint: Color {
        guard viewModel.temperatureC.isFinite else {
            return .secondary
        }

        if viewModel.temperatureC >= 80 {
            return .red
        }

        if viewModel.temperatureC >= 65 {
            return .orange
        }

        return .green
    }

    private var powerTint: Color {
        if viewModel.undervoltNow {
            return .red
        }

        if viewModel.undervoltHistory {
            return .orange
        }

        switch viewModel.powerSource {
        case .wall:
            return .green
        case .other:
            return .orange
        case .checking:
            return .blue
        case .unknown:
            return .secondary
        case .unavailable:
            return .red
        }
    }

    private var modeTint: Color {
        switch viewModel.mode {
        case .auto:
            return .green
        case .manual:
            return .blue
        case .unknown:
            return .secondary
        }
    }

    private var modeLabel: String {
        switch viewModel.mode {
        case .auto:
            return "AUTO"
        case .manual:
            return "MANUAL"
        case .unknown:
            return "UNKNOWN"
        }
    }

    private var compactPowerLabel: String {
        if viewModel.undervoltNow {
            return "UNDERVOLT"
        }

        if viewModel.undervoltHistory {
            return "HISTORY"
        }

        return "OK"
    }

    private var fanSpeedDescription: String {
        if viewModel.rpm <= 0 {
            return "Fan stopped"
        }

        if viewModel.rpm < 500 {
            return "Low speed"
        }

        if viewModel.rpm < 1_500 {
            return "Moderate speed"
        }

        return "High speed"
    }

    private var temperatureDescription: String {
        guard viewModel.temperatureC.isFinite else {
            return "Unavailable"
        }

        if viewModel.temperatureC >= 80 {
            return "Critical"
        }

        if viewModel.temperatureC >= 65 {
            return "Elevated"
        }

        return "Normal"
    }

    private var powerConditionDescription: String {
        if viewModel.undervoltNow {
            return "Undervoltage detected now"
        }

        if viewModel.undervoltHistory {
            return "Stable now; history recorded"
        }

        return "No undervoltage detected"
    }

    private var formattedTemperature: String {
        viewModel.temperatureC.isFinite
            ? String(
                format:
                    "%.1f °C",
                viewModel.temperatureC
            )
            : "—"
    }

    private var formattedCoreVoltage: String {
        viewModel.voltageV.isFinite
            ? String(
                format:
                    "%.3f V",
                viewModel.voltageV
            )
            : "—"
    }

    private var formattedLastUpdate: String {
        guard let date =
                viewModel.lastSuccessfulRefresh else {
            return "Never"
        }

        return date.formatted(
            date: .omitted,
            time: .standard
        )
    }

    private var formattedPowerInputPath: String {
        guard let path =
                viewModel.powerSourceInputPath?
            .trimmingCharacters(
                in: .whitespacesAndNewlines
            ),
            !path.isEmpty else {
            return "Unavailable"
        }

        switch path.lowercased() {
        case "usb-c", "usbc", "usb_c":
            return "USB-C"
        case "vin":
            return "VIN"
        case "5v", "5-v":
            return "5 V"
        default:
            return path
                .replacingOccurrences(
                    of: "_",
                    with: " "
                )
                .capitalized
        }
    }

    private var powerSourceSymbol: String {
        switch viewModel.powerSource {
        case .wall:
            return "powerplug.fill"
        case .other:
            return "bolt.horizontal.circle.fill"
        case .checking:
            return "ellipsis.circle.fill"
        case .unknown:
            return "questionmark.circle.fill"
        case .unavailable:
            return "exclamationmark.triangle.fill"
        }
    }

    private var tachGPIOText: String {
        viewModel.diagnostics?
            .tachGPIO
            .map(String.init) ?? "23"
    }

    private var pwmGPIOText: String {
        viewModel.diagnostics?
            .pwmGPIO
            .map(String.init) ?? "18"
    }

    private func diagnosticsGPIO(
        _ gpio: Int?
    ) -> String {
        guard let gpio else {
            return "Not reported"
        }

        return "BCM GPIO \(gpio)"
    }

    private func formatPowerMetric(
        _ value: Double?,
        unit: String
    ) -> String {
        guard let value, value.isFinite else {
            return "—"
        }

        return String(
            format: "%.2f %@",
            value,
            unit
        )
    }
}

// MARK: - Fan rotor indicator

private struct FanRotorIndicator: View {
    let rpm: Int
    let isAvailable: Bool
    let isBusy: Bool
    let reduceMotion: Bool

    @State private var rotation: Double = 0

    private var tint: Color {
        guard isAvailable else {
            return .orange
        }

        return rpm > 0
            ? .green
            : .secondary
    }

    var body: some View {
        ZStack {
            Circle()
                .fill(tint.opacity(0.11))
                .frame(width: 82, height: 82)

            Circle()
                .stroke(
                    tint.opacity(0.25),
                    lineWidth: 2
                )
                .frame(width: 70, height: 70)

            Image(systemName: "fanblades.fill")
                .font(
                    .system(
                        size: 39,
                        weight: .semibold
                    )
                )
                .foregroundStyle(tint)
                .rotationEffect(.degrees(rotation))

            if isBusy {
                ProgressView()
                    .scaleEffect(0.75)
                    .offset(x: 29, y: -29)
            }
        }
        .onAppear {
            updateAnimation()
        }
        .onChange(of: rpm) { _ in
            updateAnimation()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            rpm > 0
                ? "Fan running at \(rpm) RPM"
                : "Fan stopped"
        )
    }

    private func updateAnimation() {
        guard rpm > 0, !reduceMotion else {
            rotation = 0
            return
        }

        rotation = 0

        let duration = max(
            0.25,
            min(
                1.5,
                2_500.0 / Double(rpm)
            )
        )

        withAnimation(
            .linear(duration: duration)
                .repeatForever(
                    autoreverses: false
                )
        ) {
            rotation = 360
        }
    }
}

// MARK: - Diagnostics sheet

private struct NoctuaDiagnosticsSheet: View {
    let diagnostics: NoctuaFanDiagnostics?
    let backend: String
    let controllerSource: String
    let controllerRunning: Bool
    let resolvedBaseURL: String
    let throttledRaw: String
    let undervoltNow: Bool
    let undervoltHistory: Bool
    let powerSource: PiPowerSource
    let powerSourceText: String
    let powerSourceInputPath: String?
    let powerSourcePowerMode: Int?
    let powerInputVoltageV: Double?
    let powerOutputVoltageV: Double?
    let powerOutputCurrentA: Double?
    let powerSourceBackend: String?
    let powerSourceClassificationBasis: String?
    let powerSourceTimestamp: String?
    let powerSourceError: String?
    let lastError: String?
    let rawJSON: String

    private var diagnosticsUnavailable: Bool {
        diagnostics == nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                statusSection
                powerSourceSection
                endpointSection

                chipSection(
                    title: "PWM Chips",
                    systemImage: "waveform",
                    chips:
                        diagnostics?.pwmChips ?? []
                )

                chipSection(
                    title: "GPIO Chips",
                    systemImage: "cpu",
                    chips:
                        diagnostics?.gpioChips ?? []
                )

                configurationSection
                rpmSection

                if let lastError,
                   !lastError.isEmpty {
                    errorSection(lastError)
                }

                rawJSONSection
            }
            .padding(20)
        }
    }

    private var statusSection: some View {
        diagnosticsCard(
            title: "Controller",
            systemImage: "fanblades"
        ) {
            diagnosticRow("Backend", backend)
            diagnosticRow(
                "Source",
                controllerSource
            )
            diagnosticRow(
                "Running",
                controllerRunning
                    ? "true"
                    : "false"
            )
            diagnosticRow(
                "Throttled",
                throttledRaw
            )
            diagnosticRow(
                "Undervolt now",
                undervoltNow
                    ? "true"
                    : "false"
            )
            diagnosticRow(
                "Undervolt history",
                undervoltHistory
                    ? "true"
                    : "false"
            )
        }
    }

    private var powerSourceSection: some View {
        diagnosticsCard(
            title: "Power Source",
            systemImage: powerSourceSymbol
        ) {
            diagnosticRow(
                "State",
                powerSourceText
            )
            diagnosticRow(
                "Kind",
                powerSource.rawValue
            )
            diagnosticRow(
                "Input path",
                powerSourceInputPath ??
                    "unavailable"
            )
            diagnosticRow(
                "Witty Pi mode",
                powerSourcePowerMode
                    .map(String.init) ??
                    "unavailable"
            )
            diagnosticRow(
                "Input voltage",
                formatPowerValue(
                    powerInputVoltageV,
                    unit: "V"
                )
            )
            diagnosticRow(
                "Output voltage",
                formatPowerValue(
                    powerOutputVoltageV,
                    unit: "V"
                )
            )
            diagnosticRow(
                "Output current",
                formatPowerValue(
                    powerOutputCurrentA,
                    unit: "A"
                )
            )
            diagnosticRow(
                "Backend",
                powerSourceBackend ??
                    "unavailable"
            )
            diagnosticRow(
                "Timestamp",
                powerSourceTimestamp ??
                    "unavailable"
            )

            if let basis =
                    powerSourceClassificationBasis,
               !basis.isEmpty {
                Text(basis)
                    .font(
                        .system(
                            .caption,
                            design: .monospaced
                        )
                    )
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

            if let error =
                    powerSourceError,
               !error.isEmpty {
                Text(error)
                    .font(
                        .system(
                            .footnote,
                            design: .monospaced
                        )
                    )
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
            }
        }
    }

    private var endpointSection: some View {
        diagnosticsCard(
            title: "Transport",
            systemImage: "network"
        ) {
            Text(resolvedBaseURL)
                .font(
                    .system(
                        .footnote,
                        design: .monospaced
                    )
                )
                .textSelection(.enabled)

            HStack(spacing: 8) {
                Circle()
                    .fill(
                        lastError == nil
                            ? .green
                            : .orange
                    )
                    .frame(width: 9, height: 9)

                Text(
                    lastError == nil
                        ? "Last request succeeded"
                        : "Last request failed"
                )
                .font(
                    .subheadline.weight(
                        .semibold
                    )
                )
            }
        }
    }

    @ViewBuilder
    private func chipSection(
        title: String,
        systemImage: String,
        chips: [String]
    ) -> some View {
        diagnosticsCard(
            title: title,
            systemImage: systemImage
        ) {
            if diagnosticsUnavailable {
                Label(
                    "Diagnostics unavailable",
                    systemImage:
                        "exclamationmark.triangle.fill"
                )
                .foregroundStyle(.orange)
                .font(
                    .system(
                        .body,
                        design: .monospaced
                    )
                )
            } else if chips.isEmpty {
                Text("none detected")
                    .font(
                        .system(
                            .body,
                            design: .monospaced
                        )
                    )
                    .foregroundStyle(.secondary)
            } else {
                ForEach(
                    chips,
                    id: \.self
                ) { chip in
                    HStack(spacing: 9) {
                        Image(
                            systemName:
                                "checkmark.circle.fill"
                        )
                        .foregroundStyle(.green)

                        Text(chip)
                            .font(
                                .system(
                                    .body,
                                    design:
                                        .monospaced
                                )
                            )
                            .textSelection(
                                .enabled
                            )

                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    private var configurationSection: some View {
        diagnosticsCard(
            title: "Inputs",
            systemImage:
                "slider.horizontal.3"
        ) {
            diagnosticRow(
                "User",
                diagnostics?.user ??
                    "unavailable"
            )
            diagnosticRow(
                "Effective UID",
                diagnostics?.effectiveUID
                    .map(String.init) ??
                    "unavailable"
            )
            diagnosticRow(
                "Tach GPIO",
                diagnostics?.tachGPIO
                    .map(String.init) ??
                    "unavailable"
            )
            diagnosticRow(
                "PWM GPIO",
                diagnostics?.pwmGPIO
                    .map(String.init) ??
                    "unavailable"
            )
            diagnosticRow(
                "Pulses/rev",
                diagnostics?.pulsesPerRev
                    .map(String.init) ??
                    "unavailable"
            )
            diagnosticRow(
                "RPM window",
                diagnostics?
                    .rpmWindowSeconds
                    .map {
                        String(
                            format:
                                "%.3f s",
                            $0
                        )
                    } ?? "unavailable"
            )
            diagnosticRow(
                "RPM helper",
                diagnostics?.rpmHelper ??
                    "unavailable"
            )
            diagnosticRow(
                "vcgencmd",
                diagnostics?
                    .vcgencmdPath ??
                    "unavailable"
            )
        }
    }

    private var rpmSection: some View {
        diagnosticsCard(
            title: "RPM Diagnostics",
            systemImage:
                "gauge.with.dots.needle.67percent"
        ) {
            diagnosticRow(
                "OK",
                diagnostics?
                    .rpmDiagnostics?
                    .ok
                    .map(String.init) ??
                    "unavailable"
            )
            diagnosticRow(
                "RPM",
                diagnostics?
                    .rpmDiagnostics?
                    .rpm
                    .map(String.init) ??
                    "unavailable"
            )
            diagnosticRow(
                "Pulses",
                diagnostics?
                    .rpmDiagnostics?
                    .pulses
                    .map(String.init) ??
                    "unavailable"
            )
            diagnosticRow(
                "Changes",
                diagnostics?
                    .rpmDiagnostics?
                    .changes
                    .map(String.init) ??
                    "unavailable"
            )
            diagnosticRow(
                "High samples",
                diagnostics?
                    .rpmDiagnostics?
                    .high
                    .map(String.init) ??
                    "unavailable"
            )
            diagnosticRow(
                "Low samples",
                diagnostics?
                    .rpmDiagnostics?
                    .low
                    .map(String.init) ??
                    "unavailable"
            )
            diagnosticRow(
                "Elapsed",
                diagnostics?
                    .rpmDiagnostics?
                    .elapsed
                    .map {
                        String(
                            format:
                                "%.6f s",
                            $0
                        )
                    } ?? "unavailable"
            )
        }
    }

    private func errorSection(
        _ error: String
    ) -> some View {
        diagnosticsCard(
            title: "Last Error",
            systemImage:
                "exclamationmark.triangle.fill"
        ) {
            Text(error)
                .font(
                    .system(
                        .footnote,
                        design: .monospaced
                    )
                )
                .foregroundStyle(.orange)
                .textSelection(.enabled)
        }
    }

    private var rawJSONSection: some View {
        diagnosticsCard(
            title: "Raw Snapshot",
            systemImage: "curlybraces"
        ) {
            Text(
                rawJSON.isEmpty
                    ? "No snapshot available"
                    : rawJSON
            )
            .font(
                .system(
                    .caption,
                    design: .monospaced
                )
            )
            .textSelection(.enabled)
            .frame(
                maxWidth: .infinity,
                alignment: .leading
            )
        }
    }

    @ViewBuilder
    private func diagnosticsCard<Content: View>(
        title: String,
        systemImage: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(
                title,
                systemImage: systemImage
            )
            .font(.headline.weight(.bold))

            content()
        }
        .padding(16)
        .frame(
            maxWidth: .infinity,
            alignment: .leading
        )
        .background(.ultraThinMaterial)
        .clipShape(
            RoundedRectangle(
                cornerRadius: 16,
                style: .continuous
            )
        )
    }

    private func diagnosticRow(
        _ title: String,
        _ value: String
    ) -> some View {
        HStack(
            alignment: .firstTextBaseline,
            spacing: 12
        ) {
            Text(title)
                .foregroundStyle(.secondary)

            Spacer(minLength: 12)

            Text(value)
                .font(
                    .system(
                        .body,
                        design: .monospaced
                    )
                )
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }

    private var powerSourceSymbol: String {
        switch powerSource {
        case .wall:
            return "powerplug.fill"
        case .other:
            return "bolt.horizontal.circle.fill"
        case .checking:
            return "ellipsis.circle.fill"
        case .unknown:
            return "questionmark.circle.fill"
        case .unavailable:
            return "exclamationmark.triangle.fill"
        }
    }

    private func formatPowerValue(
        _ value: Double?,
        unit: String
    ) -> String {
        guard let value, value.isFinite else {
            return "unavailable"
        }

        return String(
            format: "%.3f %@",
            value,
            unit
        )
    }
}

// MARK: - Fan card styling

private extension View {
    func fanCard() -> some View {
        self
            .padding(16)
            .background(
                RoundedRectangle(
                    cornerRadius: 16,
                    style: .continuous
                )
                .fill(
                    Color(
                        .secondarySystemGroupedBackground
                    )
                )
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

