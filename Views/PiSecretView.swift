//
//  PiSecretViewModel.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/22/26.
//


//
//  PiSecretView.swift
//  SSHSwiftUIDemo
//
//  Host-scoped Pi secret editor with Keychain persistence and live verification.
//  iOS 16+
//

import Combine
import Foundation
import SwiftUI

@MainActor
final class PiSecretViewModel: ObservableObject {
    enum State: Equatable {
        case idle
        case loading
        case ready
        case testing
        case verified
        case saving
        case saved
        case deleting
        case deleted
        case failed(String)
    }

    @Published var secret = ""
    @Published var revealSecret = false
    @Published private(set) var hasStoredSecret = false
    @Published private(set) var hasUnsavedChanges = false
    @Published private(set) var state: State = .idle
    @Published private(set) var lastVerifiedAt: Date?
    @Published private(set) var responsePreview: String?

    let displayName: String
    let baseURL: URL
    let verificationURL: URL

    private var originalSecret = ""
    private let session: URLSession

    init(
        displayName: String,
        baseURL: URL,
        verificationPath: String = "cgi-bin/monitoring_v12.py",
        session: URLSession = .shared
    ) {
        self.displayName = displayName
        self.baseURL = baseURL
        self.verificationURL = Self.makeVerificationURL(
            baseURL: baseURL,
            verificationPath: verificationPath
        )
        self.session = session

        print(
            "[PiSecretVM] INIT name=\(displayName) " +
            "baseURL=\(baseURL.absoluteString) " +
            "verificationURL=\(verificationURL.absoluteString)"
        )
    }

    var accountDescription: String {
        (try? PiSecretStore.account(for: baseURL)) ?? "Invalid host"
    }

    var canSave: Bool {
        !secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        hasUnsavedChanges &&
        !isBusy
    }

    var isBusy: Bool {
        switch state {
        case .loading, .testing, .saving, .deleting:
            return true
        default:
            return false
        }
    }

    var stateMessage: String {
        switch state {
        case .idle:
            return "Not loaded"
        case .loading:
            return "Loading from Keychainâ¦"
        case .ready:
            return hasStoredSecret ? "Stored secret loaded" : "No secret stored"
        case .testing:
            return "Testing against the Piâ¦"
        case .verified:
            return "Secret accepted by the Pi"
        case .saving:
            return "Saving to Keychainâ¦"
        case .saved:
            return "Secret saved"
        case .deleting:
            return "Deleting from Keychainâ¦"
        case .deleted:
            return "Stored secret deleted"
        case .failed(let message):
            return message
        }
    }

    func load() async {
        guard state != .loading else { return }
        state = .loading
        responsePreview = nil

        let baseURL = self.baseURL

        do {
            let stored = try await Task.detached(priority: .userInitiated) {
                try PiSecretStore.load(for: baseURL)
            }.value

            originalSecret = stored ?? ""
            secret = stored ?? ""
            hasStoredSecret = stored != nil
            hasUnsavedChanges = false
            state = .ready

            print(
                "[PiSecretVM] LOAD complete host=\(baseURL.host ?? "nil") " +
                "present=\(stored != nil) length=\(stored?.count ?? 0)"
            )
        } catch {
            fail("Unable to load Pi secret: \(error.localizedDescription)")
        }
    }

    func secretDidChange() {
        hasUnsavedChanges = secret != originalSecret

        if case .failed = state {
            state = .ready
        } else if state == .verified || state == .saved {
            state = .ready
        }
    }

    func generateCandidate() {
        do {
            secret = try PiSecretStore.generate()
            revealSecret = true
            hasUnsavedChanges = secret != originalSecret
            state = .ready
            responsePreview = nil

            print(
                "[PiSecretVM] GENERATED candidate length=\(secret.count) " +
                "fingerprint=\(PiSecretStore.fingerprint(secret))"
            )
        } catch {
            fail("Unable to generate secret: \(error.localizedDescription)")
        }
    }

