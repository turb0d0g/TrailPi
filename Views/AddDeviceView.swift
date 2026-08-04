//
//  AddDeviceView.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/26/25.
//  Updated on 11/06/25: matches current Device struct (lteHost:String, no tunnelPort),
//  restores Test Connection button, KeychainService integration, robust async save.
//

//
//  AddDeviceView.swift
//  SSHSwiftUIDemo
//
//  Supports three configurations:
//   1. SSH/LAN only
//   2. SSH/LAN plus a public HTTP/HTTPS endpoint
//   3. Public HTTP/HTTPS endpoint only
//
//  A web-only device can be saved after a real authenticated tunnel CGI test.
//  SSH and LAN CGI tests are required only when an SSH/LAN host is configured.
//

//
//  AddDeviceView.swift
//  SSHSwiftUIDemo
//
//  Supports three configurations:
//   1. SSH/LAN only
//   2. SSH/LAN plus a public HTTP/HTTPS endpoint
//   3. Public HTTP/HTTPS endpoint only
//
//  A web-only device can be saved after a real authenticated tunnel CGI test.
//  SSH and LAN CGI tests are required only when an SSH/LAN host is configured.
//

import Foundation
import SwiftUI

struct AddDeviceView: View {
    // MARK: - Environment

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var devicesVM: DevicesViewModel

    // MARK: - Device identity

    @State private var name = ""

    // MARK: - SSH / LAN endpoint

    @State private var sshHost = ""
    @State private var sshPort = "22"
    @State private var username = ""
    @State private var sshPassword = ""
    @State private var revealSSHPassword = false

    // MARK: - CGI authentication

    /// Secret used for the direct LAN endpoint when an SSH/LAN host is configured.
    /// This can also be reused for the public tunnel endpoint.
    @State private var lanSecret = ""
    @State private var revealLANSecret = false

    // MARK: - Public web endpoint

    @State private var publicWebURL = ""
    @State private var useLANSecretForTunnel = true
    @State private var tunnelSecret = ""
    @State private var revealTunnelSecret = false

    // MARK: - Test state

    @State private var sshStatus: TestStatus = .idle
    @State private var lanCGIStatus: TestStatus = .idle
    @State private var tunnelCGIStatus: TestStatus = .idle
    @State private var isSaving = false

    // MARK: - Alert state

    @State private var alertTitle = ""
    @State private var alertMessage = ""
    @State private var isShowingAlert = false

    // MARK: - Keyboard

    @FocusState private var focusedField: Field?

    // MARK: - Constants

    private let testTimeout: TimeInterval = 12
    private let cgiTestPath = "/cgi-bin/cgitest.cgi"

    // MARK: - Local types

    private enum Field: Hashable {
        case name
        case sshHost
        case sshPort
        case username
        case sshPassword
        case lanSecret
        case publicWebURL
        case tunnelSecret
    }

    private enum TestStatus: Equatable {
        case idle
        case running
        case success
        case failure(String)

        var isRunning: Bool {
            if case .running = self { return true }
            return false
        }

        var passed: Bool {
            if case .success = self { return true }
            return false
        }
    }

    private struct WebEndpoint: Equatable {
        let scheme: String
        let host: String
        let port: Int

        var usesHTTPS: Bool {
            scheme == "https"
        }

        var defaultPort: Int {
            usesHTTPS ? 443 : 80
        }

        var baseURL: URL? {
            var components = URLComponents()
            components.scheme = scheme
            components.host = host

            if port != defaultPort {
                components.port = port
            }

            components.path = ""
            return components.url
        }

        var displayURL: String {
            guard let baseURL else {
                return "\(scheme)://\(host):\(port)"
            }
            return baseURL.absoluteString
        }

        var keychainAccount: String {
            "x-pi-secret@\(host.lowercased())"
        }
    }

