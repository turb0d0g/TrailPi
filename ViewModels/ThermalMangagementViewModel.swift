//
//  ThermalMangagementViewModel.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 8/2/26.
//


//
//  ThermalMangagementViewModel.swift
//  SSHSwiftUIDemo
//
//  Thermal-management presentation model backed by the existing
//  NoctuaPWMViewModel and Pi-side Noctua controller.
//  iOS 16+
//

import Combine
import Foundation

@MainActor
final class ThermalMangagementViewModel: ObservableObject {

    let device: Device
    let fan: NoctuaPWMViewModel

    private var cancellables = Set<AnyCancellable>()

    init(device: Device) {
        self.device = device
        self.fan = NoctuaPWMViewModel(device: device)

        print(
            "[ThermalMangagementVM] init device=\(device.name) " +
            "baseURL=\(fan.resolvedBaseURL.absoluteString)"
        )

        // Forward every mutation from the existing production fan model so
        // ThermalMangagementView remains a pure presentation layer.
        fan.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)
    }

    deinit {
        print("[ThermalMangagementVM] deinit device=\(device.name)")
    }

    // MARK: - Lifecycle

    func startPolling(every interval: TimeInterval = 3.0) {
        let safeInterval = max(2.0, interval)

        print(
            "[ThermalMangagementVM] polling START interval=" +
            String(format: "%.2f", safeInterval)
        )

        fan.startPolling(every: safeInterval)
    }

    func stopPolling() {
        print("[ThermalMangagementVM] polling STOP")
        fan.stopPolling()
    }

    func refreshAll() async {
        print("[ThermalMangagementVM] refreshAll START")
        await fan.refreshAll()
        print("[ThermalMangagementVM] refreshAll END")
    }

    // MARK: - Controls

    func setAutomatic() async {
        print("[ThermalMangagementVM] setAutomatic START")
        await fan.setAuto()
        print("[ThermalMangagementVM] setAutomatic END")
    }

    func setManual(duty: Int) async {
        let clamped = min(100, max(0, duty))

        print(
            "[ThermalMangagementVM] setManual START duty=\(clamped)"
        )

        await fan.setManual(duty: clamped)

        print(
            "[ThermalMangagementVM] setManual END duty=\(clamped)"
        )
    }

    func nudge(_ delta: Int) async {
        print("[ThermalMangagementVM] nudge delta=\(delta)")
        await fan.nudge(delta)
    }

    func stopFan() async {
        print("[ThermalMangagementVM] stopFan START")
        await fan.stopFan()
        print("[ThermalMangagementVM] stopFan END")
    }

    func probe() async {
        print("[ThermalMangagementVM] probe START")
        await fan.probe()
        print("[ThermalMangagementVM] probe END")
    }

    // MARK: - Derived thermal state

    var rpm: Int {
        max(0, fan.rpm)
    }

    var isAvailable: Bool {
        fan.latestSnapshot != nil && fan.lastError == nil
    }

    var isFanRunning: Bool {
        rpm > 0
    }

    var effectiveDuty: Int {
        fan.effectiveDuty
    }

    var cpuTemperatureC: Double? {
        guard fan.temperatureC.isFinite else {
            return nil
        }

        return fan.temperatureC
    }

    /// This remains nil until the Pi-side Noctua status payload includes
    /// DS18B20 enclosure telemetry. No synthetic value is substituted.
    var enclosureTemperatureC: Double? {
        nil
    }

    var controllingTemperatureC: Double? {
        let values = [cpuTemperatureC, enclosureTemperatureC].compactMap { $0 }
        return values.max()
    }

    var statusLabel: String {
        guard isAvailable else {
            return "UNAVAILABLE"
        }

        if isFanRunning {
            return "COOLING"
        }

        return "IDLE"
    }

    var statusSubtitle: String {
        guard isAvailable else {
            return "Thermal controller telemetry is unavailable"
        }

        if isFanRunning {
            return "\(rpm) RPM at \(effectiveDuty)% duty"
        }

        switch fan.mode {
        case .auto:
            return "Automatic thermal control is armed"
        case .manual:
            return "Manual mode is selected"
        case .unknown:
            return "Operating mode is unavailable"
        }
    }

    var thermalCondition: ThermalCondition {
        guard let temperature = controllingTemperatureC else {
            return .unknown
        }

        switch temperature {
        case ..<35:
            return .normal
        case 35..<45:
            return .warm
        case 45..<55:
            return .hot
        default:
            return .critical
        }
    }

    var ds18b20StatusText: String {
        enclosureTemperatureC == nil
            ? "Awaiting Pi-side DS18B20 field"
            : "Online"
    }
}

enum ThermalCondition: String {
    case normal = "NORMAL"
    case warm = "WARM"
    case hot = "HOT"
    case critical = "CRITICAL"
    case unknown = "UNKNOWN"
}
