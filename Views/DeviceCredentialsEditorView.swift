//
//  DeviceCredentialsEditorView.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/14/26.
//


import SwiftUI

struct DeviceCredentialsEditorView: View {
    let device: Device

    @Environment(\.dismiss) private var dismiss

    @State private var lanSecret = ""
    @State private var tunnelURLString = ""
    @State private var tunnelSecret = ""
    @State private var useLANSecretForTunnel = true
    @State private var revealLANSecret = false
    @State private var revealTunnelSecret = false

    @State private var isLoading = true
    @State private var isTesting = false
    @State private var lanTestResult: CGITestResult = .idle
    @State private var tunnelTestResult: CGITestResult = .idle
    @State private var alertTitle = ""
    @State private var alertMessage = ""
    @State private var showAlert = false

    private var lanHost: String {
        device.host.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var tunnelHost: String? {
        Self.normalizedHost(from: tunnelURLString)
    }

    private var effectiveTunnelSecret: String {
        useLANSecretForTunnel
            ? lanSecret.trimmingCharacters(in: .whitespacesAndNewlines)
            : tunnelSecret.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool {
        !isLoading &&
        !isTesting &&
        !lanSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        lanTestResult == .success &&
        (tunnelHost == nil || tunnelTestResult == .success)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("LAN CGI Authentication") {
                    LabeledContent("Host", value: lanHost)
                    LabeledContent("Keychain account") {
                        Text(KeychainService.piSecretAccount(forHost: lanHost))
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                    }

                    secretField(
                        title: "LAN X-Pi-Secret",
                        text: $lanSecret,
                        isRevealed: $revealLANSecret
                    )

                    testRow(
                        title: "Test LAN CGI",
                        result: lanTestResult,
                        disabled: isTesting || lanSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ) {
                        Task { await testLAN() }
                    }
                }

                Section {
                    TextField("Public URL, e.g. https://remote.hairpi.org", text: $tunnelURLString)
                        .textInputAutocapitalization(.never)
                        .disableAutocorrection(true)
                        .keyboardType(.URL)
                        .onChange(of: tunnelURLString) { _ in
                            tunnelTestResult = .idle
                            loadTunnelSecretForCurrentHost()
                        }

                    if let tunnelHost {
                        LabeledContent("Derived host", value: tunnelHost)
                        LabeledContent("Keychain account") {
                            Text(KeychainService.piSecretAccount(forHost: tunnelHost))
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }

                        Toggle("Use LAN secret for tunnel", isOn: $useLANSecretForTunnel)
                            .onChange(of: useLANSecretForTunnel) { _ in
                                tunnelTestResult = .idle
                            }

                        if !useLANSecretForTunnel {
                            secretField(
                                title: "Tunnel X-Pi-Secret",
                                text: $tunnelSecret,
                                isRevealed: $revealTunnelSecret
                            )
                        }

                        testRow(
                            title: "Test Tunnel CGI",
                            result: tunnelTestResult,
                            disabled: isTesting || effectiveTunnelSecret.isEmpty
                        ) {
                            Task { await testTunnel() }
                        }
                    } else if !tunnelURLString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("Enter a valid URL or hostname.")
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text("Tunnel CGI Authentication")
                } footer: {
                    Text("The tunnel hostname is derived directly from the configured public URL. Secrets remain in Keychain and are never written into the Device model.")
                }
            }
            .navigationTitle("Edit Credentials")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(!canSave)
                }
            }
            .overlay {
                if isLoading {
                    ProgressView("Loading credentialsâ¦")
                        .padding(18)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .alert(alertTitle, isPresented: $showAlert) {
                Button("OK", role: .cancel) { }
            } message: {
                Text(alertMessage)
            }
            .task { loadCredentials() }
        }
    }

    @MainActor
    private func loadCredentials() {
        defer { isLoading = false }
        do {
            lanSecret = try KeychainService.piSecret(forHost: lanHost) ?? ""
            print("[DeviceCredentialsEditor][LOAD] LAN account=\(KeychainService.piSecretAccount(forHost: lanHost)) present=\(!lanSecret.isEmpty)")
        } catch {
            presentError(title: "Could Not Read LAN Secret", error: error)
        }
        loadTunnelSecretForCurrentHost()
    }

    @MainActor
    private func loadTunnelSecretForCurrentHost() {
        guard let host = tunnelHost else {
            tunnelSecret = ""
            return
        }
        do {
            tunnelSecret = try KeychainService.piSecret(forHost: host) ?? ""
            print("[DeviceCredentialsEditor][LOAD] tunnel account=\(KeychainService.piSecretAccount(forHost: host)) present=\(!tunnelSecret.isEmpty)")
        } catch {
            presentError(title: "Could Not Read Tunnel Secret", error: error)
        }
    }