    /// Verifies the draft secret first and commits it only after the Pi accepts it.
    func verifyAndSave() async {
        guard canSave else { return }

        do {
            let candidate = try PiSecretStore.validated(secret)
            try await verify(candidate)
            try await persist(candidate)
            state = .saved
        } catch {
            fail(error.localizedDescription)
        }
    }

    /// Saves locally when the Pi is temporarily unreachable. The user is explicitly
    /// warned in the UI that this can break CGI authentication if the values differ.
    func saveWithoutVerification() async {
        guard canSave else { return }

        do {
            let candidate = try PiSecretStore.validated(secret)
            try await persist(candidate)
            state = .saved
        } catch {
            fail("Unable to save Pi secret: \(error.localizedDescription)")
        }
    }

    func testDraft() async {
        guard !isBusy else { return }

        do {
            let candidate = try PiSecretStore.validated(secret)
            try await verify(candidate)
        } catch {
            fail(error.localizedDescription)
        }
    }

    func deleteStoredSecret() async {
        guard !isBusy else { return }
        state = .deleting
        responsePreview = nil

        let baseURL = self.baseURL

        do {
            try await Task.detached(priority: .userInitiated) {
                try PiSecretStore.delete(for: baseURL)
            }.value

            originalSecret = ""
            secret = ""
            hasStoredSecret = false
            hasUnsavedChanges = false
            lastVerifiedAt = nil
            state = .deleted

            NotificationCenter.default.post(
                name: .piSecretDidChange,
                object: try PiSecretStore.normalizedHost(for: baseURL)
            )

            print("[PiSecretVM] DELETE complete host=\(baseURL.host ?? "nil")")
        } catch {
            fail("Unable to delete Pi secret: \(error.localizedDescription)")
        }
    }

    private func persist(_ candidate: String) async throws {
        state = .saving
        let baseURL = self.baseURL

        try await Task.detached(priority: .userInitiated) {
            try PiSecretStore.save(candidate, for: baseURL)
        }.value

        originalSecret = candidate
        secret = candidate
        hasStoredSecret = true
        hasUnsavedChanges = false

        NotificationCenter.default.post(
            name: .piSecretDidChange,
            object: try PiSecretStore.normalizedHost(for: baseURL)
        )

        print(
            "[PiSecretVM] SAVE complete host=\(baseURL.host ?? "nil") " +
            "length=\(candidate.count) " +
            "fingerprint=\(PiSecretStore.fingerprint(candidate))"
        )
    }

