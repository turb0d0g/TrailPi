//
//  ProcessesCGIClient.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/18/26.
//


//
//  ProcessesCGIClient.swift
//  SSHSwiftUIDemo
//
//  Authenticated CGI transport for Raspberry Pi process snapshots and control.
//  The Pi secret is loaded from Keychain for every request so credential edits
//  are picked up immediately without rebuilding the view model.
//
//  Required Raspberry Pi endpoints:
//    GET  /cgi-bin/processes_snapshot.cgi
//    POST /cgi-bin/process_control.cgi
//
//  Authentication header:
//    X-Pi-Secret: <secret>
//
//  iOS 16+
//

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

actor ProcessesCGIClient {
    private struct Configuration: Sendable {
        let cgiBaseURL: URL?
        let secretAccounts: [String]
        let deviceLabel: String
    }

    private struct ProcessControlRequest: Encodable, Sendable {
        let pid: Int
        let signal: String
    }

    private let configuration: Configuration
    private let session: URLSession
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    init(device: Device, session: URLSession = .shared) {
        configuration = Self.makeConfiguration(device: device)
        self.session = session

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .useDefaultKeys
        self.decoder = decoder

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        self.encoder = encoder

        let endpointDescription = configuration.cgiBaseURL?.absoluteString ?? "<invalid>"
        print(
            "[ProcessesCGI][INIT] device=\(configuration.deviceLabel) " +
            "cgiBase=\(endpointDescription) " +
            "secretAccountCount=\(configuration.secretAccounts.count)"
        )
    }

    func fetchSnapshot() async throws -> ProcessSnapshot {
        let url = try endpointURL(filename: "processes_snapshot.cgi")
        var request = try authorizedRequest(url: url, method: "GET")
        request.cachePolicy = .reloadIgnoringLocalCacheData

        print("[ProcessesCGI][SNAPSHOT] GET begin url=\(url.absoluteString)")

        let data: Data
        let response: URLResponse

        do {
            (data, response) = try await session.data(for: request)
        } catch {
            print("[ProcessesCGI][SNAPSHOT][ERROR] transport=\(error.localizedDescription)")
            throw error
        }

        let http = try validatedHTTPResponse(response)
        print("[ProcessesCGI][SNAPSHOT] HTTP status=\(http.statusCode) bytes=\(data.count)")
        try validateStatusCode(http.statusCode)

        guard !data.isEmpty else {
            throw ProcessesCGIError.emptySnapshot
        }

        if let envelope = try? decoder.decode(ProcessSnapshotEnvelope.self, from: data) {
            guard envelope.ok else {
                throw ProcessesCGIError.serverRejected(
                    envelope.message ?? "The Raspberry Pi rejected the process snapshot request."
                )
            }

            print(
                "[ProcessesCGI][SNAPSHOT] decoded envelope " +
                "processCount=\(envelope.processes.count) " +
                "hostname=\(envelope.hostname ?? "<unknown>")"
            )

            return ProcessSnapshot(
                processes: envelope.processes,
                hostname: envelope.hostname,
                generatedAt: envelope.generatedAt
            )
        }

        if let processes = try? decoder.decode([RemoteProcess].self, from: data) {
            print("[ProcessesCGI][SNAPSHOT] decoded direct array processCount=\(processes.count)")
            return ProcessSnapshot(processes: processes, hostname: nil, generatedAt: nil)
        }

        throw ProcessesCGIError.decodingFailure
    }

    func sendSignal(pid: Int, signal: ProcessSignal) async throws -> ProcessControlResponse {
        guard pid > 1 else {
            throw ProcessesCGIError.invalidPID(pid)
        }

        let url = try endpointURL(filename: "process_control.cgi")
        var request = try authorizedRequest(url: url, method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(
            ProcessControlRequest(pid: pid, signal: signal.rawValue)
        )

        print(
            "[ProcessesCGI][CONTROL] POST begin " +
            "url=\(url.absoluteString) pid=\(pid) signal=\(signal.rawValue)"
        )

        let data: Data
        let response: URLResponse

        do {
            (data, response) = try await session.data(for: request)
        } catch {
            print(
                "[ProcessesCGI][CONTROL][ERROR] " +
                "pid=\(pid) signal=\(signal.rawValue) transport=\(error.localizedDescription)"
            )
            throw error
        }

        let http = try validatedHTTPResponse(response)
        print(
            "[ProcessesCGI][CONTROL] HTTP status=\(http.statusCode) " +
            "pid=\(pid) signal=\(signal.rawValue) bytes=\(data.count)"
        )
        try validateStatusCode(http.statusCode)

        guard !data.isEmpty else {
            return ProcessControlResponse(
                ok: true,
                message: nil,
                pid: pid,
                signal: signal.rawValue,
                stillRunning: nil
            )
        }

        guard let decoded = try? decoder.decode(ProcessControlResponse.self, from: data) else {
            // A successful 2xx with a non-JSON informational body is still treated as success.
            return ProcessControlResponse(
                ok: true,
                message: nil,
                pid: pid,
                signal: signal.rawValue,
                stillRunning: nil
            )
        }

        guard decoded.ok else {
            throw ProcessesCGIError.serverRejected(
                decoded.message ?? "The Raspberry Pi rejected the process-control request."
            )
        }

        return decoded
    }

    // MARK: - Request construction

    private func endpointURL(filename: String) throws -> URL {
        guard let baseURL = configuration.cgiBaseURL else {
            throw ProcessesCGIError.invalidEndpoint
        }
        return baseURL.appendingPathComponent(filename, isDirectory: false)
    }

    private func authorizedRequest(url: URL, method: String) throws -> URLRequest {
        let secret = try loadPiSecret()

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(secret, forHTTPHeaderField: "X-Pi-Secret")
        return request
    }

    private func loadPiSecret() throws -> String {
        guard !configuration.secretAccounts.isEmpty else {
            throw ProcessesCGIError.missingPiSecret(accounts: [])
        }

        for account in configuration.secretAccounts {
            do {
                if let rawSecret = try KeychainService.password(account: account) {
                    let secret = rawSecret.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !secret.isEmpty {
                        print("[ProcessesCGI][AUTH] secretPresent=true account=\(account)")
                        return secret
                    }
                }
            } catch {
                print(
                    "[ProcessesCGI][AUTH][ERROR] account=\(account) " +
                    "keychain=\(error.localizedDescription)"
                )
                throw ProcessesCGIError.keychainFailure(error.localizedDescription)
            }
        }

        print(
            "[ProcessesCGI][AUTH][ERROR] secretPresent=false " +
            "accounts=\(configuration.secretAccounts.joined(separator: ","))"
        )
        throw ProcessesCGIError.missingPiSecret(accounts: configuration.secretAccounts)
    }

    private func validatedHTTPResponse(_ response: URLResponse) throws -> HTTPURLResponse {
        guard let http = response as? HTTPURLResponse else {
            throw ProcessesCGIError.invalidHTTPResponse
        }
        return http
    }

    private func validateStatusCode(_ statusCode: Int) throws {
        guard (200...299).contains(statusCode) else {
            switch statusCode {
            case 401, 403:
                throw ProcessesCGIError.unauthorized
            case 404:
                throw ProcessesCGIError.endpointNotInstalled
            default:
                throw ProcessesCGIError.httpStatus(statusCode)
            }
        }
    }

    // MARK: - Device endpoint normalization

    private static func makeConfiguration(device: Device) -> Configuration {
        let rawWebHost = device.webHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawSSHHost = device.host.trimmingCharacters(in: .whitespacesAndNewlines)
        let selectedHost = rawWebHost.isEmpty ? rawSSHHost : rawWebHost
        let requestedScheme = normalizedScheme(device.webScheme)
        let requestedPort = device.webPort > 0 ? device.webPort : nil

        var components: URLComponents?

        if selectedHost.contains("://"),
           var fullURLComponents = URLComponents(string: selectedHost),
           fullURLComponents.host != nil {
            if fullURLComponents.scheme == nil {
                fullURLComponents.scheme = requestedScheme
            }
            if fullURLComponents.port == nil {
                fullURLComponents.port = requestedPort
            }
            fullURLComponents.path = normalizedCGIPath(fullURLComponents.path)
            fullURLComponents.query = nil
            fullURLComponents.fragment = nil
            components = fullURLComponents
        } else if !selectedHost.isEmpty {
            var hostComponents = URLComponents()
            hostComponents.scheme = requestedScheme
            hostComponents.host = normalizedHostLiteral(selectedHost)
            hostComponents.port = requestedPort
            hostComponents.path = "/cgi-bin"
            components = hostComponents
        }

        let baseURL = components?.url

        var accounts: [String] = []
        var seen = Set<String>()

        func appendSecretAccount(host rawHost: String?) {
            guard let rawHost else { return }
            let host = normalizedAccountHost(rawHost)
            guard !host.isEmpty else { return }

            let account = "x-pi-secret@\(host)"
            guard seen.insert(account).inserted else { return }
            accounts.append(account)
        }

        appendSecretAccount(host: components?.host)
        appendSecretAccount(host: rawWebHost)
        appendSecretAccount(host: rawSSHHost)

        return Configuration(
            cgiBaseURL: baseURL,
            secretAccounts: accounts,
            deviceLabel: device.name.isEmpty ? selectedHost : device.name
        )
    }

    private static func normalizedScheme(_ rawScheme: String) -> String {
        let normalized = rawScheme
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        return normalized == "https" ? "https" : "http"
    }

    private static func normalizedHostLiteral(_ rawHost: String) -> String {
        var host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines)

        if host.hasPrefix("[") && host.hasSuffix("]") {
            host.removeFirst()
            host.removeLast()
        }

        if let slashIndex = host.firstIndex(of: "/") {
            host = String(host[..<slashIndex])
        }

        return host
    }

    private static func normalizedAccountHost(_ rawHost: String) -> String {
        let trimmed = rawHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        if trimmed.contains("://"),
           let components = URLComponents(string: trimmed),
           let host = components.host {
            return host.lowercased()
        }

        return normalizedHostLiteral(trimmed).lowercased()
    }

    private static func normalizedCGIPath(_ rawPath: String) -> String {
        var path = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)

        if path.isEmpty || path == "/" {
            return "/cgi-bin"
        }

        while path.count > 1 && path.hasSuffix("/") {
            path.removeLast()
        }

        if path.hasSuffix("/cgi-bin") {
            return path
        }

        if !path.hasPrefix("/") {
            path = "/" + path
        }

        return path + "/cgi-bin"
    }
}