    private enum AddDeviceError: LocalizedError {
        case invalidConfiguration(String)
        case invalidCGIURL
        case nonHTTPResponse
        case badHTTPStatus(Int, String)
        case emptyCGIResponse
        case unexpectedHTMLResponse
        case authenticationRejected(String)

        var errorDescription: String? {
            switch self {
            case .invalidConfiguration(let message):
                return message
            case .invalidCGIURL:
                return "The CGI authentication-test URL could not be constructed."
            case .nonHTTPResponse:
                return "The server returned a non-HTTP response."
            case .badHTTPStatus(let code, let body):
                return "The server returned HTTP \(code).\n\n\(body)"
            case .emptyCGIResponse:
                return "The CGI endpoint returned an empty response."
            case .unexpectedHTMLResponse:
                return "The request returned an HTML page instead of the Pi CGI response. Check the URL and Cloudflare Access configuration."
            case .authenticationRejected(let body):
                return "The Pi rejected the supplied secret.\n\n\(body)"
            }
        }
    }

    // MARK: - Normalized input

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedSSHHost: String {
        Self.normalizeHost(sshHost)
    }

    private var trimmedUsername: String {
        username.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedSSHPassword: String {
        sshPassword.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedLANSecret: String {
        lanSecret.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedPublicWebURL: String {
        publicWebURL.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedTunnelSecret: String {
        tunnelSecret.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var effectiveTunnelSecret: String {
        useLANSecretForTunnel ? trimmedLANSecret : trimmedTunnelSecret
    }

    private var validatedSSHPort: Int? {
        guard let value = Int(
            sshPort.trimmingCharacters(in: .whitespacesAndNewlines)
        ), (1...65_535).contains(value) else {
            return nil
        }

        return value
    }

    private var publicEndpoint: WebEndpoint? {
        Self.parseWebEndpoint(trimmedPublicWebURL)
    }

    // MARK: - Endpoint configuration

    private var hasSSHEndpoint: Bool {
        !trimmedSSHHost.isEmpty
    }

    private var hasAnySSHIdentityInput: Bool {
        hasSSHEndpoint ||
        !trimmedUsername.isEmpty ||
        !trimmedSSHPassword.isEmpty
    }

    private var hasPublicWebInput: Bool {
        !trimmedPublicWebURL.isEmpty
    }

    private var hasPublicWebEndpoint: Bool {
        publicEndpoint != nil
    }

    private var hasAnyConfiguredEndpoint: Bool {
        hasSSHEndpoint || hasPublicWebEndpoint
    }

    // MARK: - Validation

    private var sshConfigurationValid: Bool {
        guard hasAnySSHIdentityInput else {
            return true
        }

        guard hasSSHEndpoint else {
            return false
        }

        return validatedSSHPort != nil &&
            !trimmedUsername.isEmpty &&
            !trimmedSSHPassword.isEmpty
    }

    private var lanAuthenticationValid: Bool {
        !hasSSHEndpoint || !trimmedLANSecret.isEmpty
    }

    private var tunnelAuthenticationValid: Bool {
        guard hasPublicWebInput else {
            return true
        }

        return hasPublicWebEndpoint && !effectiveTunnelSecret.isEmpty
    }

    private var formValid: Bool {
        let publicURLIsValid = !hasPublicWebInput || hasPublicWebEndpoint

        return hasAnyConfiguredEndpoint &&
            publicURLIsValid &&
            sshConfigurationValid &&
            lanAuthenticationValid &&
            tunnelAuthenticationValid
    }

    private var allRequiredTestsPassed: Bool {
        let sshPassed = !hasSSHEndpoint || sshStatus.passed
        let lanPassed = !hasSSHEndpoint || lanCGIStatus.passed
        let tunnelPassed = !hasPublicWebEndpoint || tunnelCGIStatus.passed

        return sshPassed && lanPassed && tunnelPassed
    }

    private var isWorking: Bool {
        isSaving ||
        sshStatus.isRunning ||
        lanCGIStatus.isRunning ||
        tunnelCGIStatus.isRunning
    }

    private var canSave: Bool {
        formValid && allRequiredTestsPassed && !isWorking
    }

    // MARK: - Body

    var body: some View {
        Form {
            identitySection
            sshSection
            cgiAuthenticationSection
            publicEndpointSection
            testSection
        }
        .navigationTitle("Add Device")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("Save") {
                    saveDevice()
                }
                .disabled(!canSave)
            }

            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    focusedField = nil
                }
            }
        }
        .interactiveDismissDisabled(isWorking)
        .alert(alertTitle, isPresented: $isShowingAlert) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(alertMessage)
        }
        .onChange(of: sshHost) { _ in
            invalidateSSHAndLANTests(reason: "SSH host changed")
        }
        .onChange(of: sshPort) { _ in
            invalidateSSHTest(reason: "SSH port changed")
        }
        .onChange(of: username) { _ in
            invalidateSSHTest(reason: "SSH username changed")
        }
        .onChange(of: sshPassword) { _ in
            invalidateSSHTest(reason: "SSH password changed")
        }
        .onChange(of: lanSecret) { _ in
            invalidateLANTest(reason: "LAN Pi secret changed")
            if useLANSecretForTunnel {
                invalidateTunnelTest(reason: "effective tunnel Pi secret changed")
            }
        }
        .onChange(of: publicWebURL) { _ in
            invalidateTunnelTest(reason: "public web URL changed")
        }
        .onChange(of: useLANSecretForTunnel) { _ in
            invalidateTunnelTest(reason: "tunnel secret source changed")
        }
        .onChange(of: tunnelSecret) { _ in
            guard !useLANSecretForTunnel else { return }
            invalidateTunnelTest(reason: "tunnel Pi secret changed")
        }
    }

