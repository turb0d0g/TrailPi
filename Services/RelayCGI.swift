//
//  RelayCGIError.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/20/26.
//


//
//  RelayCGI.swift
//  SSHSwiftUIDemo
//
//  Authenticated CGI client for the Raspberry Pi relay controller.
//  iOS 16+
//

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum RelayCGIError: LocalizedError, Equatable, Sendable {
    case invalidBaseURL(String)
    case invalidURL(String)
    case missingPiSecret
    case transport(endpoint: String, description: String)
    case nonHTTPResponse(endpoint: String)
    case http(endpoint: String, statusCode: Int, body: String)
    case emptyBody(endpoint: String)
    case decode(endpoint: String, description: String, body: String)
    case rejected(endpoint: String, errors: [String])

    var errorDescription: String? {
        switch self {
        case .invalidBaseURL(let value):
            return "Invalid relay base URL: \(value)"
        case .invalidURL(let value):
            return "Invalid relay endpoint URL: \(value)"
        case .missingPiSecret:
            return "No Pi secret was found in Keychain or UserDefaults."
        case .transport(let endpoint, let description):
            return "Relay transport failed for \(endpoint): \(description)"
        case .nonHTTPResponse(let endpoint):
            return "Relay endpoint \(endpoint) returned a non-HTTP response."
        case .http(let endpoint, let statusCode, let body):
            if statusCode == 401 || statusCode == 403 {
                return "Relay authentication failed (HTTP \(statusCode)). Verify the X-Pi-Secret stored for this device."
            }
            return "Relay endpoint \(endpoint) returned HTTP \(statusCode): \(body)"
        case .emptyBody(let endpoint):
            return "Relay endpoint \(endpoint) returned an empty response."
        case .decode(let endpoint, let description, let body):
            return "Relay response decode failed for \(endpoint): \(description). Body: \(body)"
        case .rejected(let endpoint, let errors):
            return "Relay endpoint \(endpoint) rejected the request: \(errors.joined(separator: " | "))"
        }
    }
}

