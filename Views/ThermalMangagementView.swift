//
//  ThermalMangagementView.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 8/2/26.
//


//
//  ThermalMangagementView.swift
//  SSHSwiftUIDemo
//
//  Thermal-management dashboard matching the visual language of
//  NoctuaPWMView. The fan animation follows reported RPM exactly:
//  RPM zero stops immediately; no synthetic coast-down is applied.
//  iOS 16+
//

import SwiftUI

struct ThermalMangagementView: View {

    let device: Device

    @StateObject private var viewModel: ThermalMangagementViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(device: Device) {
        self.device = device
        _viewModel = StateObject(
            wrappedValue: ThermalMangagementViewModel(device: device)
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                thermalStatusCard
                temperatureCard
                operatingModeCard
                directControlsCard
                hardwareCard

                if let message = viewModel.fan.lastActionMessage,
                   !message.isEmpty {
                    successCard(message)
                }

                if let error = viewModel.fan.lastError,
                   !error.isEmpty {
                    errorCard(error)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 32)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Thermal Management")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    Task {
                        await viewModel.refreshAll()
                    }
                } label: {
                    if viewModel.fan.isBusy {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(viewModel.fan.isBusy)
                .accessibilityLabel("Refresh thermal status")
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
    }

    // MARK: - Primary status

    private var thermalStatusCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 16) {
                ThermalFanRotorIndicator(
                    rpm: viewModel.rpm,
                    isAvailable: viewModel.isAvailable,
                    isBusy: viewModel.fan.isBusy,
                    reduceMotion: reduceMotion
                )

                VStack(alignment: .leading, spacing: 5) {
                    Text(device.name)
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

                    Text(viewModel.statusSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)

                availabilityBadge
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
                metric(
                    title: "FAN SPEED",
                    value: "\(viewModel.rpm) RPM",
                    tint: rpmTint
                )

                metric(
                    title: "PWM DUTY",
                    value: "\(viewModel.effectiveDuty)%",
                    tint: .blue
                )

                metric(
                    title: "CPU TEMP",
                    value: formatTemperature(viewModel.cpuTemperatureC),
                    tint: temperatureTint(
                        viewModel.cpuTemperatureC
                    )
                )

                metric(
                    title: "ENCLOSURE",
                    value: formatTemperature(
                        viewModel.enclosureTemperatureC
                    ),
                    tint: temperatureTint(
                        viewModel.enclosureTemperatureC
                    )
                )

                metric(
                    title: "MODE",
                    value: modeLabel,
                    tint: modeTint
                )

                metric(
                    title: "CONDITION",
                    value: viewModel.thermalCondition.rawValue,
                    tint: conditionTint
                )
            }
        }
        .thermalCard()
    }

    private var availabilityBadge: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(viewModel.isAvailable ? Color.green : Color.orange)
                .frame(width: 8, height: 8)

            Text(viewModel.isAvailable ? "ONLINE" : "UNAVAILABLE")
                .font(.caption2.weight(.bold))
                .foregroundStyle(
                    viewModel.isAvailable ? Color.green : Color.orange
                )
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            Capsule()
                .fill(
                    (viewModel.isAvailable ? Color.green : Color.orange)
                        .opacity(0.12)
                )
        )
    }

    // MARK: - Temperature telemetry

    private var temperatureCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionTitle(
                "Thermal Telemetry",
                systemImage: "thermometer.medium"
            )

            HStack(spacing: 12) {
                telemetryTile(
                    title: "CPU",
                    value: formatTemperature(viewModel.cpuTemperatureC),
                    subtitle: "Pi processor",
                    tint: temperatureTint(viewModel.cpuTemperatureC)
                )

                telemetryTile(
                    title: "ENCLOSURE",
                    value: formatTemperature(
                        viewModel.enclosureTemperatureC
                    ),
                    subtitle: "DS18B20 ambient probe",
                    tint: temperatureTint(
                        viewModel.enclosureTemperatureC
                    )
                )
            }

            HStack(spacing: 12) {
                telemetryTile(
                    title: "FAN",
                    value: "\(viewModel.rpm) RPM",
                    subtitle: viewModel.isFanRunning
                        ? "Tachometer active"
                        : "Stopped",
                    tint: rpmTint
                )

                telemetryTile(
                    title: "CONTROL",
                    value: "\(viewModel.effectiveDuty)%",
                    subtitle: modeLabel,
                    tint: .blue
                )
            }

            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "sensor.fill")
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 3) {
                    Text("DS18B20")
                        .font(.subheadline.weight(.semibold))

                    Text(viewModel.ds18b20StatusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.secondary.opacity(0.07))
            )
        }
        .thermalCard()
    }

    // MARK: - Operating mode

    private var operatingModeCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionTitle(
                "Operating Mode",
                systemImage: "slider.horizontal.3"
            )

            Picker(
                "Mode",
                selection: Binding(
                    get: { viewModel.fan.mode },
                    set: { newValue in
                        Task {
                            switch newValue {
                            case .auto:
                                await viewModel.setAutomatic()
                            case .manual:
                                await viewModel.setManual(
                                    duty: viewModel.fan.manualDuty
                                )
                            case .unknown:
                                break
                            }
                        }
                    }
                )
            ) {
                Text("Auto").tag(NoctuaMode.auto)
                Text("Manual").tag(NoctuaMode.manual)
            }
            .pickerStyle(.segmented)
            .disabled(viewModel.fan.isBusy)

            if viewModel.fan.mode == .manual {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("Manual PWM Duty")
                            .font(.subheadline.weight(.semibold))

                        Spacer()

                        Text("\(viewModel.fan.manualDuty)%")
                            .font(
                                .system(.body, design: .monospaced)
                                    .weight(.bold)
                            )
                            .foregroundStyle(.blue)
                    }

                    Slider(
                        value: Binding(
                            get: {
                                Double(viewModel.fan.manualDuty)
                            },
                            set: {
                                viewModel.fan.manualDuty =
                                    Int($0.rounded())
                            }
                        ),
                        in: 0...100,
                        step: 1
                    )
                    .disabled(viewModel.fan.isBusy)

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
                                duty: viewModel.fan.manualDuty
                            )
                        }
                    } label: {
                        Label(
                            "Apply \(viewModel.fan.manualDuty)% Duty",
                            systemImage: "waveform.path"
                        )
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(viewModel.fan.isBusy)
                }
            } else {
                Text(
                    "Automatic mode delegates fan duty to the existing Pi-side thermal controller."
                )
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
        }
        .thermalCard()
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
                    systemImage: "thermometer.medium",
                    tint: .green,
                    disabled: viewModel.fan.mode == .auto
                ) {
                    await viewModel.setAutomatic()
                }

                controlButton(
                    title: "Manual",
                    systemImage: "slider.horizontal.2.square",
                    tint: .blue,
                    disabled: viewModel.fan.mode == .manual
                ) {
                    await viewModel.setManual(
                        duty: viewModel.fan.manualDuty
                    )
                }

                controlButton(
                    title: "Stop",
                    systemImage: "stop.fill",
                    tint: .red,
                    disabled: !viewModel.isFanRunning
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
                    "Run Thermal Probe",
                    systemImage: "waveform.path.ecg"
                )
                .fontWeight(.semibold)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
            }
            .buttonStyle(.bordered)
            .disabled(viewModel.fan.isBusy)
        }
        .thermalCard()
    }

    // MARK: - Hardware

    private var hardwareCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionTitle(
                "Thermal Hardware",
                systemImage: "cpu"
            )

            infoRow(
                title: "PWM output",
                value: "BCM GPIO 18"
            )

            infoRow(
                title: "Tachometer input",
                value: "BCM GPIO 23"
            )

            infoRow(
                title: "DS18B20 data",
                value: "BCM GPIO 4"
            )

            infoRow(
                title: "Fan supply",
                value: "12 V via 5 V boost converter"
            )

            infoRow(
                title: "Backend",
                value: viewModel.fan.backend
            )

            infoRow(
                title: "Endpoint",
                value: viewModel.fan.resolvedBaseURL.absoluteString
            )
        }
        .thermalCard()
    }

    // MARK: - Shared UI

    private func metric(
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
                    .system(.subheadline, design: .monospaced)
                        .weight(.semibold)
                )
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.70)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
                    .system(.title2, design: .rounded)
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
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(tint.opacity(0.08))
        )
    }

    private func sectionTitle(
        _ title: String,
        systemImage: String
    ) -> some View {
        Label(title, systemImage: systemImage)
            .font(.headline)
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
        .disabled(viewModel.fan.isBusy)
    }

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
        .disabled(disabled || viewModel.fan.isBusy)
    }

    private func infoRow(
        title: String,
        value: String
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            Spacer(minLength: 12)

            Text(value)
                .font(.system(.subheadline, design: .monospaced))
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }

    private func successCard(_ message: String) -> some View {
        Label(message, systemImage: "checkmark.circle.fill")
            .font(.subheadline)
            .foregroundStyle(.green)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.green.opacity(0.10))
            )
    }

    private func errorCard(_ error: String) -> some View {
        Label(error, systemImage: "exclamationmark.triangle.fill")
            .font(.subheadline)
            .foregroundStyle(.red)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.red.opacity(0.10))
            )
    }

    // MARK: - Formatting

    private var modeLabel: String {
        switch viewModel.fan.mode {
        case .auto:
            return "AUTO"
        case .manual:
            return "MANUAL"
        case .unknown:
            return "UNKNOWN"
        }
    }

    private var modeTint: Color {
        switch viewModel.fan.mode {
        case .auto:
            return .green
        case .manual:
            return .blue
        case .unknown:
            return .orange
        }
    }

    private var rpmTint: Color {
        guard viewModel.isAvailable else {
            return .orange
        }

        return viewModel.rpm > 0 ? .green : .secondary
    }

    private var statusTint: Color {
        guard viewModel.isAvailable else {
            return .orange
        }

        return viewModel.isFanRunning ? .green : .secondary
    }

    private var conditionTint: Color {
        switch viewModel.thermalCondition {
        case .normal:
            return .green
        case .warm:
            return .yellow
        case .hot:
            return .orange
        case .critical:
            return .red
        case .unknown:
            return .secondary
        }
    }

    private func temperatureTint(_ value: Double?) -> Color {
        guard let value else {
            return .secondary
        }

        switch value {
        case ..<35:
            return .green
        case 35..<45:
            return .yellow
        case 45..<55:
            return .orange
        default:
            return .red
        }
    }

    private func formatTemperature(_ value: Double?) -> String {
        guard let value else {
            return "—"
        }

        return String(format: "%.1f°C", value)
    }
}