    @MainActor
    private func testLAN() async {
        isTesting = true
        lanTestResult = .running
        defer { isTesting = false }

        guard let url = URL(string: "http://\(lanHost)/cgi-bin/cgitest.cgi") else {
            lanTestResult = .failure("Invalid LAN URL")
            return
        }

        lanTestResult = await authenticatedCGITest(url: url, secret: lanSecret)
    }

    @MainActor
    private func testTunnel() async {
        isTesting = true
        tunnelTestResult = .running
        defer { isTesting = false }

        guard let host = tunnelHost else {
            tunnelTestResult = .failure("Invalid tunnel host")
            return
        }

        let scheme = URL(string: tunnelURLString)?.scheme ?? "https"
        guard let url = URL(string: "\(scheme)://\(host)/cgi-bin/cgitest.cgi") else {
            tunnelTestResult = .failure("Invalid tunnel URL")
            return
        }

        tunnelTestResult = await authenticatedCGITest(url: url, secret: effectiveTunnelSecret)
    }

    private func authenticatedCGITest(url: URL, secret: String) async -> CGITestResult {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 12
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(secret.trimmingCharacters(in: .whitespacesAndNewlines), forHTTPHeaderField: "X-Pi-Secret")

        print("[DeviceCredentialsEditor][CGI-TEST] begin url=\(url.absoluteString) secretLength=\(secret.utf8.count)")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failure("Non-HTTP response")
            }

            let body = String(decoding: data.prefix(700), as: UTF8.self)
            print("[DeviceCredentialsEditor][CGI-TEST] status=\(http.statusCode) bytes=\(data.count) bodyHead=\(body)")

            guard (200...299).contains(http.statusCode) else {
                if http.statusCode == 401 || http.statusCode == 403 {
                    return .failure("Credentials rejected (HTTP \(http.statusCode))")
                }
                return .failure("HTTP \(http.statusCode)")
            }

            guard !data.isEmpty else {
                return .failure("Empty response")
            }

            return .success
        } catch is CancellationError {
            return .failure("Cancelled")
        } catch {
            print("[DeviceCredentialsEditor][CGI-TEST] failure url=\(url.absoluteString) error=\(error.localizedDescription)")
            return .failure(error.localizedDescription)
        }
    }

    private func save() {
        do {
            try KeychainService.savePiSecret(lanSecret, forHost: lanHost)
            print("[DeviceCredentialsEditor][SAVE] LAN account=\(KeychainService.piSecretAccount(forHost: lanHost))")

            if let tunnelHost {
                try KeychainService.savePiSecret(effectiveTunnelSecret, forHost: tunnelHost)
                print("[DeviceCredentialsEditor][SAVE] tunnel account=\(KeychainService.piSecretAccount(forHost: tunnelHost))")
            }

            dismiss()
        } catch {
            presentError(title: "Could Not Save Credentials", error: error)
        }
    }

    private func presentError(title: String, error: Error) {
        alertTitle = title
        alertMessage = error.localizedDescription
        showAlert = true
    }

    @ViewBuilder
    private func secretField(title: String, text: Binding<String>, isRevealed: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            Group {
                if isRevealed.wrappedValue {
                    TextField(title, text: text)
                } else {
                    SecureField(title, text: text)
                }
            }
            .textInputAutocapitalization(.never)
            .disableAutocorrection(true)

            Button {
                isRevealed.wrappedValue.toggle()
            } label: {
                Image(systemName: isRevealed.wrappedValue ? "eye.slash" : "eye")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private func testRow(
        title: String,
        result: CGITestResult,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                switch result {
                case .idle:
                    EmptyView()
                case .running:
                    ProgressView()
                case .success:
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                case .failure:
                    Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                }
            }
        }
        .disabled(disabled)

        if case .failure(let message) = result {
            Text(message)
                .font(.caption)
                .foregroundStyle(.red)
        }
    }

    private static func normalizedHost(from rawValue: String) -> String? {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let url = URL(string: trimmed), let host = url.host, !host.isEmpty {
            return host.lowercased()
        }

        if let url = URL(string: "https://\(trimmed)"), let host = url.host, !host.isEmpty {
            return host.lowercased()
        }

        return nil
    }
}

enum CGITestResult: Equatable {
    case idle
    case running
    case success
    case failure(String)
}