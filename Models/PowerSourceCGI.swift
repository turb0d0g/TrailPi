//
//  PowerSourceCGIError.swift
//  SSHSwiftUIDemo
//
//  Created by Jesse Herring on 7/17/26.
//


//
//  PowerSourceCGI.swift
//  SSHSwiftUIDemo
//
//  Reads Witty Pi power telemetry from its own endpoint. This deliberately does
//  not touch fan_status.cgi, get_fan_rpm.cgi, or the fan controller data path.
//

import Foundation

private enum PowerSourceCGIError: LocalizedError {
    case invalidURL(String)
    case nonHTTPResponse
    case badHTTPStatus(statusCode: Int, body: String)
    case emptyBody
    case backendRejected(String)
    case decodeFailed(underlying: String, body: String)

    var errorDescription: String? {
        switch self {
        case .invalidURL(let value):
            return "Invalid power-source URL: \(value)"
        case .nonHTTPResponse:
            return "Power-source endpoint did not return an HTTP response."
        case .badHTTPStatus(let statusCode, let body):
            return "Power-source endpoint returned HTTP \(statusCode): \(body)"
        case .emptyBody:
            return "Power-source endpoint returned an empty body."
        case .backendRejected(let message):
            return message
        case .decodeFailed(let underlying, let body):
            return "Power-source decode failed: \(underlying) | body=\(body)"
        }
    }
}

actor PowerSourceCGI {
    private let baseURL: URL
    private let session: URLSession
    private let decoder: JSONDecoder
    private let piSecret: String?

    private let timeout: TimeInterval = 6.0

    init(
        baseURL: URL,
        session: URLSession = .shared,
        piSecret: String? = PowerSourceCGI.loadStoredPiSecret()
    ) {
        self.baseURL = baseURL
        self.session = session
        self.piSecret = piSecret?.trimmingCharacters(in: .whitespacesAndNewlines)

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .useDefaultKeys
        self.decoder = decoder

        print(
            "[PowerSourceCGI] init baseURL=\(baseURL.absoluteString) " +
            "secretPresent=\(!(self.piSecret?.isEmpty ?? true))"
        )
    }

    func status() async throws -> PiPowerSourceStatus {
        let url = try makeURL()
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.timeoutInterval = timeout
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        if let piSecret, !piSecret.isEmpty {
            request.setValue(piSecret, forHTTPHeaderField: "X-Pi-Secret")
        }

        let started = ContinuousClock.now
        print(
            "[PowerSourceCGI] â¢ GET url=\(url.absoluteString) " +
            "timeout=\(String(format: "%.3f", timeout))s " +
            "secretPresent=\(!(piSecret?.isEmpty ?? true))"
        )

        let data: Data
        let response: URLResponse

        do {
            (data, response) = try await session.data(for: request)
        } catch {
            let nsError = error as NSError
            print(
                "[PowerSourceCGI] transport FAILED " +
                "domain=\(nsError.domain) code=\(nsError.code) " +
                "description=\(nsError.localizedDescription)"
            )
            throw error
        }

        guard let http = response as? HTTPURLResponse else {
            throw PowerSourceCGIError.nonHTTPResponse
        }

        let body = String(data: data, encoding: .utf8)
            ?? "<non-UTF8 \(data.count) bytes>"

        guard (200...299).contains(http.statusCode) else {
            print(
                "[PowerSourceCGI] â  HTTP \(http.statusCode) " +
                "bytes=\(data.count) body=\(body)"
            )
            throw PowerSourceCGIError.badHTTPStatus(
                statusCode: http.statusCode,
                body: body
            )
        }

        guard !data.isEmpty else {
            throw PowerSourceCGIError.emptyBody
        }

        let decoded: PiPowerSourceStatus
        do {
            decoded = try decoder.decode(PiPowerSourceStatus.self, from: data)
        } catch {
            throw PowerSourceCGIError.decodeFailed(
                underlying: String(describing: error),
                body: body
            )
        }

        let elapsed = started.duration(to: ContinuousClock.now)
        let milliseconds = Self.milliseconds(from: elapsed)

        print(
            "[PowerSourceCGI] â  ok=\(decoded.ok) " +
            "kind=\(decoded.kind ?? "nil") " +
            "mode=\(decoded.powerMode.map(String.init) ?? "nil") " +
            "inputPath=\(decoded.inputPath ?? "nil") " +
            "latencyMs=\(String(format: "%.1f", milliseconds))"
        )

        guard decoded.ok else {
            throw PowerSourceCGIError.backendRejected(
                decoded.error ?? "Power-source backend reported failure."
            )
        }

        return decoded
    }

    private func makeURL() throws -> URL {
        guard var components = URLComponents(
            url: baseURL,
            resolvingAgainstBaseURL: false
        ) else {
            throw PowerSourceCGIError.invalidURL(baseURL.absoluteString)
        }

        components.path = "/cgi-bin/get_power_source.cgi"
        components.queryItems = [
            URLQueryItem(
                name: "_ts",
                value: String(Int(Date().timeIntervalSince1970 * 1_000.0))
            )
        ]

        guard let url = components.url else {
            throw PowerSourceCGIError.invalidURL(
                components.string ?? baseURL.absoluteString
            )
        }

        return url
    }

    private nonisolated static func milliseconds(from duration: Duration) -> Double {
        let components = duration.components
        let seconds = Double(components.seconds) * 1_000.0
        let attoseconds = Double(components.attoseconds) / 1_000_000_000_000_000.0
        return seconds + attoseconds
    }

    private nonisolated static func loadStoredPiSecret() -> String? {
        let defaults = UserDefaults.standard
        let keys = [
            "X-Pi-Secret",
            "X_PI_SECRET",
            "piSecret",
            "pi_secret"
        ]

        for key in keys {
            if let value = defaults.string(forKey: key)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !value.isEmpty {
                return value
            }
        }

        return nil
    }
}
