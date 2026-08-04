//
//  SettingsViewModel.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/26/26.
//


import Foundation
import SwiftUI

@MainActor
final class SettingsViewModel: ObservableObject {
    enum Keys {
        static let language = "settings.language"
        static let keepScreenAwakeInShell = "settings.keepScreenAwakeInShell"
        static let shellIdleMinutes = "settings.shellIdleMinutes"
        static let showChangelog = "settings.showChangelog"
        static let temperatureUnit = "settings.temperatureUnit"
        static let lengthUnit = "settings.lengthUnit"
        static let shutdownCommand = "settings.shutdownCommand"
        static let restartCommand = "settings.restartCommand"
    }

    enum Defaults {
        static let language = AppLanguage.english.rawValue
        static let keepScreenAwakeInShell = true
        static let shellIdleMinutes = ShellIdleTime.thirtyMinutes.rawValue
        static let showChangelog = true
        static let temperatureUnit = TemperatureUnit.celsius.rawValue
        static let lengthUnit = LengthUnit.imperial.rawValue
        static let shutdownCommand = "sudo shutdown -h now"
        static let restartCommand = "sudo reboot"
    }

    @Published var language: String {
        didSet { persist(language, forKey: Keys.language) }
    }

    @Published var keepScreenAwakeInShell: Bool {
        didSet { persist(keepScreenAwakeInShell, forKey: Keys.keepScreenAwakeInShell) }
    }

    @Published var shellIdleMinutes: Int {
        didSet { persist(shellIdleMinutes, forKey: Keys.shellIdleMinutes) }
    }

    @Published var showChangelog: Bool {
        didSet { persist(showChangelog, forKey: Keys.showChangelog) }
    }

    @Published var temperatureUnit: String {
        didSet { persist(temperatureUnit, forKey: Keys.temperatureUnit) }
    }

    @Published var lengthUnit: String {
        didSet { persist(lengthUnit, forKey: Keys.lengthUnit) }
    }

    @Published var shutdownCommand: String {
        didSet { persist(shutdownCommand, forKey: Keys.shutdownCommand) }
    }

    @Published var restartCommand: String {
        didSet { persist(restartCommand, forKey: Keys.restartCommand) }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        language = defaults.string(forKey: Keys.language) ?? Defaults.language
        keepScreenAwakeInShell = defaults.object(forKey: Keys.keepScreenAwakeInShell) as? Bool
            ?? Defaults.keepScreenAwakeInShell
        shellIdleMinutes = defaults.object(forKey: Keys.shellIdleMinutes) as? Int
            ?? Defaults.shellIdleMinutes
        showChangelog = defaults.object(forKey: Keys.showChangelog) as? Bool
            ?? Defaults.showChangelog
        temperatureUnit = defaults.string(forKey: Keys.temperatureUnit)
            ?? Defaults.temperatureUnit
        lengthUnit = defaults.string(forKey: Keys.lengthUnit)
            ?? Defaults.lengthUnit
        shutdownCommand = defaults.string(forKey: Keys.shutdownCommand)
            ?? Defaults.shutdownCommand
        restartCommand = defaults.string(forKey: Keys.restartCommand)
            ?? Defaults.restartCommand

        sanitizeLoadedValues()

        print("[SettingsViewModel] Initialized")
        print("[SettingsViewModel] language=\(language)")
        print("[SettingsViewModel] keepScreenAwakeInShell=\(keepScreenAwakeInShell)")
        print("[SettingsViewModel] shellIdleMinutes=\(shellIdleMinutes)")
        print("[SettingsViewModel] showChangelog=\(showChangelog)")
        print("[SettingsViewModel] temperatureUnit=\(temperatureUnit)")
        print("[SettingsViewModel] lengthUnit=\(lengthUnit)")
    }

    func resetSettings() {
        language = Defaults.language
        keepScreenAwakeInShell = Defaults.keepScreenAwakeInShell
        shellIdleMinutes = Defaults.shellIdleMinutes
        showChangelog = Defaults.showChangelog
        temperatureUnit = Defaults.temperatureUnit
        lengthUnit = Defaults.lengthUnit
        shutdownCommand = Defaults.shutdownCommand
        restartCommand = Defaults.restartCommand

        print("[SettingsViewModel] Reset all settings to defaults")
    }

    private func sanitizeLoadedValues() {
        if !AppLanguage.allCases.map(\.rawValue).contains(language) {
            language = Defaults.language
        }

        if !ShellIdleTime.allCases.map(\.rawValue).contains(shellIdleMinutes) {
            shellIdleMinutes = Defaults.shellIdleMinutes
        }

        if !TemperatureUnit.allCases.map(\.rawValue).contains(temperatureUnit) {
            temperatureUnit = Defaults.temperatureUnit
        }

        if !LengthUnit.allCases.map(\.rawValue).contains(lengthUnit) {
            lengthUnit = Defaults.lengthUnit
        }

        if shutdownCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            shutdownCommand = Defaults.shutdownCommand
        }

        if restartCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            restartCommand = Defaults.restartCommand
        }
    }

    private func persist(_ value: Any, forKey key: String) {
        defaults.set(value, forKey: key)
        print("[SettingsViewModel] Persisted key=\(key) value=\(String(describing: value))")
    }
}

enum AppLanguage: String, CaseIterable, Identifiable {
    case english
    case spanish
    case french
    case german

    var id: String { rawValue }

    var title: String {
        switch self {
        case .english: "English"
        case .spanish: "Spanish"
        case .french: "French"
        case .german: "German"
        }
    }
}

enum ShellIdleTime: Int, CaseIterable, Identifiable {
    case fiveMinutes = 5
    case fifteenMinutes = 15
    case thirtyMinutes = 30
    case sixtyMinutes = 60
    case never = 0

    var id: Int { rawValue }

    var title: String {
        rawValue == 0 ? "Never" : "\(rawValue) minutes"
    }
}

enum TemperatureUnit: String, CaseIterable, Identifiable {
    case celsius
    case fahrenheit

    var id: String { rawValue }

    var title: String {
        switch self {
        case .celsius: "Â°C"
        case .fahrenheit: "Â°F"
        }
    }
}

enum LengthUnit: String, CaseIterable, Identifiable {
    case metric
    case imperial

    var id: String { rawValue }

    var title: String {
        switch self {
        case .metric: "Metric (m, cmâ¦)"
        case .imperial: "Imperial (ft, inâ¦)"
        }
    }
}