enum ProcessesCGIError: LocalizedError, Sendable {
    case invalidEndpoint
    case invalidPID(Int)
    case missingPiSecret(accounts: [String])
    case keychainFailure(String)
    case invalidHTTPResponse
    case unauthorized
    case endpointNotInstalled
    case httpStatus(Int)
    case emptySnapshot
    case decodingFailure
    case serverRejected(String)

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return "This device does not have a valid web/CGI endpoint. Check its Web Host, Web Port, and Web Scheme."

        case .invalidPID(let pid):
            return "PID \(pid) is protected and cannot be controlled."

        case .missingPiSecret(let accounts):
            if accounts.isEmpty {
                return "No X-Pi-Secret Keychain account could be derived for this device."
            }
            return "No Pi secret was found in Keychain. Expected one of: \(accounts.joined(separator: ", "))."

        case .keychainFailure(let message):
            return "Keychain could not load the Pi secret: \(message)"

        case .invalidHTTPResponse:
            return "The process endpoint returned a non-HTTP response."

        case .unauthorized:
            return "The Raspberry Pi rejected X-Pi-Secret. Verify the CGI credentials for this device."

        case .endpointNotInstalled:
            return "The process CGI endpoint is not installed on the Raspberry Pi."

        case .httpStatus(let statusCode):
            return "The process endpoint returned HTTP \(statusCode)."

        case .emptySnapshot:
            return "The process snapshot endpoint returned an empty response."

        case .decodingFailure:
            return "The process snapshot JSON could not be decoded."

        case .serverRejected(let message):
            return message
        }
    }
}
