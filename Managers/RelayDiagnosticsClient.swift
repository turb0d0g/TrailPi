//
//  RelayServerDiagnostics.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/31/26.
//


//
//  RelayDiagnosticsClient.swift
//  SSHSwiftUIDemo
//
//  Read-only client and models for relay_diagnostics.cgi.
//  This file never sends relay-control commands.
//

import Foundation

struct RelayServerDiagnostics: Decodable {
    struct Service: Decodable {
        let found: Bool?
        let name: String?
        let show: CommandResult?
        let status: CommandResult?
        let journal: CommandResult?
    }

    struct GPIO: Decodable {
        let gpio: Int?
        let physicalPin: Int?
        let pinctrl: CommandResult?
        let matchingLines: [String]?
        let processSearch: CommandResult?
    }

    struct Check: Decodable, Identifiable {
        let id: String
        let ok: Bool
        let summary: String
    }

    struct Authentication: Decodable {
        let ok: Bool?
        let secretSource: String?
        let secretExposed: Bool?
    }

    struct CommandResult: Decodable {
        let ok: Bool?
        let exitCode: Int?
        let stdout: String?
        let stderr: String?
        let durationMs: Double?
    }

    let ok: Bool
    let schemaVersion: Int?
    let diagnosticMode: String?
    let generatedAt: String?
    let expectedGPIO: Int?
    let service: Service?
    let gpio: GPIO?
    let checks: [Check]
    let durationMs: Double?
    let authentication: Authentication?

    var failedChecks: [Check] {
        checks.filter { !$0.ok }
    }

    var serviceActiveState: String {
        guard let text = service?.show?.stdout else { return "UNKNOWN" }
        return Self.property("ActiveState", in: text) ?? "UNKNOWN"
    }

    var serviceSubState: String {
        guard let text = service?.show?.stdout else { return "UNKNOWN" }
        return Self.property("SubState", in: text) ?? "UNKNOWN"
    }

    var servicePID: String {
        guard let text = service?.show?.stdout else { return "UNKNOWN" }
        return Self.property("MainPID", in: text) ?? "UNKNOWN"
    }

    var serviceRestarts: String {
        guard let text = service?.show?.stdout else { return "UNKNOWN" }
        return Self.property("NRestarts", in: text) ?? "UNKNOWN"
    }

    var gpioLineDescription: String {
        gpio?.matchingLines?.first ?? "No matching gpioinfo line returned."
    }

    private static func property(_ name: String, in text: String) -> String? {
        text
            .split(whereSeparator: \.isNewline)
            .map(String.init)
            .first(where: { $0.hasPrefix("\(name)=") })?
            .dropFirst(name.count + 1)
            .description
    }
}

enum RelayDiagnosticsClientError: LocalizedError {
    case invalidURL
    case unauthorized
    case httpStatus(Int, String)
    case emptyResponse
    case decoding(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "The relay diagnostics endpoint URL is invalid."
        case .unauthorized:
            return "The relay diagnostics endpoint rejected the Pi secret."
        case let .httpStatus(code, body):
            return "Relay diagnostics returned HTTP \(code): \(body)"
        case .emptyResponse:
            return "Relay diagnostics returned an empty response."
        case let .decoding(message):
            return "Relay diagnostics JSON could not be decoded: \(message)"
        }
    }
}

struct RelayDiagnosticsClient {
    let endpointURL: URL
    let piSecret: String
    let session: URLSession

    init(baseURL: URL, piSecret: String, session: URLSession = .shared) throws {
        guard let url = URL(
            string: "cgi-bin/relay_diagnostics.cgi",
            relativeTo: baseURL
        )?.absoluteURL else {
            throw RelayDiagnosticsClientError.invalidURL
        }

        self.endpointURL = url
        self.piSecret = piSecret
        self.session = session
    }

    func fetch() async throws -> RelayServerDiagnostics {
        var request = URLRequest(url: endpointURL)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue(piSecret, forHTTPHeaderField: "X-Pi-Secret")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let started = ContinuousClock.now
        print("[RelayDiagnosticsClient] GET \(endpointURL.absoluteString)")

        let (data, response) = try await session.data(for: request)

        guard let http = response as? HTTPURLResponse else {
            throw RelayDiagnosticsClientError.httpStatus(-1, "Non-HTTP response")
        }

        let body = String(decoding: data.prefix(4_000), as: UTF8.self)
        print(
            "[RelayDiagnosticsClient] HTTP \(http.statusCode) bytes=\(data.count) " +
            "elapsed=\(started.duration(to: .now))"
        )

        guard http.statusCode != 401 else {
            throw RelayDiagnosticsClientError.unauthorized
        }

        guard (200...299).contains(http.statusCode) else {
            throw RelayDiagnosticsClientError.httpStatus(http.statusCode, body)
        }

        guard !data.isEmpty else {
            throw RelayDiagnosticsClientError.emptyResponse
        }

        do {
            return try JSONDecoder().decode(RelayServerDiagnostics.self, from: data)
        } catch {
            throw RelayDiagnosticsClientError.decoding(
                "\(error.localizedDescription); body=\(body)"
            )
        }
    }
}