actor RelayCGI {
    private let baseURL: URL
    private let piSecret: String
    private let session: URLSession
    private let decoder: JSONDecoder

    init(
        baseURL: URL,
        piSecret: String,
        session: URLSession = .shared
    ) throws {
        let trimmedSecret = piSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSecret.isEmpty else {
            throw RelayCGIError.missingPiSecret
        }

        self.baseURL = baseURL
        self.piSecret = trimmedSecret
        self.session = session
        self.decoder = JSONDecoder()

        print(
            "[RelayCGI] init baseURL=\(baseURL.absoluteString) " +
            "secretPresent=true secretLength=\(trimmedSecret.count)"
        )
    }

    func status() async throws -> RelayStatus {
        try await request(
            endpoint: "relay_status",
            cgiName: "relay_status.cgi",
            method: "GET",
            body: nil,
            timeout: 6.0
        )
    }

    func turnOn() async throws -> RelayStatus {
        try await control(action: "on")
    }

    func turnOff() async throws -> RelayStatus {
        try await control(action: "off")
    }

    func toggle() async throws -> RelayStatus {
        try await control(action: "toggle")
    }

    func pulse(seconds: Double) async throws -> RelayStatus {
        let clamped = min(3_600.0, max(0.1, seconds))
        return try await control(
            action: "pulse",
            extraBody: ["pulse_seconds": clamped]
        )
    }

    private func control(
        action: String,
        extraBody: [String: Any] = [:]
    ) async throws -> RelayStatus {
        var payload: [String: Any] = ["action": action]
        for (key, value) in extraBody {
            payload[key] = value
        }
        let body = try JSONSerialization.data(withJSONObject: payload, options: [])

        return try await request(
            endpoint: "relay_control:\(action)",
            cgiName: "relay_control.cgi",
            method: "POST",
            body: body,
            timeout: action == "pulse" ? 8.0 : 6.0
        )
    }

    private func request(
        endpoint: String,
        cgiName: String,
        method: String,
        body: Data?,
        timeout: TimeInterval
    ) async throws -> RelayStatus {
        let url = try makeURL(cgiName: cgiName)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.timeoutInterval = timeout
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")
        request.setValue(piSecret, forHTTPHeaderField: "X-Pi-Secret")

        let started = ContinuousClock.now
        print(
            "[RelayHTTP] ⇢ \(method) endpoint=\(endpoint) url=\(url.absoluteString) " +
            "timeout=\(String(format: "%.1f", timeout))s bodyBytes=\(body?.count ?? 0) " +
            "secretPresent=true"
        )

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            let description = Self.describe(error)
            print("[RelayHTTP] ! transport endpoint=\(endpoint) error=\(description)")
            throw RelayCGIError.transport(endpoint: endpoint, description: description)
        }

        let elapsed = started.duration(to: .now)
        let milliseconds = Double(elapsed.components.seconds) * 1_000.0 +
            Double(elapsed.components.attoseconds) / 1_000_000_000_000_000.0
        let bodyString = String(data: data, encoding: .utf8) ?? "<non-UTF8 \(data.count) bytes>"

        guard let http = response as? HTTPURLResponse else {
            throw RelayCGIError.nonHTTPResponse(endpoint: endpoint)
        }

        print(
            "[RelayHTTP] ⇠ \(method) endpoint=\(endpoint) status=\(http.statusCode) " +
            "bytes=\(data.count) latencyMs=\(String(format: "%.1f", milliseconds))"
        )

        guard (200...299).contains(http.statusCode) else {
            print("[RelayHTTP] ! HTTP endpoint=\(endpoint) body=\(bodyString)")
            throw RelayCGIError.http(
                endpoint: endpoint,
                statusCode: http.statusCode,
                body: bodyString
            )
        }

        guard !data.isEmpty else {
            throw RelayCGIError.emptyBody(endpoint: endpoint)
        }

        let status: RelayStatus
        do {
            status = try decoder.decode(RelayStatus.self, from: data)
        } catch {
            let description = Self.describeDecoding(error)
            print("[RelayHTTP] ! decode endpoint=\(endpoint) error=\(description) body=\(bodyString)")
            throw RelayCGIError.decode(
                endpoint: endpoint,
                description: description,
                body: bodyString
            )
        }

        print("[RelayCGI] ✅ endpoint=\(endpoint) \(status.debugSummary)")

        guard status.ok else {
            let errors = status.errors.isEmpty
                ? [status.message ?? "Relay request failed without an error message."]
                : status.errors
            throw RelayCGIError.rejected(endpoint: endpoint, errors: errors)
        }

        return status
    }

    private func makeURL(cgiName: String) throws -> URL {
        var url = baseURL
        if url.lastPathComponent.lowercased() != "cgi-bin" {
            url.appendPathComponent("cgi-bin", isDirectory: true)
        }
        url.appendPathComponent(cgiName, isDirectory: false)

        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw RelayCGIError.invalidURL(url.absoluteString)
        }

        components.queryItems = [
            URLQueryItem(
                name: "_ts",
                value: String(Int(Date().timeIntervalSince1970 * 1_000.0))
            )
        ]

        guard let finalURL = components.url else {
            throw RelayCGIError.invalidURL(components.string ?? url.absoluteString)
        }
        return finalURL
    }

    private static func describe(_ error: Error) -> String {
        let nsError = error as NSError
        return "domain=\(nsError.domain) code=\(nsError.code) description=\(nsError.localizedDescription)"
    }

    private static func describeDecoding(_ error: Error) -> String {
        guard let decodingError = error as? DecodingError else {
            return String(describing: error)
        }

        switch decodingError {
        case .keyNotFound(let key, let context):
            return "keyNotFound key=\(key.stringValue) path=\(path(context.codingPath)) debug=\(context.debugDescription)"
        case .typeMismatch(let type, let context):
            return "typeMismatch type=\(type) path=\(path(context.codingPath)) debug=\(context.debugDescription)"
        case .valueNotFound(let type, let context):
            return "valueNotFound type=\(type) path=\(path(context.codingPath)) debug=\(context.debugDescription)"
        case .dataCorrupted(let context):
            return "dataCorrupted path=\(path(context.codingPath)) debug=\(context.debugDescription)"
        @unknown default:
            return String(describing: decodingError)
        }
    }

    private static func path(_ codingPath: [CodingKey]) -> String {
        codingPath.map(\.stringValue).joined(separator: ".")
    }
}