    private func verify(_ candidate: String) async throws {
        state = .testing
        responsePreview = nil

        var request = URLRequest(url: verificationURL)
        request.httpMethod = "GET"
        request.timeoutInterval = 12
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")
        request.setValue("text/plain, application/json", forHTTPHeaderField: "Accept")
        request.setValue(candidate, forHTTPHeaderField: "X-Pi-Secret")

        let requestID = UUID().uuidString
        let started = ContinuousClock.now

        print(
            "[PiSecretVM][HTTP] â¢ VERIFY id=\(requestID) " +
            "url=\(verificationURL.absoluteString) " +
            "secretLength=\(candidate.count) " +
            "fingerprint=\(PiSecretStore.fingerprint(candidate))"
        )

        let data: Data
        let response: URLResponse

        do {
            (data, response) = try await session.data(for: request)
        } catch {
            print(
                "[PiSecretVM][HTTP] ! TRANSPORT id=\(requestID) " +
                "error=\(error.localizedDescription)"
            )
            throw PiSecretVerificationError.transport(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw PiSecretVerificationError.nonHTTPResponse
        }

        let elapsed = started.duration(to: .now)
        let milliseconds = Double(elapsed.components.seconds) * 1_000 +
            Double(elapsed.components.attoseconds) / 1_000_000_000_000_000

        let body = String(decoding: data.prefix(768), as: UTF8.self)
        responsePreview = body.isEmpty ? nil : body

        print(
            "[PiSecretVM][HTTP] â  VERIFY id=\(requestID) " +
            "status=\(http.statusCode) bytes=\(data.count) " +
            "latencyMs=\(String(format: "%.1f", milliseconds))"
        )

        switch http.statusCode {
        case 200..<300:
            guard !data.isEmpty else {
                throw PiSecretVerificationError.emptyResponse
            }

            let lowercasedPrefix = body
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()

            guard !lowercasedPrefix.hasPrefix("<!doctype html"),
                  !lowercasedPrefix.hasPrefix("<html") else {
                throw PiSecretVerificationError.unexpectedHTML
            }

            lastVerifiedAt = Date()
            state = .verified

            print(
                "[PiSecretVM] VERIFY accepted host=\(baseURL.host ?? "nil") " +
                "fingerprint=\(PiSecretStore.fingerprint(candidate))"
            )

        case 401, 403:
            throw PiSecretVerificationError.rejected(statusCode: http.statusCode)

        default:
            throw PiSecretVerificationError.httpStatus(
                statusCode: http.statusCode,
                preview: body
            )
        }
    }

    private func fail(_ message: String) {
        state = .failed(message)
        print("[PiSecretVM] ERROR \(message)")
    }

    private static func makeVerificationURL(
        baseURL: URL,
        verificationPath: String
    ) -> URL {
        let cleanPath = verificationPath
            .split(separator: "/")
            .map(String.init)

        return cleanPath.reduce(baseURL) { partial, component in
            partial.appendingPathComponent(component, isDirectory: false)
        }
    }
}

enum PiSecretVerificationError: LocalizedError {
    case transport(String)
    case nonHTTPResponse
    case rejected(statusCode: Int)
    case httpStatus(statusCode: Int, preview: String)
    case emptyResponse
    case unexpectedHTML

    var errorDescription: String? {
        switch self {
        case .transport(let message):
            return "Could not reach the Pi: \(message)"
        case .nonHTTPResponse:
            return "The Pi returned a non-HTTP response."
        case .rejected(let statusCode):
            return "The Pi rejected this secret with HTTP \(statusCode)."
        case .httpStatus(let statusCode, let preview):
            let compact = preview
                .replacingOccurrences(of: "\n", with: " ")
                .prefix(180)
            return "The verification endpoint returned HTTP \(statusCode): \(compact)"
        case .emptyResponse:
            return "The Pi accepted the request but returned an empty response."
        case .unexpectedHTML:
            return "The endpoint returned HTML instead of Pi metrics. Check the web URL or Cloudflare route."
        }
    }
}

struct PiSecretView: View {
    @StateObject private var viewModel: PiSecretViewModel
    @State private var showDeleteConfirmation = false
    @State private var showOfflineSaveConfirmation = false

    init(
        displayName: String,
        baseURL: URL,
        verificationPath: String = "cgi-bin/monitoring_v12.py"
    ) {
        _viewModel = StateObject(
            wrappedValue: PiSecretViewModel(
                displayName: displayName,
                baseURL: baseURL,
                verificationPath: verificationPath
            )
        )
    }