// MARK: - Rotor indicator

private struct ThermalFanRotorIndicator: View {
    let rpm: Int
    let isAvailable: Bool
    let isBusy: Bool
    let reduceMotion: Bool

    @State private var rotation: Double = 0

    private var tint: Color {
        guard isAvailable else {
            return .orange
        }

        return rpm > 0 ? .green : .secondary
    }

    var body: some View {
        ZStack {
            Circle()
                .fill(tint.opacity(0.11))
                .frame(width: 82, height: 82)

            Circle()
                .stroke(tint.opacity(0.25), lineWidth: 2)
                .frame(width: 70, height: 70)

            Image(systemName: "fanblades.fill")
                .font(.system(size: 39, weight: .semibold))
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
        .onChange(of: reduceMotion) { _ in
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
        // The UI follows reported telemetry exactly. A zero RPM report
        // immediately removes the repeating animation—no coast-down.
        guard rpm > 0, !reduceMotion else {
            withAnimation(nil) {
                rotation = 0
            }
            return
        }

        withAnimation(nil) {
            rotation = 0
        }

        let duration = max(
            0.25,
            min(1.5, 2_500.0 / Double(rpm))
        )

        withAnimation(
            .linear(duration: duration)
                .repeatForever(autoreverses: false)
        ) {
            rotation = 360
        }
    }
}

// MARK: - Card styling

private extension View {
    func thermalCard() -> some View {
        self
            .padding(18)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Color.secondary.opacity(0.12), lineWidth: 1)
            }
    }
}
