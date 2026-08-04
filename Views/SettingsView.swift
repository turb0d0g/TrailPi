//
//  SettingsView.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/26/26.
//


import SwiftUI

struct SettingsView: View {
    
    @AppStorage("settings.keepScreenAwakeInShell") private var keepScreenAwakeInShell = true
    @AppStorage("settings.showChangelog") private var showChangelog = true
    @AppStorage("settings.language") private var language: String = AppLanguage.english.rawValue
    @AppStorage("settings.shellIdleMinutes") private var shellIdleMinutes: Int = 30
    @AppStorage("settings.temperatureUnit") private var temperatureUnit: String = TemperatureUnit.celsius.rawValue
    @AppStorage("settings.lengthUnit") private var lengthUnit: String = LengthUnit.metric.rawValue

    @State private var showingResetConfirmation = false

    var body: some View {
        List {
            Section("General settings") {
                Picker("Language", selection: $language) {
                    ForEach(AppLanguage.allCases, id: \.self) { language in
                        Text(language.title)
                            .tag(language.rawValue)
                    }
                }

                Toggle(
                    "Keep screen on when using the shell",
                    isOn: $keepScreenAwakeInShell
                )

                Picker("Shell idle time", selection: $shellIdleMinutes) {
                    ForEach(
                        Array(ShellIdleTime.allCases),
                        id: \.rawValue
                    ) { (idleTime: ShellIdleTime) in
                        Text(idleTime.title)
                            .tag(idleTime.rawValue)
                    }
                }

                Toggle(
                    "Show changelog on every update",
                    isOn: $showChangelog
                )

                NavigationLink("License") {
                    SettingsTextView(
                        title: "License",
                        message: "Add your application license text here."
                    )
                }

                Button("Reset app", role: .destructive) {
                    showingResetConfirmation = true
                }
            }

            Section("Units of measurement") {
                Picker("Unit of temperature", selection: $temperatureUnit) {
                    ForEach(TemperatureUnit.allCases, id: \.self) { unit in
                        Text(unit.title)
                            .tag(unit.rawValue)
                    }
                }

                Picker("Unit of length", selection: $lengthUnit) {
                    ForEach(LengthUnit.allCases, id: \.self) { unit in
                        Text(unit.title)
                            .tag(unit.rawValue)
                    }
                }
            }

            Section("Technical settings") {
                NavigationLink("Change shutdown / restart commands") {
                    ShutdownRestartCommandsView()
                }

                NavigationLink("Keychain") {
                    KeychainSettingsView()
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            "Reset all app settings?",
            isPresented: $showingResetConfirmation,
            titleVisibility: .visible
        ) {
            Button("Reset Settings", role: .destructive) {
                resetSettings()
            }

            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "This restores the settings on this screen to their defaults. " +
                "Saved devices and credentials are not removed."
            )
        }
    }

    private func resetSettings() {
        language = AppLanguage.english.rawValue
        keepScreenAwakeInShell = true
        shellIdleMinutes = 30
        showChangelog = true
        temperatureUnit = TemperatureUnit.celsius.rawValue
        lengthUnit = LengthUnit.imperial.rawValue

        print("[SettingsView] Reset settings to defaults")
    }
}
/*
private enum AppLanguage: String, CaseIterable, Identifiable {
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

private enum ShellIdleTime: Int, CaseIterable, Identifiable {
    case fiveMinutes = 5
    case fifteenMinutes = 15
    case thirtyMinutes = 30
    case sixtyMinutes = 60
    case never = 0

    var id: Int { rawValue }
    var minutes: Int { rawValue }

    var title: String {
        rawValue == 0 ? "Never" : "\(rawValue) minutes"
    }
}

private enum TemperatureUnit: String, CaseIterable, Identifiable {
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

private enum LengthUnit: String, CaseIterable, Identifiable {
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
*/
private struct ShutdownRestartCommandsView: View {
    @AppStorage("settings.shutdownCommand") private var shutdownCommand = "sudo shutdown -h now"
    @AppStorage("settings.restartCommand") private var restartCommand = "sudo reboot"

    var body: some View {
        Form {
            Section("Shutdown") {
                TextField("Shutdown command", text: $shutdownCommand, axis: .vertical)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }

            Section("Restart") {
                TextField("Restart command", text: $restartCommand, axis: .vertical)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
        }
        .navigationTitle("Power Commands")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct KeychainSettingsView: View {
    var body: some View {
        SettingsTextView(
            title: "Keychain",
            message: "Credentials stored by the app remain managed by KeychainService."
        )
    }
}

private struct SettingsTextView: View {
    let title: String
    let message: String

    var body: some View {
        ScrollView {
            Text(message)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview {
    NavigationStack {
        SettingsView()
    }
}