    // MARK: - Sections

    private var identitySection: some View {
        Section {
            TextField("Name (optional)", text: $name)
                .focused($focusedField, equals: .name)
                .submitLabel(.next)
        } header: {
            Text("Device")
        } footer: {
            Text("When omitted, the SSH host or public web hostname becomes the device name.")
        }
    }

    private var sshSection: some View {
        Section {
            TextField("SSH / LAN host (optional)", text: $sshHost)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .focused($focusedField, equals: .sshHost)

            TextField("SSH port", text: $sshPort)
                .keyboardType(.numberPad)
                .focused($focusedField, equals: .sshPort)

            TextField("SSH username", text: $username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focusedField, equals: .username)

            secretField(
                title: "SSH password",
                text: $sshPassword,
                reveal: $revealSSHPassword,
                focus: .sshPassword
            )
        } header: {
            Text("SSH Connection")
        } footer: {
            Text("Leave this entire section blank for a web-only device. SSH is not required when a public web endpoint is configured and authenticated.")
        }
    }

    private var cgiAuthenticationSection: some View {
        Section {
            secretField(
                title: "Pi secret",
                text: $lanSecret,
                reveal: $revealLANSecret,
                focus: .lanSecret
            )

            if hasSSHEndpoint {
                LabeledContent("LAN secret account") {
                    Text(Self.piSecretAccount(for: trimmedSSHHost))
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
            }
        } header: {
            Text("CGI Authentication")
        } footer: {
            Text("The Pi secret is sent in the X-Pi-Secret header and stored only in Keychain. It can authenticate a web-only tunnel endpoint.")
        }
    }

    private var publicEndpointSection: some View {
        Section {
            TextField("Public web URL (optional)", text: $publicWebURL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .focused($focusedField, equals: .publicWebURL)

            LabeledContent("Derived tunnel host") {
                Text(publicEndpoint?.host ?? "â")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
            }

            LabeledContent("Web endpoint") {
                Text(publicEndpoint?.displayURL ?? "â")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
            }

            LabeledContent("Tunnel account") {
                Text(publicEndpoint?.keychainAccount ?? "â")
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
            }

            Toggle("Use LAN secret for tunnel", isOn: $useLANSecretForTunnel)

            if !useLANSecretForTunnel {
                secretField(
                    title: "Tunnel Pi secret",
                    text: $tunnelSecret,
                    reveal: $revealTunnelSecret,
                    focus: .tunnelSecret
                )
            }
        } header: {
            Text("Public Access")
        } footer: {
            Text("The tunnel hostname, scheme, and port are derived from the public web URL. Secrets are stored only in Keychain.")
        }
    }

    private var testSection: some View {
        Section {
            Button {
                Task {
                    await testSSHConnection()
                }
            } label: {
                testButtonLabel(
                    title: "Test SSH Connection",
                    status: sshStatus
                )
            }
            .disabled(!canRunSSHTest)

            Button {
                Task {
                    await testLANCGIAuthentication()
                }
            } label: {
                testButtonLabel(
                    title: "Test LAN CGI Authentication",
                    status: lanCGIStatus
                )
            }
            .disabled(!canRunLANCGITest)

            Button {
                Task {
                    await testTunnelCGIAuthentication()
                }
            } label: {
                testButtonLabel(
                    title: "Test Tunnel CGI Authentication",
                    status: tunnelCGIStatus
                )
            }
            .disabled(!canRunTunnelCGITest)

            Button {
                saveDevice()
            } label: {
                HStack {
                    Text(isSaving ? "Saving Deviceâ¦" : "Save Device")
                    Spacer()
                    if isSaving {
                        ProgressView()
                    }
                }
            }
            .disabled(!canSave)
        } footer: {
            Text(saveRequirementMessage)
        }
    }

    // MARK: - Field helpers

    private func secretField(
        title: String,
        text: Binding<String>,
        reveal: Binding<Bool>,
        focus: Field
    ) -> some View {
        HStack(spacing: 12) {
            Group {
                if reveal.wrappedValue {
                    TextField(title, text: text)
                        .textContentType(.password)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } else {
                    SecureField(title, text: text)
                        .textContentType(.password)
                }
            }
            .focused($focusedField, equals: focus)

            Button {
                reveal.wrappedValue.toggle()
            } label: {
                Image(systemName: reveal.wrappedValue ? "eye.slash" : "eye")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(reveal.wrappedValue ? "Hide \(title)" : "Show \(title)")
        }
    }

    private func testButtonLabel(
        title: String,
        status: TestStatus
    ) -> some View {
        HStack(spacing: 10) {
            Text(title)
            Spacer()

            switch status {
            case .idle:
                EmptyView()
            case .running:
                ProgressView()
            case .success:
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            case .failure:
                Image(systemName: "xmark.octagon.fill")
                    .foregroundStyle(.red)
            }
        }
    }

    // MARK: - Test availability

    private var canRunSSHTest: Bool {
        hasSSHEndpoint &&
        validatedSSHPort != nil &&
        !trimmedUsername.isEmpty &&
        !trimmedSSHPassword.isEmpty &&
        !isWorking
    }

    private var canRunLANCGITest: Bool {
        hasSSHEndpoint &&
        !trimmedLANSecret.isEmpty &&
        !isWorking
    }

    private var canRunTunnelCGITest: Bool {
        hasPublicWebEndpoint &&
        !effectiveTunnelSecret.isEmpty &&
        !isWorking
    }

    private var saveRequirementMessage: String {
        if !hasAnyConfiguredEndpoint {
            return "Enter an SSH/LAN host, a public web URL, or both."
        }

        if hasPublicWebInput && !hasPublicWebEndpoint {
            return "Enter a valid HTTP or HTTPS public web URL."
        }

        if !sshConfigurationValid {
            return "Complete every SSH field or clear the SSH section for a web-only device."
        }

        if hasSSHEndpoint && trimmedLANSecret.isEmpty {
            return "A Pi secret is required for the configured LAN CGI endpoint."
        }

        if hasPublicWebEndpoint && effectiveTunnelSecret.isEmpty {
            return "A Pi secret is required for the public web endpoint."
        }

        if !allRequiredTestsPassed {
            switch (hasSSHEndpoint, hasPublicWebEndpoint) {
            case (true, true):
                return "Save remains disabled until SSH, LAN CGI, and tunnel CGI tests pass."
            case (true, false):
                return "Save remains disabled until SSH and LAN CGI tests pass."
            case (false, true):
                return "Web-only mode: save becomes available after the tunnel CGI authentication test passes."
            case (false, false):
                return "Enter a usable endpoint."
            }
        }

        return "All required authenticated tests passed. The device is ready to save."
    }

    // MARK: - SSH test

    @MainActor
    private func testSSHConnection() async {
        guard let port = validatedSSHPort,
              canRunSSHTest else {
            print("[AddDevice][SSH] test blocked: incomplete SSH configuration")
            return
        }

        focusedField = nil
        sshStatus = .running

        print(
            "[AddDevice][SSH] BEGIN endpoint=\(trimmedUsername)@\(trimmedSSHHost):\(port) " +
            "timeout=\(String(format: "%.1f", testTimeout))s"
        )

        let result = await ConnectionTester.test(
            host: trimmedSSHHost,
            port: port,
            username: trimmedUsername,
            password: trimmedSSHPassword,
            timeout: testTimeout
        )

        switch result {
        case .success:
            sshStatus = .success
            print("[AddDevice][SSH] PASS endpoint=\(trimmedSSHHost):\(port)")
            presentAlert(
                title: "SSH Connection Passed",
                message: "The Pi completed a real SSH connection and authentication attempt."
            )

        case .authFailed:
            failSSHTest("The SSH server rejected the username or password.")

        case .hostUnreachable:
            failSSHTest("The SSH host could not be reached or resolved.")

        case .connectionRefused:
            failSSHTest("The host is reachable, but port \(port) refused the SSH connection.")

        case .timeout:
            failSSHTest("The SSH connection timed out after \(Int(testTimeout)) seconds.")

        case .hostKeyChanged:
            failSSHTest("The SSH host key does not match the previously trusted key.")

        case .serverClosedEarly:
            failSSHTest("The SSH server closed the connection before authentication completed.")
        case .timedOut:
            failSSHTest("The SSH server timed out.")
        case .failure:
            failSSHTest("The SSH server failed.")
        case .disconnected:
            failSSHTest("The SSH server disconnected.")
        case .unknown(let message):
            failSSHTest(message)
        
        }
    }

    @MainActor
    private func failSSHTest(_ message: String) {
        sshStatus = .failure(message)
        print("[AddDevice][SSH] FAIL message=\(message)")
        presentAlert(title: "SSH Connection Failed", message: message)
    }

    // MARK: - CGI tests

    @MainActor
    private func testLANCGIAuthentication() async {
        guard canRunLANCGITest else {
            print("[AddDevice][LAN-CGI] test blocked: incomplete LAN configuration")
            return
        }

        guard let endpoint = WebEndpoint(
            scheme: "http",
            host: trimmedSSHHost,
            port: 80
        ).baseURL else {
            lanCGIStatus = .failure("Invalid LAN URL")
            presentAlert(
                title: "LAN CGI Test Failed",
                message: "The LAN CGI URL could not be constructed."
            )
            return
        }

        focusedField = nil
        lanCGIStatus = .running

        do {
            let summary = try await performCGITest(
                baseURL: endpoint,
                secret: trimmedLANSecret,
                label: "LAN-CGI"
            )

            lanCGIStatus = .success
            print("[AddDevice][LAN-CGI] PASS \(summary)")
            presentAlert(
                title: "LAN CGI Authentication Passed",
                message: "The direct LAN endpoint accepted the Pi secret."
            )
        } catch {
            let message = error.localizedDescription
            lanCGIStatus = .failure(message)
            print("[AddDevice][LAN-CGI] FAIL error=\(message)")
            presentAlert(title: "LAN CGI Test Failed", message: message)
        }
    }

    @MainActor
    private func testTunnelCGIAuthentication() async {
        guard canRunTunnelCGITest,
              let baseURL = publicEndpoint?.baseURL else {
            print("[AddDevice][TUNNEL-CGI] test blocked: incomplete public endpoint configuration")
            return
        }

        focusedField = nil
        tunnelCGIStatus = .running

        do {
            let summary = try await performCGITest(
                baseURL: baseURL,
                secret: effectiveTunnelSecret,
                label: "TUNNEL-CGI"
            )

            tunnelCGIStatus = .success
            print("[AddDevice][TUNNEL-CGI] PASS \(summary)")
            presentAlert(
                title: "Tunnel CGI Authentication Passed",
                message: "The public web endpoint accepted the Pi secret. This is sufficient to save a web-only device."
            )
        } catch {
            let message = error.localizedDescription
            tunnelCGIStatus = .failure(message)
            print("[AddDevice][TUNNEL-CGI] FAIL error=\(message)")
            presentAlert(title: "Tunnel CGI Test Failed", message: message)
        }
    }

    private func performCGITest(
        baseURL: URL,
        secret: String,
        label: String
    ) async throws -> String {
        guard var components = URLComponents(
            url: baseURL,
            resolvingAgainstBaseURL: false
        ) else {
            throw AddDeviceError.invalidCGIURL
        }

        components.path = cgiTestPath
        components.queryItems = [
            URLQueryItem(
                name: "_ts",
                value: String(Int(Date().timeIntervalSince1970 * 1_000))
            )
        ]

        guard let url = components.url else {
            throw AddDeviceError.invalidCGIURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = testTimeout
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue("application/json, text/plain;q=0.9", forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")
        request.setValue(secret, forHTTPHeaderField: "X-Pi-Secret")

        let started = ContinuousClock.now

        print(
            "[AddDevice][\(label)] BEGIN method=GET url=\(url.absoluteString) " +
            "timeout=\(String(format: "%.1f", testTimeout))s " +
            "secretPresent=\(!secret.isEmpty)"
        )

        let data: Data
        let response: URLResponse

        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            let nsError = error as NSError
            print(
                "[AddDevice][\(label)] TRANSPORT-FAIL domain=\(nsError.domain) " +
                "code=\(nsError.code) message=\(nsError.localizedDescription)"
            )
            throw error
        }

        guard let http = response as? HTTPURLResponse else {
            throw AddDeviceError.nonHTTPResponse
        }

        let elapsed = started.duration(to: .now)
        let milliseconds = Self.milliseconds(elapsed)
        let body = String(decoding: data, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let bodyPreview = Self.preview(body)

        print(
            "[AddDevice][\(label)] RESPONSE status=\(http.statusCode) " +
            "bytes=\(data.count) elapsedMs=\(String(format: "%.1f", milliseconds)) " +
            "contentType=\(http.value(forHTTPHeaderField: "Content-Type") ?? "nil") " +
            "body=\(bodyPreview)"
        )

        guard (200...299).contains(http.statusCode) else {
            throw AddDeviceError.badHTTPStatus(http.statusCode, bodyPreview)
        }

        guard !body.isEmpty else {
            throw AddDeviceError.emptyCGIResponse
        }

        let lowerBody = body.lowercased()

        if lowerBody.contains("<html") ||
            lowerBody.contains("<!doctype html") ||
            lowerBody.contains("cloudflare access") {
            throw AddDeviceError.unexpectedHTMLResponse
        }

        if lowerBody.contains("invalid credentials") ||
            lowerBody.contains("invalid secret") ||
            lowerBody.contains("unauthorized") ||
            lowerBody.contains("forbidden") ||
            lowerBody.contains("\"ok\":false") ||
            lowerBody.contains("\"authenticated\":false") ||
            lowerBody.contains("\"authorized\":false") {
            throw AddDeviceError.authenticationRejected(bodyPreview)
        }

        return "status=\(http.statusCode) elapsedMs=\(String(format: "%.1f", milliseconds))"
    }

    // MARK: - Save

    @MainActor
    private func saveDevice() {
        guard canSave else {
            print(
                "[AddDevice][Save] BLOCKED formValid=\(formValid) " +
                "requiredTestsPassed=\(allRequiredTestsPassed) isWorking=\(isWorking)"
            )
            return
        }

        isSaving = true
        defer {
            isSaving = false
        }

        do {
            let device = try makeDevice()

            if hasSSHEndpoint {
                try saveSSHCredentials(for: device)
                try savePiSecret(trimmedLANSecret, host: trimmedSSHHost)
            }

            if let endpoint = publicEndpoint {
                try savePiSecret(effectiveTunnelSecret, host: endpoint.host)
            }

            devicesVM.add(device)

            print(
                "[AddDevice][Save] SUCCESS id=\(device.id.uuidString) " +
                "name=\(device.name) sshConfigured=\(hasSSHEndpoint) " +
                "ssh=\(device.username)@\(device.host):\(device.port) " +
                "web=\(device.webScheme)://\(device.webHost):\(device.webPort)"
            )

            dismiss()
        } catch {
            let message = error.localizedDescription
            print("[AddDevice][Save] FAIL error=\(message)")
            presentAlert(title: "Save Failed", message: message)
        }
    }

    private func makeDevice() throws -> Device {
        let endpoint = publicEndpoint

        let persistedHost: String
        let persistedPort: Int
        let persistedUsername: String

        if hasSSHEndpoint {
            guard let port = validatedSSHPort else {
                throw AddDeviceError.invalidConfiguration(
                    "The SSH port must be between 1 and 65535."
                )
            }

            persistedHost = trimmedSSHHost
            persistedPort = port
            persistedUsername = trimmedUsername
        } else {
            guard let endpoint else {
                throw AddDeviceError.invalidConfiguration(
                    "Enter a valid public HTTP or HTTPS web URL."
                )
            }

            // Device currently stores nonoptional SSH fields. A web-only device
            // uses the web hostname as a harmless persistence fallback while an
            // empty username explicitly marks SSH as unconfigured.
            persistedHost = endpoint.host
            persistedPort = 22
            persistedUsername = ""
        }

        let webHost = endpoint?.host ?? persistedHost
        let webPort = endpoint?.port ?? 80
        let webUsesHTTPS = endpoint?.usesHTTPS ?? false

        let resolvedName: String
        if !trimmedName.isEmpty {
            resolvedName = trimmedName
        } else if hasSSHEndpoint {
            resolvedName = persistedHost
        } else {
            resolvedName = webHost
        }

        return Device(
            id: UUID(),
            name: resolvedName,
            host: persistedHost,
            port: persistedPort,
            username: persistedUsername,
            webHost: webHost,
            webPort: webPort,
            webUsesHTTPS: webUsesHTTPS
        )
    }

    private func saveSSHCredentials(for device: Device) throws {
        guard hasSSHEndpoint else { return }

        let canonicalAccount = "\(device.username)@\(device.host):\(device.port)"
        try KeychainService.savePassword(
            account: canonicalAccount,
            password: trimmedSSHPassword
        )

        print("[AddDevice][Keychain] saved SSH password account=\(canonicalAccount)")

        // Compatibility alias for older SSHManager builds that used user@host.
        let legacyAccount = "\(device.username)@\(device.host)"
        if legacyAccount != canonicalAccount {
            try KeychainService.savePassword(
                account: legacyAccount,
                password: trimmedSSHPassword
            )
            print("[AddDevice][Keychain] saved SSH compatibility alias=\(legacyAccount)")
        }
    }

    private func savePiSecret(_ secret: String, host: String) throws {
        let normalizedHost = Self.normalizeHost(host).lowercased()

        guard !normalizedHost.isEmpty else {
            throw AddDeviceError.invalidConfiguration(
                "A Pi secret cannot be stored without a valid host."
            )
        }

        guard !secret.isEmpty else {
            throw AddDeviceError.invalidConfiguration(
                "The Pi secret is empty."
            )
        }

        let account = Self.piSecretAccount(for: normalizedHost)
        try KeychainService.savePassword(account: account, password: secret)

        print(
            "[AddDevice][Keychain] saved Pi secret account=\(account) " +
            "secretLength=\(secret.count)"
        )
    }

    // MARK: - Test invalidation

    @MainActor
    private func invalidateSSHAndLANTests(reason: String) {
        invalidateSSHTest(reason: reason)
        invalidateLANTest(reason: reason)
    }

    @MainActor
    private func invalidateSSHTest(reason: String) {
        guard !sshStatus.isRunning else { return }
        guard sshStatus != .idle else { return }
        sshStatus = .idle
        print("[AddDevice][SSH] reset reason=\(reason)")
    }

    @MainActor
    private func invalidateLANTest(reason: String) {
        guard !lanCGIStatus.isRunning else { return }
        guard lanCGIStatus != .idle else { return }
        lanCGIStatus = .idle
        print("[AddDevice][LAN-CGI] reset reason=\(reason)")
    }

    @MainActor
    private func invalidateTunnelTest(reason: String) {
        guard !tunnelCGIStatus.isRunning else { return }
        guard tunnelCGIStatus != .idle else { return }
        tunnelCGIStatus = .idle
        print("[AddDevice][TUNNEL-CGI] reset reason=\(reason)")
    }

    // MARK: - Alert

    @MainActor
    private func presentAlert(title: String, message: String) {
        alertTitle = title
        alertMessage = message
        isShowingAlert = true
    }

    // MARK: - Static helpers

    private static func parseWebEndpoint(_ rawValue: String) -> WebEndpoint? {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let valueWithScheme: String
        if trimmed.range(
            of: #"^[A-Za-z][A-Za-z0-9+.-]*://"#,
            options: .regularExpression
        ) != nil {
            valueWithScheme = trimmed
        } else {
            valueWithScheme = "https://\(trimmed)"
        }

        guard let components = URLComponents(string: valueWithScheme),
              let rawScheme = components.scheme?.lowercased(),
              rawScheme == "http" || rawScheme == "https",
              let rawHost = components.host,
              !rawHost.isEmpty else {
            return nil
        }

        let host = normalizeHost(rawHost)
        guard !host.isEmpty else { return nil }

        let port = components.port ?? (rawScheme == "https" ? 443 : 80)
        guard (1...65_535).contains(port) else { return nil }

        return WebEndpoint(
            scheme: rawScheme,
            host: host,
            port: port
        )
    }

    private static func normalizeHost(_ rawValue: String) -> String {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        if let components = URLComponents(string: trimmed),
           let host = components.host,
           !host.isEmpty {
            return host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        }

        if let components = URLComponents(string: "ssh://\(trimmed)"),
           let host = components.host,
           !host.isEmpty {
            return host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        }

        return trimmed
            .trimmingCharacters(in: CharacterSet(charactersIn: "[]/"))
    }

    private static func piSecretAccount(for host: String) -> String {
        "x-pi-secret@\(normalizeHost(host).lowercased())"
    }

    private static func milliseconds(_ duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) * 1_000 +
            Double(components.attoseconds) / 1_000_000_000_000_000
    }

    private static func preview(_ value: String, limit: Int = 600) -> String {
        let flattened = value
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")

        guard flattened.count > limit else {
            return flattened
        }

        return String(flattened.prefix(limit)) + "â¦"
    }
}