    var body: some View {
        Form {
            endpointSection
            secretSection
            statusSection
            actionSection
            dangerSection
        }
        .navigationTitle("Pi Secret")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await viewModel.load()
        }
        .confirmationDialog(
            "Save without contacting the Pi?",
            isPresented: $showOfflineSaveConfirmation,
            titleVisibility: .visible
        ) {
            Button("Save Locally Anyway") {
                Task { await viewModel.saveWithoutVerification() }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text(
                "This can break metrics, camera, fan, LTE, and other CGI calls if the Pi uses a different secret."
            )
        }
        .confirmationDialog(
            "Delete the stored Pi secret?",
            isPresented: $showDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("Delete Secret", role: .destructive) {
                Task { await viewModel.deleteStoredSecret() }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Authenticated CGI requests will fail until a valid secret is stored again.")
        }
    }

    private var endpointSection: some View {
        Section("Target") {
            LabeledContent("Device", value: viewModel.displayName)
            LabeledContent("Web endpoint") {
                Text(viewModel.baseURL.absoluteString)
                    .font(.system(.footnote, design: .monospaced))
                    .multilineTextAlignment(.trailing)
            }
            LabeledContent("Keychain account") {
                Text(viewModel.accountDescription)
                    .font(.system(.footnote, design: .monospaced))
                    .multilineTextAlignment(.trailing)
            }
        }
    }

    private var secretSection: some View {
        Section {
            HStack(spacing: 10) {
                Group {
                    if viewModel.revealSecret {
                        TextField("Pi secret", text: $viewModel.secret)
                    } else {
                        SecureField("Pi secret", text: $viewModel.secret)
                    }
                }
                .textInputAutocapitalization(.never)
                .disableAutocorrection(true)
                .font(.system(.body, design: .monospaced))
                .onChange(of: viewModel.secret) { _ in
                    viewModel.secretDidChange()
                }

                Button {
                    viewModel.revealSecret.toggle()
                } label: {
                    Image(systemName: viewModel.revealSecret ? "eye.slash" : "eye")
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    viewModel.revealSecret ? "Hide Pi secret" : "Reveal Pi secret"
                )
            }

            Button {
                viewModel.generateCandidate()
            } label: {
                Label("Generate 256-bit Candidate", systemImage: "wand.and.stars")
            }
            .disabled(viewModel.isBusy)
        } header: {
            Text("Credential")
        } footer: {
            Text(
                "Generating changes only the candidate in this app. The Pi must be configured to accept the same value before verification succeeds."
            )
        }
    }

    private var statusSection: some View {
        Section("Status") {
            HStack(spacing: 10) {
                statusIcon
                Text(viewModel.stateMessage)
                Spacer()
                if viewModel.isBusy {
                    ProgressView()
                }
            }

            LabeledContent(
                "Stored",
                value: viewModel.hasStoredSecret ? "Yes" : "No"
            )

            LabeledContent(
                "Unsaved changes",
                value: viewModel.hasUnsavedChanges ? "Yes" : "No"
            )

            if let lastVerifiedAt = viewModel.lastVerifiedAt {
                LabeledContent(
                    "Last verified",
                    value: lastVerifiedAt.formatted(
                        date: .abbreviated,
                        time: .standard
                    )
                )
            }
        }
    }

    private var actionSection: some View {
        Section {
            Button {
                Task { await viewModel.verifyAndSave() }
            } label: {
                Label("Verify and Save", systemImage: "checkmark.shield.fill")
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!viewModel.canSave)

            Button {
                Task { await viewModel.testDraft() }
            } label: {
                Label("Test Current Value", systemImage: "network")
            }
            .disabled(
                viewModel.secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                viewModel.isBusy
            )

            Button {
                showOfflineSaveConfirmation = true
            } label: {
                Label("Save Without Verification", systemImage: "externaldrive.badge.checkmark")
            }
            .disabled(!viewModel.canSave)
        } footer: {
            Text(
                "Verify and Save is the safe path: the Keychain value changes only after the Pi accepts the candidate."
            )
        }
    }

    private var dangerSection: some View {
        Section {
            Button(role: .destructive) {
                showDeleteConfirmation = true
            } label: {
                Label("Delete Stored Secret", systemImage: "trash")
            }
            .disabled(!viewModel.hasStoredSecret || viewModel.isBusy)
        }
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch viewModel.state {
        case .verified, .saved:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .failed:
            Image(systemName: "xmark.octagon.fill")
                .foregroundStyle(.red)
        case .deleted:
            Image(systemName: "trash.circle.fill")
                .foregroundStyle(.orange)
        default:
            Image(systemName: "key.horizontal.fill")
                .foregroundStyle(.secondary)
        }
    }
}
